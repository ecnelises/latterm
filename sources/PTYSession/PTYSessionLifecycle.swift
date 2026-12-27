import AppKit

/// One delegate per PTY. A delayed launch failure or restart belonging to a
/// previous task must never terminate its successor in the same pane.
@objc final class PTYSessionLifecycle: NSObject, PTYTaskDelegate {
    private weak var session: PTYSession?
    private weak var task: PTYTask?
    private let screen: VT100Screen
    private let recovery: PTYSessionReportRecovery
    @objc var restarting = false
    @objc var execDidFail = false

    @objc(initWithSession:recovery:)
    init(session: PTYSession, recovery: PTYSessionReportRecovery) {
        self.session = session
        task = session.shell
        screen = session.screen
        self.recovery = recovery
    }

    var startup = Startup.idle
    @objc var awaitingRestoration: Bool { startup == .restoring }

    /// A lookup that completes during Undo Close must neither register the
    /// suspended task nor relaunch its command while the pane is closed.
    var deferredRestoration: ((Bool) -> Void)?

    @objc func finishDeferredRestoration(revived: Bool) {
        let resolve = deferredRestoration
        deferredRestoration = nil
        resolve?(revived)
    }

    var activeSession: PTYSession? {
        guard let session, let task, task === session.shell else { return nil }
        return session
    }

    @objc var canLaunch: Bool {
        startup == .idle && activeSession?.exited == false
    }

    var taskInputGate: PTYInputGate? { screen.taskInputGate }

    // The reader thread hands the borrowed buffer to the parser synchronously.
    // Only the end-of-stream event joins the main queue, after the tokens.
    func threadedReadTask(_ buffer: UnsafeMutablePointer<CChar>!, length: Int32, permit: PTYInputPermit?) {
        screen.threadedReadTask(buffer, length: length, permit: permit)
    }

    func threadedTaskBrokenPipe() {
        screen.mutableState.tokenExecutor.whenPTYClosed { [weak self] in
            guard let self, let session = self.activeSession, !session.exited else { return }
            // Publish the final screen and its side effects before logging
            // stops, exit observers run, or a replacement job takes over.
            self.screen.performBlock(joinedThreads: { _, _, _ in })
            self.finish(error: nil)
        }
    }
    func taskDiedImmediately() { deferExit() }
    func taskDiedWithError(_ error: String!) { deferExit(error) }

    private func deferExit(_ error: String? = nil) {
        DispatchQueue.main.async { [weak self] in self?.finish(error: error) }
    }

    func tmuxClientWrite(_ data: Data!) {
        guard let session = activeSession, !session.exited, session.isTmuxClient, let data,
              let text = String(data: data, encoding: .init(rawValue: session.encoding)) else { return }
        session.writeTask(text)
    }

    func taskDidReadFromCoprocessWhileSSHIntegration(inUse data: Data!) {
        // PTYTask dispatches coprocess delivery to the main queue.
        guard let data else { return }
        MainActor.assumeIsolated { activeSession?.conductor?.sendKeys(data) }
    }

    func taskDidChangePaused(_ task: PTYTask!, paused: Bool) {
        guard task === self.task, activeSession != nil else { return }
        screen.performBlock(joinedThreads: { _, state, _ in
            state.tokenExecutor.setInputPaused(paused, for: .task)
        })
    }

    func taskMuteCoprocessDidChange(_ task: PTYTask!, hasMuteCoprocess: Bool) {
        guard task === self.task, activeSession != nil else { return }
        screen.performBlock(joinedThreads: { _, state, _ in state.hasMuteCoprocess = hasMuteCoprocess })
    }

    func taskDidResize(to gridSize: VT100GridSize, pixelSize: NSSize) {
        guard let session = activeSession else { return }
        session.swiftState.logging.logSetSize(gridSize)
        guard screen.terminalSendResizeNotifications,
              let data = screen.terminalOutput?.windowResizeNotification(with: gridSize, pixelSize: pixelSize) else { return }
        if recovery.observe(data, kind: .resize) { session.sync() }
        session.screenSendReport(data)
    }

    func taskDidChangeTTY(_ task: PTYTask!) {
        guard let task, task === self.task else { return }
        activeSession?.genericScope.setValue(task.tty, forVariableNamed: iTermVariableKeySessionTTY)
    }

    func taskDidRegister(_ task: PTYTask!) {
        guard task === self.task, let session = activeSession else { return }
        if startup == .idle { startup = .running }
        session.updateTTYSize()
        // Reattached jobs bypass launch, so establish their root PID here.
        session.updateTitles()
    }

    @objc func sendInitialTextAfterLaunch() {
        guard let session = activeSession else { return }
        if let promise = session.delegate?.realParentWindow()?.fullScreenPromise {
            promise.then { [weak self] _ in self?.activeSession?.sendInitialText() }
        } else {
            session.sendInitialText()
        }
    }

    func brokenPipe() { finish(error: nil) }

