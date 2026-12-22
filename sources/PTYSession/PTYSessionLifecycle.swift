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

extension VT100ScreenMutableState {
    /// Restore the full SGR, including true color, reverse video and dark variants.
    func withMessageColors(terminal: VT100Terminal, foreground: NSColor? = nil, body: () -> Void) {
        let saved = terminal.graphicRendition
        defer {
            terminal.graphicRendition = saved
            terminal.updateDefaultChar()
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
            (string as NSString).screenWidth(withAmbiguousIsDoubleWidth: config.treatAmbiguousCharsAsDoubleWidth,
                                             unicodeVersion: config.unicodeVersion, normalization: config.normalization)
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