    @objc func tmuxDidDisconnect() {
        guard let session = activeSession, !session.exited else { return }
        session.cleanUpAfterBrokenPipe()
        guard activeSession != nil, session.exited else { return }
        session.appendExitMessage("tmux detached")
        let close = session.endAction == .close || session.swiftState.tmuxState.tmuxWindowClosingByClientRequest ||
            session.naggingController.tmuxWindowsShouldCloseAfterDetach()
        if close, session.delegate?.sessionShouldAutoClose(session) == true {
            session.delegate?.softClose(session)
        } else {
            session.updateDisplayBecause("session ended")
        }
    }

    private func finish(error: String?) {
        guard let session = activeSession, !session.exited else { return }
        RLog("PTY closed for session \(session.guid)")
        session.shell.kill(with: .brokenPipe)
        session.notifyOfTaskExit()
        session.cleanUpAfterBrokenPipe()
        guard activeSession != nil, session.exited else { return }

        if restarting {
            session.resetMode()
            screen.performBlock(joinedThreads: { terminal, state, _ in
                guard let terminal else { return }
                terminal.reset(for: .brokenPipe)
                state.appendExitMessage(iTermAdvancedSettingsModel.sessionRestartedMessageText() ?? "", terminal: terminal)
            })
            session.replaceTerminatedShellWithNewInstance()
            return
        }
        if session.shortLivedSingleUse {
            iTermBuriedSessions.sharedInstance()?.restore(session)
            session.appendExitMessage(iTermAdvancedSettingsModel.sessionFinishedMessageText() ?? "")
            if session.endAction == .close, session.delegate?.sessionShouldAutoClose(session) == true {
                session.delegate?.close(session)
            }
            return
        }
        if session.isTmuxGateway { session.forceTmuxDetach() }
        session.appendExitMessage(error ?? "Session Ended")
        if session.endAction == .close, session.delegate?.sessionShouldAutoClose(session) == true {
            session.delegate?.close(session)
            return
        }
        if session.isRestartable() {
            if session.endAction == .restart {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.restartIfStillExited() }
                return
            }
            offerRestart()
        }
        session.updateDisplayBecause("session ended")
    }

    func restartIfStillExited() {
        // Closing a pane disables its terminal until Undo Close restores it.
        guard let session = activeSession, screen.terminalEnabled, session.isRestartable(), session.exited else { return }
        session.replaceTerminatedShellWithNewInstance()
    }

    @objc func warnIfShortLived() {
        // Closing a saved screen has no bearing on the profile’s command.
        guard startup != .snapshot, let session = activeSession, session.exited, !execDidFail,
              !session.shortLivedSingleUse, !session.isSingleUseSession,
              session.workgroupInstance == nil,
              session.swiftState.activityAndCadenceCoordinator.isShortLived(),
              let profile = session.profile, let guid = profile[KEY_GUID] as? String else { return }
        if session.isTmuxClient, let controller = session.tmuxController,
           controller.detached || controller.detaching { return }

        // A local copy shares the original profile’s warning preferences.
        let original = session.originalProfile?[KEY_GUID] as? String ?? ""
        let warningID = original.isEmpty ? guid : original
        if !session.isDivorced,
           profile[KEY_CUSTOM_COMMAND] as? String == kProfilePreferenceCommandTypeLoginShellValue,
           let shell = iTermOpenDirectory.userShell(),
           let model = ProfileModel.sharedInstance(), let saved = model.bookmark(withGuid: guid),
           (saved[KEY_DYNAMIC_PROFILE] as? NSNumber)?.boolValue != true,
           !FileManager.default.fileExists(atPath: shell) {
            let title = "The shell for this account, “\(shell)”, does not exist. Change the profile to use /bin/zsh instead?"
            let answer = iTermWarning.show(withTitle: title, actions: ["OK", "Cancel"],
                                           identifier: "ShellDoesNotExist_\(warningID)",
                                           silenceable: .kiTermWarningTypePermanentlySilenceable, window: session.view?.window)
            if answer == .kiTermWarningSelection0 {
                _ = model.setObjectsFrom([KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeCustomShellValue,
                                                     KEY_COMMAND_LINE: "/bin/zsh"], inProfile: saved)
                model.flush()
                NotificationCenter.default.post(name: Notification.Name(kReloadAllProfiles), object: nil)
            }
            return
        }
        let name = profile[KEY_NAME] as? String ?? ""
        let title = "A session ended very soon after starting. Check that the command in profile “\(name)” is correct."
        iTermWarning.show(withTitle: title, actions: ["OK"],
                          identifier: iTermPreferences.warningIdentifier(forNeverWarnAboutShortLivedSessions: warningID),
                          silenceable: .kiTermWarningTypePermanentlySilenceable, window: session.view?.window)
    }

    @objc func offerRestart() {
        guard let session = activeSession, !session.shortLivedSingleUse,
              !iTermAdvancedSettingsModel.suppressRestartAnnouncement() else { return }
        session.naggingController.sessionEnded(withExecFailure: execDidFail)
    }
}

extension PTYSession {
    // SSH calls this again after the conductor logs in. The interpolated
    // result belongs only to the task that started evaluating it.
    func sendInitialText() {
        if profile?[KEY_CUSTOM_COMMAND] as? String == kProfilePreferenceCommandTypeSSHValue,
           conductor == nil { return }
        guard !exited, let text = profile?[KEY_INITIAL_TEXT] as? String, !text.isEmpty else { return }
        let evaluator = iTermExpressionEvaluator(strictInterpolatedString: text, scope: genericScope)
        evaluator.evaluate(withTimeout: 5, sideEffectsAllowed: true) { [weak self, weak task = shell] result in
            guard let self, let task, self.shell === task, !self.exited,
                  let value = result.value as? String else { return }
            self.writeTaskNoBroadcast(value)
            self.writeTaskNoBroadcast("\n")
        }
    }

    fileprivate func notifyOfTaskExit() {
        guard shouldPostUserNotification,
              iTermProfilePreferences.bool(forKey: KEY_SEND_SESSION_ENDED_ALERT, inProfile: justProfile) else { return }
        let custom = iTermAdvancedSettingsModel.sessionEndMessageText() ?? ""
        let title = custom.isEmpty ? NSLocalizedString("Session Ended", comment: "User notification") : custom
        let format = NSLocalizedString("Session “%@” in tab #%d just terminated.", comment: "User notification")
        let body = String(format: format, name.removingHTMLFromTabTitleIfNeeded(), delegate?.tabNumber() ?? 0)
        _ = iTermNotificationController.sharedInstance()?.notify(title, withDescription: body)
    }

    fileprivate func appendExitMessage(_ text: String) {
        resetMode()
        screen.performBlock(joinedThreads: { terminal, state, _ in
            if let terminal { state.appendExitMessage(text, terminal: terminal) }
        })
    }
}

// MARK: - Undo Close

extension PTYSession {
    @objc func closeTask(undoable: Bool) {
        swiftState.viewAwaitingTerminationUndo = view
        guard undoable else {
            stopClosedTask()
            return
        }
        shell.paused = true
        textview?.dataSource = nil
        textview?.delegate = nil
        let timeout = iTermProfilePreferences.int(forKey: KEY_UNDO_TIMEOUT, inProfile: justProfile)
        // The run loop holds the session until the deadline, just as the old
        // delayed selector did. The session only owns a weak cancellation handle.
        swiftState.terminationUndoTimer = Timer.scheduledTimer(timeInterval: TimeInterval(timeout), target: self,
                                                              selector: #selector(expireUndo(_:)), userInfo: shell,
                                                              repeats: false)
        iTermController.sharedInstance()?.add(restorableSession)
    }

    @objc private func expireUndo(_ timer: Timer) {
        guard swiftState.terminationUndoTimer === timer, timer.userInfo as? PTYTask === shell else { return }
        stopClosedTask()
    }

    private func stopClosedTask() {
        swiftState.terminationUndoTimer?.invalidate()
        swiftState.terminationUndoTimer = nil
        if !isTmuxClient, !isArchive, iTermProfilePreferences.bool(forKey: KEY_ARCHIVE, inProfile: justProfile) {
            saveArchive()
        }
        iTermController.sharedInstance()?.removeSession(fromRestorableSessions: self)
        screen.mutateAsynchronously { terminal, _, _ in terminal?.parser?.forceUnhookDCS(nil) }
        swiftState.viewAwaitingTerminationUndo = nil
        (shell.delegate as? PTYSessionLifecycle)?.finishDeferredRestoration(revived: false)
        shell.stop()
        shell.delegate = nil
        releaseClosedTextView()
        NotificationCenter.default.post(name: .PTYSessionTerminated, object: self)
    }

    /// The caller reattaches the revived session to its tab.
    @discardableResult
    @objc func revive() -> Bool {
        guard shell.paused, let timer = swiftState.terminationUndoTimer,
              timer.userInfo as? PTYTask === shell else { return false }
        timer.invalidate()
        swiftState.terminationUndoTimer = nil
        restoreAfterUndo()
        (shell.delegate as? PTYSessionLifecycle)?.finishDeferredRestoration(revived: true)
        swiftState.viewAwaitingTerminationUndo = nil
        NotificationCenter.default.post(name: .PTYSessionRevived, object: self)
        return true
    }
}

extension PTYSessionLifecycle {
    // MARK: - Wave 21: Restart, Replace Shell, Bury & Terminate

    enum BuryAction: Equatable {
        case ignoreSynthetic
        case hideTmuxWindow(Int32)
        case unbindOffscreenPeer
        case moveToBackground
    }

    static func shouldTerminateBeUndoable(
        isTmuxClient: Bool,
        restarting: Bool,
        synthetic: Bool,
        applicationIsQuitting: Bool
    ) -> Bool {
        return !isTmuxClient && !restarting && !synthetic && !applicationIsQuitting
    }

    static func remainingSessionsCountAfterRemovingSelf(
        sessionCount: Int,
        containsSelf: Bool
    ) -> Int {
        return max(0, sessionCount - (containsSelf ? 1 : 0))
    }

    static func buryAction(
        synthetic: Bool,
        isTmuxClient: Bool,
        hasDelegate: Bool,
        tmuxWindow: Int32
    ) -> BuryAction {
        if synthetic {
            return .ignoreSynthetic
        }
        if isTmuxClient {
            return hasDelegate ? .hideTmuxWindow(tmuxWindow) : .ignoreSynthetic
        }
        if !hasDelegate {
            return .unbindOffscreenPeer
        }
        return .moveToBackground
    }

    static func shouldUpdateLaunchCommandForRestart(
        isRestartable: Bool,
        command: String?
    ) -> Bool {
        return isRestartable && (command?.isEmpty == false)
    }

    @MainActor
    @objc(restartSessionWithCommand:)
    func restartSession(withCommand command: String?) {
        guard let session else {
            return
        }
        guard session.isRestartable() else {
            DLog("restartSessionWithCommand: session \(session) is not restartable, ignoring")
            return
        }
        if Self.shouldUpdateLaunchCommandForRestart(isRestartable: true, command: command),
           let command {
            session.swiftState.launchProgram?.command = command
        }
        restartSession()
    }

    @MainActor
    @objc func restartSession() {
        guard let session else {
            return
        }
        DLog("Restart session \(session)")
        it_assert(session.isRestartable())
        session.setArchiveFlag(false)
        session.naggingController.willRecycleSession()
        session.swiftState.terminalUpload.discard()

        session.clearConductorForRestart()
        session.shell.sshIntegrationActive = false

        if awaitingRestoration {
            session.setExitedSilently(true)
        }
        if session.exited {
            replaceTerminatedShellWithNewInstance()
        } else {
            restarting = true
            session.shell.kill(with: .force)
        }
    }

    @objc func replaceTerminatedShellWithNewInstance() {
        guard let session else {
            return
        }
        it_assert(session.isRestartable())
        it_assert(session.exited)
        RLog("  replaceTerminatedShellWithNewInstance: exited <- NO")
        session.setExitedState(false)
        session.swiftState.logging.stop()

        guard let freshShell = PTYTask() else {
            it_fatalError("Failed to allocate replacement PTYTask")
        }
        session.assignFreshShell(freshShell, withGUID: UUID().uuidString)
        freshShell.winSizeController.set(
            size: session.screen.size,
            viewSize: session.screen.viewSize,
            scaleFactor: session.swiftState.viewBridgeCoordinator.backingScaleFactor()
        )
        session.resetForRelaunch()
        if let program = session.swiftState.launchProgram {
            session.startProgram(
                program.command ?? "",
                ssh: session.sshProfileStateActive,
                environment: program.environment,
                customShell: program.customShell,
                isUTF8: program.utf8?.boolValue ?? false,
                substitutions: program.substitutions,
                arrangement: nil,
                fromArrangement: false
            ) { [weak session] ok in
                if ok, let session {
                    session.delegate?.sessionDidRestart(session)
                }
            }
        }
        session.naggingController.willRecycleSession()
        DLog("  replaceTerminatedShellWithNewInstance: return with terminalEnabled=\(session.screen.terminalEnabled)")
    }

    static func unavailableWorkingDirectoryMessage(for path: String?) -> String? {
        guard let path, !path.isEmpty else {
            return nil
        }
        return "The directory “\(path)” is unavailable. Started in home directory instead."
    }

    @MainActor
    @objc func burySession() {
        guard let session else {
            return
        }
        RLog("Bury \(session)")
        let action = Self.buryAction(
            synthetic: session.isSyntheticSession,
            isTmuxClient: session.isTmuxClient,
            hasDelegate: session.delegate != nil,
            tmuxWindow: session.delegate?.tmuxWindow() ?? -1
        )
        switch action {
        case .ignoreSynthetic:
            DLog("Attempt to bury while synthetic or detached tmux")
        case .hideTmuxWindow(let window):
            DLog("Is tmux")
            session.tmuxController?.hideWindow(window)
        case .unbindOffscreenPeer:
            session.unbindBackgroundTextView()
        case .moveToBackground:
            _ = session.moveToBackground()
        }
    }

    @MainActor
    @objc func terminateSession() {
        guard let session else {
            return
        }
        RLog("terminate called from \(Thread.callStackSymbols)")
        if session.textview?.isFindingCursor == true {
            session.textview?.endFindCursor()
        }
        warnIfShortLived()
        let delegate = session.delegate
        if session.tmuxMode == TMUX_CLIENT {
            let tmuxWindow = delegate?.tmuxWindow() ?? -1
            it_assert(tmuxWindow >= 0)
            session.tmuxController?.deregisterWindow(
                tmuxWindow,
                windowPane: session.tmuxPane,
                session: session
            )
            let tabSessions = delegate?.sessions() ?? []
            let remaining = Self.remainingSessionsCountAfterRemovingSelf(
                sessionCount: tabSessions.count,
                containsSelf: tabSessions.contains { $0 === session }
            )
            if remaining == 0 {
                RLog("Last session in tab closed. Check if the client has changed size")
                session.tmuxController?.fitLayoutToWindows()
            }
            session.swiftState.tmuxMonitorCoordinator.invalidateAll()
        } else if session.tmuxMode == TMUX_GATEWAY {
            session.tmuxController?.detach()
            session.swiftState.tmuxState.gateway = nil
        }
        let undoable = Self.shouldTerminateBeUndoable(
            isTmuxClient: session.isTmuxClient,
            restarting: restarting,
            synthetic: session.isSyntheticSession,
            applicationIsQuitting: iTermController.sharedInstance()?.applicationIsQuitting ?? false
        )
        session.setSessionTmuxMode(TMUX_NONE)
        session.swiftState.tmuxState.hideAfterTmuxWindowOpens = false
        session.tmuxController = nil
        _ = session.genericScope.setValue(nil, forVariableNamed: iTermVariableKeySessionTmuxClientName)
        _ = session.genericScope.setValue(nil, forVariableNamed: iTermVariableKeySessionTmuxPaneTitle)

        MovePaneController.sharedInstance().exitMovePaneMode()
        session.finishTerminationPreClose()
        session.live?.terminate()

        RLog("  terminate: exited = YES")
        session.setExitedState(true)
        session.closeTask(undoable: undoable)
        session.removeFromHotkeyController()

        DispatchQueue.main.async { [weak session] in
            session?.updateDisplayBecause("terminate session")
        }

        session.clearTabStatus()
        NotificationCenter.default.post(name: .iTermSessionWillTerminate, object: session)
        delegate?.remove(session)

        let screen = session.screen
        screen.delegate = nil
        screen.intervalTreeObserver = nil
        screen.terminalEnabled = false
        if session.view?.findDriverDelegate === session {
            session.view?.findDriverDelegate = nil
        }

        delegate?.realParentWindow()?.sessionDidTerminate(session)
        session.delegate = nil
    }
}

extension VT100ScreenMutableState {
    /// Restore the full SGR, including true color, reverse video and dark variants.
    func withMessageColors(terminal: VT100Terminal, foreground: NSColor? = nil, body: () -> Void) {
        let saved = terminal.graphicRendition
        defer {
            terminal.graphicRendition = saved
            currentGrid.defaultChar = terminal.defaultChar
        }
        if let foreground {
            terminal.setForeground24BitColor(foreground)
        } else {
            terminal.setForegroundColor(Int32(ALTSEM_DEFAULT), alternateSemantics: true)
        }
        terminal.setBackgroundColor(Int32(ALTSEM_DEFAULT), alternateSemantics: true)
        currentGrid.defaultChar = terminal.defaultChar
        body()
    }

    fileprivate func appendExitMessage(_ text: String, terminal: VT100Terminal) {
        if cursorX == 1 && cursorY == 1 && numberOfScrollbackLines == 0 {
            // Keep an empty pane's exit message clear of the announcement.
            for _ in 0..<height { appendLineFeed() }
        }
        if cursorX != 1 { appendCarriageReturnLineFeed() }
        let custom = iTermAdvancedSettingsModel.sessionEndMessageText() ?? ""
        let message = " \(custom.isEmpty ? text : custom) "
        let divider = iTermAdvancedSettingsModel.sessionEndMessageDividerCharacter() ?? ""
        func cells(_ string: String) -> Int32 {
            (string as NSString).screenWidth(withAmbiguousIsDoubleWidth: config?.treatAmbiguousCharsAsDoubleWidth ?? false,
                                             unicodeVersion: config?.unicodeVersion ?? 9,
                                             normalization: config?.normalization ?? .none)
        }
        let dividerWidth = max(1, cells(divider))
        func pad(_ space: Int32) {
            guard space > 0 else { return }
            if divider.isEmpty {
                appendNativeImageAtCursor(withName: "BrokenPipeDivider", width: space)
            } else {
                appendString(atCursor: String(repeating: divider, count: Int(space / dividerWidth)))
            }
        }
        let blue = NSColor(calibratedRed: 70 / 255, green: 83 / 255, blue: 246 / 255, alpha: 1)
        withMessageColors(terminal: terminal, foreground: blue) {
            pad((width - cells(message)) / 2)
            appendString(atCursor: message)
            pad(width - cursorX + 1)
            appendCarriageReturnLineFeed()
        }
    }
}

extension PTYSession {
    @objc func showUnavailableWorkingDirectoryNoticeIfNeeded() {
        guard let message = PTYSessionLifecycle.unavailableWorkingDirectoryMessage(
            for: unavailableWorkingDirectory
        ) else {
            return
        }
        unavailableWorkingDirectory = nil
        screen.mutateAsynchronously { _, mutableState, _ in
            mutableState.appendBannerMessage(message)
        }
    }

    @objc func restoreAfterUndo() {
        if !shell.hasBrokenPipe() {
            setExitedState(false)
        } else if sessionIsRestartable {
            offerTaskLifecycleRestart()
        }
        disinter()
        screen.terminalEnabled = true
        screen.delegate = self
        if iTermAdvancedSettingsModel.showLocationsInScrollbar() &&
            iTermAdvancedSettingsModel.showMarksInScrollbar() {
            screen.intervalTreeObserver = swiftState.displayCoordinator
        }
        shell.paused = false
        view?.findDriverDelegate = self
        if let profile {
            updateSessionHotkey(forProfile: profile)
        }
    }

    // MARK: - Wave 32 Lifecycle & Terminal State Actions

    @objc func cleanUpAfterBrokenPipe() {
        setExitedValue(true)
        swiftState.logging.stop()
        clearTabStatusBridge()
        resetTabStatusObject()
        NotificationCenter.default.post(name: NSNotification.Name.PTYSessionTerminated, object: self)
        NotificationCenter.default.post(name: NSNotification.Name(kCurrentSessionDidChange), object: nil)
        delegate?.updateLabelAttributes()
    }

    @objc func releaseClosedTextView() {
        textview?.dataSource = nil
        textview?.delegate = nil
        textview?.removeFromSuperview()
        if view?.searchResultsMinimapViewDelegate === textview?.findOnPageHelper {
            view?.searchResultsMinimapViewDelegate = nil
        }
        textview = nil
        attachMetalGlue(to: nil)
    }

    @objc func jumpToLocationWhereCurrentStatusChanged() {
        let overflow = screen.totalScrollbackOverflow()
        let absLine = keyLabelStatusChangedAbsLine
        if absLine >= overflow {
            let line = Int32(absLine - overflow)
            textview?.scrollLineNumberRange(intoView: VT100GridRangeMake(line, 1))
            textview?.highlightMark(onLine: line, hasErrorCode: false)
        }
    }

    @objc func popWindowTitle() {
        if let title = popNameControllerWindowTitle() {
            windowTitle = title
        }
    }

    @objc func popIconTitle() {
        if let name = popNameControllerIconTitle() {
            setIconName(name)
        } else {
            resetIconName()
        }
    }

    @objc(setUntrustedIconName:)
    func setUntrustedIconName(_ theName: String?) {
        setIconName(TerminalSessionTitles.literal(theName))
        deferEnablingSessionNameTitleComponentBridge()
    }

    @objc func userInitiatedReset() {
        resetMode()
        swiftState.hostHistory.removeAll()
        screen.performBlock(joinedThreads: { terminal, _, _ in
            terminal?.reset(for: .userRequest)
        })
        swiftState.activityAndCadenceCoordinator.updateDisplayBecause("reset terminal")
    }

    @objc func resetForRelaunch() {
        resetTaskLifecycleExecDidFail()
        screen.performBlock(joinedThreads: { terminal, _, _ in
            terminal?.resetForRelaunch()
        })
    }

    @objc func clearBuffer() {
        resetMode()
        screen.performBlock(joinedThreads: { [weak self] _, mutableState, _ in
            guard let self else { return }
            mutableState.clearBufferWithoutTriggersSavingPrompt(true)
            if self.isTmuxClient {
                self.tmuxController?.clearHistory(forWindowPane: self.tmuxPane)
            }
            if iTermAdvancedSettingsModel.jiggleTTYSizeOnClearBuffer() {
                self.jiggle()
            }
            self.view?.scrollview.ptyVerticalScroller()?.userScroll = false
        })
    }

    @objc func clearScrollbackBuffer() {
        resetMode()
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.clearScrollbackBuffer()
        })
        if isTmuxClient {
            tmuxController?.clearHistory(forWindowPane: tmuxPane)
        }
    }

    @objc func doAntiIdle() {
        if swiftState.activityAndCadenceCoordinator.shouldSendAntiIdle(
            isTmuxGateway: isTmuxGateway,
            antiIdlePeriod: antiIdlePeriodValue,
            gracePeriod: 0.1
        ) {
            let byte = UInt8(truncatingIfNeeded: antiIdleCodeValue)
            writeLatin1EncodedDataBridge(Data([byte]), broadcastAllowed: false, reporting: false)
            swiftState.activityAndCadenceCoordinator.lastInput = Date.timeIntervalSinceReferenceDate
        }
    }

    @objc func wantsContentChangedNotification() -> Bool {
        !(existingTailFindController?.isPerformingContinuousTailFind ?? false) &&
            !(view?.findViewIsHidden ?? true) &&
            (screen.searchEngine()?.hasRequest ?? false)
    }
}

// MARK: - Wave 37 Pure Policies & Helpers

extension PTYSessionLifecycle {
    static func formattedCreationTimeString(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter.string(from: date)
    }

    static func initialSessionScopeValues(
        creationDate: Date,
        autoLogID: UInt32,
        guid: String,
        homeDirectory: String
    ) -> [String: Any] {
        return [
            iTermVariableKeySessionCreationTimeString: formattedCreationTimeString(from: creationDate),
            iTermVariableKeySessionAutoLogID: String(autoLogID),
            iTermVariableKeySessionID: guid,
            iTermVariableKeySessionSelection: "",
            iTermVariableKeySessionSelectionLength: 0,
            iTermVariableKeySessionShowingAlternateScreen: false,
            iTermVariableKeySessionHomeDirectory: homeDirectory,
            iTermVariableKeySSHIntegrationLevel: 0
        ]
    }

    @MainActor
    @objc(startCommand:customShell:environment:isUTF8:substitutions:context:ssh:arrangement:fromArrangement:completion:)
    func startCommand(
        _ command: String,
        customShell: String?,
        environment: [AnyHashable: Any]?,
        isUTF8: Bool,
        substitutions: [AnyHashable: Any]?,
        context: PTYSessionLaunchContext,
        ssh: Bool,
        arrangement: String?,
        fromArrangement: Bool,
        completion: ((Bool) -> Void)?
    ) {
        let program = PTYSessionArrangementProgram(
            command: command,
            customShell: customShell,
            environment: environment,
            isUTF8: isUTF8,
            substitutions: substitutions
        )
        start(
            program,
            context: context,
            ssh: ssh,
            arrangement: arrangement,
            fromArrangement: fromArrangement,
            completion: completion
        )
    }
}

// MARK: - Wave 37 PTYSession Lifecycle & Setup Extensions

extension PTYSession {
    @objc(configureInitialVariablesScopeWithAutoLogID:guid:)
    func configureInitialVariablesScope(autoLogID: UInt32, guid: String) {
        let values = PTYSessionLifecycle.initialSessionScopeValues(
            creationDate: swiftState.activityAndCadenceCoordinator.creationDate,
            autoLogID: autoLogID,
            guid: guid,
            homeDirectory: NSHomeDirectory()
        )
        for (key, value) in values {
            genericScope.setValue(value, forVariableNamed: key)
        }
    }

    @objc(registerSessionNotificationsWithMetalClipViewWillScroll:tmuxFontChanged:)
    func registerSessionNotifications(metalClipViewWillScroll: String, tmuxFontChanged: String) {
        let center = NotificationCenter.default
        let registrations: [(selector: String, name: Notification.Name)] = [
            ("coprocessChanged", .coprocessStatusChange),
            ("foregroundJobAncestorsDidChange:", LocalProcessCache.ancestorsDidChange),
            ("sessionContentsChanged:", Notification.Name("iTermTabContentsChanged")),
            ("synchronizeTmuxFonts:", Notification.Name(tmuxFontChanged)),
            ("terminalFileShouldStop:", .terminalFileShouldStop),
            ("profileSessionNameDidEndEditing:", Notification.Name(kProfileSessionNameDidEndEditing)),
            ("sessionHotkeyDidChange:", Notification.Name(kProfileSessionHotkeyDidChange)),
            ("applicationWillTerminate:", Notification.Name(iTermApplicationWillTerminate)),
            ("savedArrangementWasRepaired:", Notification.Name(PTYSessionDidRepairSavedArrangement)),
            ("windowWillStartLiveResize:", NSWindow.willStartLiveResizeNotification),
            ("windowDidEndLiveResize:", NSWindow.didEndLiveResizeNotification),
            ("tmuxWillKillWindow:", Notification.Name(iTermTmuxControllerWillKillWindow)),
            ("applicationDidResignActive:", NSApplication.didResignActiveNotification),
            ("refreshTerminal:", .refreshTerminal),
            ("metalClipViewWillScroll:", Notification.Name(metalClipViewWillScroll)),
            ("alertOnMarksinOffscreenSessionsDidChange:", .iTermDidToggleAlertOnMarksInOffscreenSessions),
            ("windowDidMiniaturize:", Notification.Name("iTermWindowWillMiniaturize")),
            ("autoComposerDidChange:", .iTermAutoComposerDidChange),
            ("broadcastDomainsDidChange:", .iTermBroadcastDomainsDidChange),
            ("graphicSourceDidReload:", .iTermGraphicSourceDidReload),
            ("themeDidChange:", iTermPreferences.tabStyleDidChangeNotification)
        ]
        for entry in registrations {
            center.addObserver(self,
                               selector: NSSelectorFromString(entry.selector),
                               name: entry.name,
                               object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: NSSelectorFromString("activeSpaceDidChange:"),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    @objc func didFinishInitialization() {
        DLog("didFinishInitialization")
        pollDirectoryTracker()
        markInitializationFinished()
        if genericScope.value(forVariableName: iTermVariableKeySessionUsername) == nil {
            genericScope.setValue(NSUserName(), forVariableNamed: iTermVariableKeySessionUsername)
        }
        if genericScope.value(forVariableName: iTermVariableKeySessionHostname) == nil {
            let name = Host.fullyQualifiedDomainName()
            if genericScope.value(forVariableName: iTermVariableKeySessionHostname) == nil {
                genericScope.setValue(name, forVariableNamed: iTermVariableKeySessionHostname)
            }
        }
        if let prompt = desiredComposerPrompt {
            DLog("Delayed reveal of prompt")
            desiredComposerPrompt = nil
            screenRevealComposer(withPrompt: prompt)
        }
    }

    @objc(takeStatusBarViewControllerFrom:)
    func takeStatusBarViewController(from donorSession: PTYSession) {
        swiftState.statusBarCoordinator.takeViewController(from: donorSession.swiftState.statusBarCoordinator)
    }

    @objc(willRetireSyntheticSession:)
    func willRetireSyntheticSession(_ syntheticSession: PTYSession) {
        takeStatusBarViewController(from: syntheticSession)
    }

    @objc(irAdvance:)
    func irAdvance(_ direction: Int32) {
        PTYSessionReplay.advance(direction, in: self)
    }

    @objc(checkRestoredDirectory:arrangement:)
    func checkRestoredDirectory(_ path: String, arrangement: String) {
        guard arrangementGUIDValue != nil else {
            return
        }
        let token = currentTaskLifecycleToken()
        iTermSlowOperationGateway.sharedInstance().checkIfDirectoryExists(path) { [weak self] exists in
            guard let self, !exists, !self.exited, self.isCurrentTaskLifecycleToken(token) else {
                return
            }
            self.arrangement(withName: arrangement, hasBadPWD: path)
        }
    }

    @objc func close() {
        delegate?.sessionClose(self)
    }

    @objc func discardTaskInput() {
        swiftState.discardTaskInput()
        shell.pendingHighSurrogate = 0
        pasteHelper?.abort()
        swiftState.terminalUpload.discard()
        screenFileReceiptEndedUnexpectedly()
    }

    @objc(savedArrangementWasRepaired:)
    func savedArrangementWasRepaired(_ notification: Notification) {
        guard let object = notification.object as? NSObject,
              object.isEqual(naggingController.missingSavedArrangementProfileGUID),
              let newProfile = notification.userInfo?["new profile"] as? [AnyHashable: Any] else {
            return
        }
        remarryProfileOverridesWithNilOriginal()
        profile = newProfile
        setPreferencesFromAddressBookEntry(newProfile)
        naggingController.didRepairSavedArrangement()
    }

    @objc(terminalFileShouldStop:)
    func terminalFileShouldStop(_ notification: Notification) {
        let obj = notification.object as AnyObject?
        if let download = activeFileDownload, let obj, obj === download {
            abortFileDownload()
        } else if let obj {
            swiftState.terminalUpload.stopIfCurrent(obj)
        }
    }

    @objc func unbindBackgroundTextView() {
        textview?.dataSource = nil
        textview?.delegate = nil
    }

    @objc func moveToBackground() -> Bool {
        guard canMoveToBackground else {
            return false
        }
        return iTermBuriedSessions.sharedInstance().detach(self) { [weak self] in
            guard let self else { return }
            self.unbindBackgroundTextView()
            self.removeFromDelegateAndClearDelegate()
        }
    }

    @objc(startTmuxMode:)
    func startTmuxMode(_ dcsID: String) {
        guard tmuxMode == TMUX_NONE else {
            return
        }
        setTmuxControllerFromGateway(openTmuxGateway(dcsID))
        nameController.formattingDescriptorDidChange()
    }

    @objc func unhookSSHConductor() {
        swiftState.sshCoordinator.unhookSSHConductor()
    }

    @objc func resetMode() {
        modeHandler.mode = .default
    }

    // Wave 37 Batch 3 computed readonly properties
    @objc var restorableSession: iTermRestorableSession {
        let restorable = iTermRestorableSession()
        delegate?.add(self, to: restorable)
        return restorable
    }

    @objc var shouldPostUserNotification: Bool {
        shouldPostBackgroundSessionNotification
    }

    @objc var logging: Bool {
        swiftState.logging.enabled
    }

    @objc var tmuxPaused: Bool {
        swiftState.tmuxState.paused
    }

    @objc var isTmuxGateway: Bool {
        tmuxMode == TMUX_GATEWAY
    }

    @objc(tmuxGatewaySession) var tmuxGateway: PTYSession? {
        if isTmuxGateway {
            return self
        }
        if !isTmuxClient {
            return nil
        }
        return tmuxController?.gateway?.delegate as? PTYSession
    }

    @objc var sshIdentity: SSHIdentity? {
        conductor?.sshIdentity
    }

    @objc var sshCommandLineSequence: [SSHReconnectionInfoObjC]? {
        guard let conductor else { return nil }
        var sequence: [SSHReconnectionInfoObjC] = []
        var current: Conductor? = conductor
        while let node = current {
            sequence.insert(node.reconnectionInfo, at: 0)
            current = node.parent
        }
        return sequence
    }

    @objc var hasCoprocess: Bool {
        shell.hasCoprocess
    }

    @objc var tty: String? {
        shell.tty
    }

    @objc var genericView: NSView? {
        view
    }
}
