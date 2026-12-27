import AppKit

/// Exactly one source supplies each restored pane. A missing entry in an
/// asynchronous attachment batch is definitive. Retrying synchronously would
/// block the window and race the orphan adopter.
@MainActor
@objc final class PTYSessionRestoration: NSObject {
    enum Source: Equatable {
        case archive, replay, tmux(Int32), attached, stopped, launch
    }

    private(set) var source: Source?
    @objc let contents: NSDictionary?
    @objc let guid: String?
    @objc let adoptIdentity: Bool
    @objc private(set) var abortBury = false
    @objc private(set) var shouldEnterTmuxMode = false
    @objc let restoreContents: Bool
    @objc var attached: Bool { source == .attached }
    @objc var needsLaunch: Bool { source == .launch }

    static func source(archive: Bool, pane: Int32?, replay: Bool, restartable: Bool,
                       inhibit: () -> Bool, attach: () -> Bool) -> Source {
        if archive { return .archive }
        if let pane { return .tmux(pane) }
        if replay { return .replay }
        if attach() { return .attached }
        if restartable && inhibit() { return .stopped }
        return .launch
    }

    // Publish identity synchronously even when the daemon needs time to
    // reply. Tabs and workgroups index their panes before the next run loop.
    @objc(initWithSession:arrangement:startingUp:)
    init(session: PTYSession, arrangement: NSDictionary, startingUp: Bool) {
        let pane = arrangement[SESSION_ARRANGEMENT_TMUX_PANE] as? NSNumber
        let guid = pane == nil ? arrangement[SESSION_ARRANGEMENT_GUID] as? String : nil
        self.guid = guid
        let embedded = arrangement[SESSION_ARRANGEMENT_CONTENTS] as? NSDictionary
        if session.isArchive {
            contents = embedded
        } else {
            contents = guid.flatMap { PTYSession.registeredContents(forGUID: $0) } ?? embedded
        }
        adoptIdentity = guid != nil && (startingUp || contents != nil)
        restoreContents = pane == nil && contents != nil && iTermAdvancedSettingsModel.restoreWindowContents()
        super.init()
    }

    @objc(resolveSession:arrangement:options:attachments:completion:)
    func resolve(_ session: PTYSession, arrangement: NSDictionary, options: NSDictionary?,
                 attachments: NSDictionary?, completion: @escaping (PTYSession) -> Void) {
        guard attachments == nil, !session.isArchive,
              arrangement[SESSION_ARRANGEMENT_LIVE_SESSION] == nil,
              let fields = arrangement as? PTYTab.Arrangement,
              let job = RestorationJob(in: fields),
              iTermAdvancedSettingsModel.runJobsInServers(), job.available else {
            selectSource(session, arrangement: arrangement, options: options, attachments: attachments)
            completion(session)
            return
        }

        // Saved layouts, buried sessions and workgroup peers can be opened
        // outside a window batch. Use an independent manager so a late reply
        // can never overwrite a freshly launched shell’s file descriptors.
        guard let batch = Self.lookup(for: session, orphan: { attachments in
            OrphanServerAdopter.shared?.adoptPartialAttachments(attachments)
        }, completion: { [self] current, results in
            selectSource(current, arrangement: arrangement, options: options, attachments: results as NSDictionary)
            completion(current)
        }) else { return }
        job.open { results in
            DispatchQueue.main.async { batch.receive(results) }
        }
        batch.scheduleDeadline()
    }

    private static let pendingLookups = DispatchGroup()

    @objc static func afterPendingLookups(_ block: @escaping () -> Void) {
        pendingLookups.notify(queue: .main, execute: block)
    }

    static func lookup(for session: PTYSession, orphan: @escaping ([iTermPartialAttachment]) -> Void,
                       completion: @escaping (PTYSession, RestorationAttachments) -> Void) -> RestorationAttachmentBatch? {
        guard let driver = session.shell.delegate as? PTYSessionLifecycle, driver.canLaunch else { return nil }
        driver.startup = .restoring
        pendingLookups.enter()
        return RestorationAttachmentBatch(count: 1, completion: { [weak driver] results in
            defer { pendingLookups.leave() }
            let resolve = { [weak driver] (resume: Bool) in
                guard resume, let driver, driver.awaitingRestoration, let current = driver.activeSession,
                      current.shell.delegate === driver, !current.exited else {
                    if !results.isEmpty { orphan(Array(results.values)) }
                    return
                }
                driver.startup = .idle
                completion(current, results)
            }
            if let driver, driver.activeSession?.swiftState.terminationUndoTimer != nil {
                driver.deferredRestoration = resolve
            } else {
                resolve(true)
            }
        }, late: orphan)
    }

    private func selectSource(_ session: PTYSession, arrangement: NSDictionary, options: NSDictionary?,
                              attachments: NSDictionary?) {
        let pane = (arrangement[SESSION_ARRANGEMENT_TMUX_PANE] as? NSNumber)?.int32Value
        let gateway = (arrangement[SESSION_ARRANGEMENT_IS_TMUX_GATEWAY] as? NSNumber)?.boolValue == true
        var failedGateway = false
        let source = Self.source(archive: session.isArchive, pane: pane,
                                 replay: arrangement[SESSION_ARRANGEMENT_LIVE_SESSION] != nil,
                                 restartable: session.isRestartable()) {
            if (options?[PTYSessionArrangementOptionsInhibitRelaunch] as? NSNumber)?.boolValue == true { return true }
            guard let state = arrangement[SESSION_ARRANGEMENT_WORKGROUP] as? [AnyHashable: Any] else { return false }
            return iTermWorkgroupRestoration.shouldInhibitRelaunch(forAnchorState: state)
        } attach: {
            guard iTermAdvancedSettingsModel.runJobsInServers() else { return false }
            let attached = Self.reconnect(session, arrangement: arrangement, attachments: attachments, gateway: gateway)
            failedGateway = gateway && !attached
            return attached
        }
        self.source = source
        abortBury = failedGateway && iTermPreferences.bool(forKey: kPreferenceKeyAutoHideTmuxClientSession)
        shouldEnterTmuxMode = source == .attached && gateway &&
            arrangement[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_NAME] != nil &&
            arrangement[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_ID] != nil

        switch source {
        case .archive, .stopped:
            // Restoring a snapshot is not an actual exit. Don't fire Session Ended.
            (session.shell.delegate as? PTYSessionLifecycle)?.startup = .snapshot
            session.setExitedSilently(true)
        case .tmux(let pane):
            session.setTmuxPane(pane)
        case .attached, .replay, .launch:
            break
        }
    }

    private static func reconnect(_ session: PTYSession, arrangement: NSDictionary,
                                  attachments: NSDictionary?, gateway: Bool) -> Bool {
        // The parser must be ready before the task starts delivering bytes.
        if gateway || arrangement[SESSION_ARRANGEMENT_CONDUCTOR] != nil,
           let fields = arrangement as? [AnyHashable: Any] {
            session.prepareParser(forRestoration: fields, gateway: gateway)
        }
        let attached = attach(session, arrangement: arrangement, attachments: attachments)
        if !attached && (gateway || session.conductor != nil) {
            session.screen.performBlock(joinedThreads: { terminal, _, _ in
                if gateway { terminal?.parser?.cancelTmuxRecoveryMode() }
                if session.conductor != nil { terminal?.parser?.cancelConductorRecoveryMode() }
            })
            if session.conductor != nil {
                session.replaceSSHConductor(with: nil, removeChannelClients: true)
            }
        }
        return attached
    }

    static func attach(_ session: PTYSession, arrangement: NSDictionary, attachments: NSDictionary?) -> Bool {
        guard let attachments, let fields = arrangement as? PTYTab.Arrangement,
              let job = RestorationJob(in: fields),
              let partial = attachments[job.key] as? iTermPartialAttachment,
              session.finishAttaching(partial).contains(.attached) else { return false }
        if case .dedicated(let pid) = job {
            partial.jobManager.tty = arrangement[SESSION_ARRANGEMENT_TTY] as? String
            session.shell.delegate?.taskDidChangeTTY(session.shell)
            OrphanServerAdopter.shared?.didRestore(serverPID: pid)
        }
        return true
    }

    @objc(resumeSession:arrangement:named:type:completion:)
    func resume(_ session: PTYSession, arrangement: NSDictionary, named name: String?,
                type: iTermObjectType, completion: @escaping () -> Void) {
        if needsLaunch, let program = session.swiftState.launchProgram {
            // Fresh jobs resolve and start their own log exactly once, after
            // the factory computes the title, variables and working directory.
            let request = program.request(for: session, type: type,
                                          oldCWD: arrangement[SESSION_ARRANGEMENT_WORKING_DIRECTORY] as? String,
                                          hasContents: contents != nil, arrangementName: name) { _, ok in
                if ok { completion() }
            }
            iTermSessionFactory().attachOrLaunch(with: request)
            return
        }

        guard !session.exited, (session.profile?[KEY_AUTOLOG] as? NSNumber)?.boolValue == true else {
            completion()
            return
        }
        let resume: (String?) -> Void = { [weak task = session.shell] path in
            guard let task, task === session.shell, !session.exited else { return }
            if let path {
                session.swiftState.logging.start(at: path, style: session.profileLoggingStyle, append: true,
                                                 program: session.swiftState.launchProgram?.command)
            }
            completion()
        }
        if restoreContents, let path = arrangement[SESSION_ARRANGEMENT_AUTOLOG_FILENAME] as? String {
            resume(path)
        } else {
            session.fetchAutoLogFilename(completion: resume)
        }
    }

    @objc(finishRestorationForSession:)
    static func finishRestoration(for session: PTYSession) {
        if let filter = session.foundingArrangement?[PTYSessionArrangementState.Key.filter] as? String,
           !filter.isEmpty {
            session.delegate?.session(session, setFilter: filter)
        }
        if let noteModel = session.sessionNoteModel, noteModel.hasContent {
            session.view?.restoreSessionNote(with: noteModel)
        }
    }

    @objc(newSessionForChannelID:command:parentSession:)
    static func newSession(
        forChannelID channelID: String,
        command: String,
        parentSession: PTYSession
    ) -> PTYSession? {
        let arrangement = PTYSessionArrangementState.arrangement(
            forChannelID: channelID,
            profile: parentSession.profile ?? [:],
            workingDirectory: parentSession.genericScope.value(forVariableName: iTermVariableKeySessionPath) as? String,
            size: parentSession.screen.size
        )
        let frame = parentSession.view?.frame ?? .zero
        return session(
            fromArrangement: arrangement as NSDictionary,
            named: command,
            in: SessionView(frame: frame),
            delegate: nil,
            objectType: .paneObject,
            partialAttachments: nil,
            options: nil
        )
    }

    @objc(sessionFromArrangement:named:inView:withDelegate:forObjectType:partialAttachments:options:)
    static func session(
        fromArrangement arrangement: NSDictionary,
        named arrangementName: String?,
        in sessionView: SessionView,
        delegate: PTYSessionDelegate?,
        objectType: iTermObjectType,
        partialAttachments: NSDictionary?,
        options: NSDictionary?
    ) -> PTYSession? {
        RLog("Restoring session from arrangement")

        let restoredProfile = PTYSessionArrangementProfile(arrangement: arrangement)
        let theBookmark = restoredProfile.profile ?? [:]
        guard let session = PTYSession(synthetic: false) else {
            return nil
        }
        let founding = (arrangement as? [AnyHashable: Any])?.filter {
            ($0.key as? String) != SESSION_ARRANGEMENT_CONTENTS
        }
        session.foundingArrangement = founding
        session.view = sessionView
        session.swiftState.geometryAndBindingsCoordinator.savedGridSize =
            PTYSessionArrangementState.savedGridSize(from: arrangement)
        sessionView.findDriverDelegate = session
        session.profile = theBookmark

        session.setScreenSize(sessionView.frame.size, parent: delegate?.realParentWindow())

        // Note: tmux panes are deliberately not seeded with focus reporting here. Each pane's
        // emulator enables focus reporting only when its foreground app emits DECSET 1004 (which
        // tmux forwards in %output), matching non-tmux sessions. Previously we force-enabled focus
        // reporting on every pane whenever the tmux server had focus-events on, which injected stray
        // focus reports into panes whose apps never asked for them (issue 12933).

        let state = arrangement[PTYSessionArrangementState.Key.tmuxState] as? [AnyHashable: Any]
        if state != nil, let fields = arrangement as? [AnyHashable: Any] {
            // For tmux tabs, get the size from the arrangement instead of the containing view because
            // it helps things to line up correctly.
            session.restoreGridSize(from: fields)
        }
        session.setPreferencesFromAddressBookEntry(theBookmark)
        session.loadInitialColorTableAndResetCursorGuide()
        session.delegate = delegate

        let savedProgram = PTYSessionArrangementProgram(arrangement: arrangement)
        session.swiftState.launchProgram = savedProgram
        if let pendingJumps = PTYSessionArrangementState.reconnectionInfos(from: arrangement) {
            session.setPendingSSHJumps(pendingJumps)
        }

        session.shortLivedSingleUse =
            (arrangement[PTYSessionArrangementState.Key.shortLivedSingleUse] as? NSNumber)?.boolValue ?? false
        session.hostnameToShell =
            (arrangement[PTYSessionArrangementState.Key.hostnameToShell] as? NSDictionary)?.mutableCopy() as? NSMutableDictionary
        _ = session.genericScope.setValue(
            session.bestGuessAtUserShell(withPath: false),
            forVariableNamed: iTermVariableKeyShell
        )
        let isArchive = options?[PTYSessionArrangementOptionsArchive] != nil
        session.setArchiveFlag(isArchive)

        let restoration = PTYSessionRestoration(
            session: session,
            arrangement: arrangement,
            startingUp: iTermController.sharedInstance().startingUp
        )
        session.setArrangementGUID(restoration.guid)
        if restoration.adoptIdentity, let guid = restoration.guid {
            let stableID = (arrangement as? [AnyHashable: Any]).flatMap {
                PTYSession.stableID(inArrangement: $0)
            }
            session.adoptRestoredIdentity(withGUID: guid, stableID: stableID)
        }
        weak let weakDelegate = delegate
        restoration.resolve(
            session,
            arrangement: arrangement,
            options: options,
            attachments: partialAttachments
        ) { current in
            restoreSession(
                current,
                fromPlan: restoration,
                arrangement: arrangement,
                named: arrangementName,
                objectType: objectType,
                delegate: current.delegate ?? weakDelegate,
                profile: restoredProfile,
                options: options,
                partialAttachments: partialAttachments
            )
        }
        return session
    }

    private static func restoreSession(
        _ session: PTYSession,
        fromPlan restoration: PTYSessionRestoration,
        arrangement: NSDictionary,
        named arrangementName: String?,
        objectType: iTermObjectType,
        delegate: PTYSessionDelegate?,
        profile restoredProfile: PTYSessionArrangementProfile,
        options: NSDictionary?,
        partialAttachments: NSDictionary?
    ) {
        session.setAbortBuryFlag(restoration.abortBury)
        let sessionView = session.view
        let state = arrangement[PTYSessionArrangementState.Key.tmuxState] as? [AnyHashable: Any]
        if restoration.restoreContents, let contents = restoration.contents {
            restoreContents(
                of: session,
                from: contents,
                includeRestorationBanner: restoration.needsLaunch,
                reattached: restoration.attached,
                isArchive: session.isArchive,
                largeContentProvider: options?[PTYSessionArrangementOptionsLargeContentProvider] as? iTermLargeContentProvider
            )
        }
        if arrangement[SESSION_ARRANGEMENT_TMUX_PANE] == nil {
            session.restoreKeyLabels(fromArrangement: arrangement as? [AnyHashable: Any] ?? [:],
                                     updateStatusLine: restoration.restoreContents)
        }
        if restoration.needsLaunch {
            session.resetForRelaunch()
        }

        if let selectionDict = arrangement[PTYSessionArrangementState.Key.selection] as? [AnyHashable: Any] {
            session.textview?.selection.setFromDictionaryValue(
                selectionDict,
                width: session.screen.width(),
                totalScrollbackOverflow: session.screen.totalScrollbackOverflow()
            )
        }
        session.screen.performBlock(joinedThreads: { _, mutableState, screenDelegate in
            if let screenDelegate {
                mutableState.restoreInitialSize(with: screenDelegate)
            }
        })
        session.swiftState.displayCoordinator.updateMarksMinimapRangeOfVisibleLines()

        PTYSessionArrangementState.restoreLastPrompt(arrangement, session: session)

        // If this session was the visible/anchor member of a workgroup peer
        // group, hand the opaque descriptor to the restoration coordinator;
        // it rebuilds the peer group (adopting the embedded buried members)
        // once the window/tab finishes restoring.
        let workgroupState = arrangement[SESSION_ARRANGEMENT_WORKGROUP]
        if PTYSessionArrangementState.shouldRegisterWorkgroupRestoration(
            workgroupState: workgroupState,
            isArchive: session.isArchive
        ), let workgroupDict = workgroupState as? [AnyHashable: Any] {
            iTermWorkgroupRestoration.registerForRestoration(session: session, state: workgroupDict)
        }

        restoration.resume(
            session,
            arrangement: arrangement,
            named: arrangementName,
            type: objectType
        ) {
            finishInitializingArrangementOriginatedSession(
                session,
                arrangement: arrangement,
                arrangementName: arrangementName,
                attachedToServer: restoration.attached,
                partialAttachments: partialAttachments,
                delegate: delegate,
                didRestoreContents: restoration.restoreContents,
                needDivorce: restoredProfile.needsDivorce,
                objectType: objectType,
                sessionView: sessionView,
                shouldEnterTmuxMode: restoration.shouldEnterTmuxMode,
                state: state,
                tmuxDCSIdentifier: arrangement[SESSION_ARRANGEMENT_TMUX_DCS_ID] as? String,
                missingProfile: restoredProfile.missingProfile
            )
            session.didFinishInitialization()
        }
    }

    // WARNING: This leaves the screen with the wrong size! Call -restoreInitialSize afterwards.
    private static func restoreContents(
        of session: PTYSession,
        from dict: NSDictionary,
        includeRestorationBanner: Bool,
        reattached: Bool,
        isArchive: Bool,
        largeContentProvider: iTermLargeContentProvider?
    ) {
        let screen = session.screen
        screen.restore(
            from: dict as? [AnyHashable: Any] ?? [:],
            includeRestorationBanner: includeRestorationBanner,
            reattached: reattached,
            isArchive: isArchive,
            largeContentProvider: largeContentProvider
        )
        screen.enumeratePortholes { immutableMark in
            PortholeRegistry.instance.set(immutableMark.uniqueIdentifier, mark: immutableMark)
            if let porthole = session.textview?.hydratePorthole(immutableMark) {
                session.textview?.addPorthole(porthole)
            } else {
                screen.mutateAsynchronously { _, mutableState, _ in
                    if let progenitor = immutableMark.progenitor() {
                        mutableState.mutableIntervalTree().remove(progenitor)
                    }
                }
            }
        }
        if let lastRemoteHost = screen.lastRemoteHost() {
            let pwd = screen.workingDirectory(onLine: screen.numberOfLines())
            session.restoreCurrentRemoteHost(lastRemoteHost, pwd: pwd)
        }

        let enabled = screen.terminalSoftAlternateScreenMode
        let showing = screen.showingAlternateScreen()
        session.screenSoftAlternateScreenModeDidChange(to: enabled, showingAltScreen: showing)
        // Do this to force the hostname variable to be updated.
        _ = session.currentHost
    }

    private static func finishInitializingArrangementOriginatedSession(
        _ session: PTYSession,
        arrangement: NSDictionary,
        arrangementName: String?,
        attachedToServer: Bool,
        partialAttachments: NSDictionary?,
        delegate: PTYSessionDelegate?,
        didRestoreContents: Bool,
        needDivorce: Bool,
        objectType: iTermObjectType,
        sessionView: SessionView?,
        shouldEnterTmuxMode: Bool,
        state: [AnyHashable: Any]?,
        tmuxDCSIdentifier: String?,
        missingProfile: Bool
    ) {
        if needDivorce {
            session.divorceAddressBookEntryFromPreferences()
            session.sessionProfileDidChange()
        }

        // This is done after divorce out of paranoia, since it will modify the profile.
        if let shortcutDictionary = arrangement[PTYSessionArrangementState.Key.hotkey] as? [AnyHashable: Any] {
            session.restoreArrangementSessionHotkeyDictionary(shortcutDictionary)
        }

        let screen = session.screen
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            if let history = arrangement[PTYSessionArrangementState.Key.tmuxHistory] as? TmuxHistory {
                mutableState.setHistory(history)
            }
            if let altHistory = arrangement[PTYSessionArrangementState.Key.tmuxAltHistory] as? TmuxHistory {
                mutableState.setAltScreen(altHistory.data)
            }
        })
        PTYSessionArrangementState.restorePresentation(arrangement, session: session, attached: attachedToServer)

        if didRestoreContents && attachedToServer {
            let shouldExpect = PTYSessionArrangementState.shouldExpectPromptMarks(in: arrangement)
            screen.performBlock(joinedThreads: { _, mutableState, _ in
                mutableState.shouldExpectPromptMarks = shouldExpect
            })
        }

        session.textview?.timestampBaseline =
            (arrangement[PTYSessionArrangementState.Key.timestampBaseline] as? NSNumber)?.doubleValue ?? 0
        session.channelUID = (arrangement[PTYSessionArrangementState.Key.channelID] as? String).map { $0 }
        if let commands = arrangement[PTYSessionArrangementState.Key.commands] as? [Any] {
            session.restoreShellCommandHistory(commands)
        }
        PTYSessionArrangementState.restoreClippings(arrangement, session: session)
        session.restoreDirectoryTracker(fromArrangement: arrangement as? [AnyHashable: Any] ?? [:])

        if let apsState = arrangement[PTYSessionArrangementState.Key.aps] as? [AnyHashable: Any] {
            session.automaticProfileSwitcher = iTermAutomaticProfileSwitcher(
                delegate: session.swiftState.profileAndLoggingCoordinator,
                savedState: apsState
            )
        }
        if didRestoreContents {
            session.arrangementSSHState =
                (arrangement[PTYSessionArrangementState.Key.sshState] as? NSNumber)?.uintValue ?? 0
        }
        session.cursorTypeOverride = arrangement[PTYSessionArrangementState.Key.cursorTypeOverride] as? NSNumber
        if let tabStatusDict = arrangement[PTYSessionArrangementState.Key.tabStatus] as? NSDictionary {
            let tabStatus = iTermSessionTabStatus.fromArrangementDictionary(tabStatusDict, sessionID: session.guid)
            session.restoreTabStatus(tabStatus)
        }
        if let sessionNoteDict = arrangement[PTYSessionArrangementState.Key.sessionNote] as? NSDictionary {
            session.sessionNoteModel = SessionNoteModel.fromArrangement(sessionNoteDict)
        }
        if didRestoreContents && attachedToServer {
            if let alertOnNextMark = arrangement[PTYSessionArrangementState.Key.alertOnNextMark] as? NSNumber {
                session.alertOnNextMark = alertOnNextMark.boolValue
            }
            if let locked = arrangement[PTYSessionArrangementState.Key.locked] as? NSNumber {
                session.locked = locked.boolValue
            }
            if let cursorGuide = arrangement[PTYSessionArrangementState.Key.cursorGuide] as? NSNumber {
                session.textview?.highlightCursorLine = cursorGuide.boolValue
            }
            session.recordLastRemoteHost(inDirectoryTracker: screen.lastRemoteHost())
        }

        // Clear any stale send-modifier state from the arrangement before applying
        // tmux state, so that setTmuxState: (which may set sendModifiers[4] from
        // pane_key_mode) is not subsequently wiped out by the reset.
        if !attachedToServer {
            screen.performBlock(joinedThreads: { terminal, _, _ in
                terminal?.resetKeyReportingModeLocally()
            })
        }
        if let state {
            session.setTmuxState(state)
        }
        if let liveArrangement = arrangement[SESSION_ARRANGEMENT_LIVE_SESSION] as? NSDictionary {
            let liveView = SessionView(frame: sessionView?.frame ?? .zero)
            session.attachMetalGlueDataSource(to: liveView)
            session.textview?.cursorVisible = false
            let liveOptions: NSDictionary? = session.isArchive ? [PTYSessionArrangementOptionsArchive: true] : nil
            if let liveSession = self.session(
                fromArrangement: liveArrangement,
                named: nil,
                in: liveView,
                delegate: delegate,
                objectType: objectType,
                partialAttachments: partialAttachments,
                options: liveOptions
            ) {
                delegate?.session(session, setLive: liveSession)
            }
        }
        if shouldEnterTmuxMode {
            // Restored a tmux gateway session.
            if let tmuxDCSIdentifier {
                session.startTmuxMode(tmuxDCSIdentifier)
            }
            session.tmuxController?.sessionChanged(
                to: arrangement[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_NAME] as? String ?? "",
                sessionId: (arrangement[SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_ID] as? NSNumber)?.int32Value ?? 0
            )
            session.kickOffTmux(forRestoration: true)
        }
        if missingProfile,
           PTYSessionArrangementState.hasBrokenArrangementProfile(in: arrangement) {
            session.naggingController.offerToFixSessionWithBrokenArrangementProfile(
                in: arrangementName ?? "",
                guid: arrangement[SESSION_ARRANGEMENT_GUID] as? String ?? ""
            )
        }
        let path = screen.workingDirectory(onLine: screen.numberOfScrollbackLines() + screen.cursorY() - 1)
        _ = session.genericScope.setValue(path, forVariableNamed: iTermVariableKeySessionPath)

        session.nameController.setNeedsUpdate()
        session.nameController.updateIfNeeded()
        session.swiftState.naggingCoordinator.setOriginating(
            arrangement: arrangement.copy() as? [AnyHashable: Any],
            name: arrangementName
        )
    }
}

extension PTYSession {
    @objc(prepareParserForRestoration:gateway:)
    func prepareParser(forRestoration arrangement: [AnyHashable: Any], gateway: Bool) {
        if let json = arrangement[SESSION_ARRANGEMENT_CONDUCTOR] as? String {
            let newConductor = MainActor.assumeIsolated {
                Conductor.create(json, delegate: swiftState.sshCoordinator)
            }
            replaceSSHConductor(with: newConductor, removeChannelClients: false)
            if newConductor != nil {
                swiftState.sshCoordinator.updateVariablesFromConductor()
            }
        }
        let tree: [AnyHashable: Any]?
        if conductor != nil, let data = arrangement["Conductor Parser Tree"] as? Data {
            tree = NSDictionary.it_(fromKeyValueCodedData: data) as? [AnyHashable: Any]
        } else {
            tree = nil
        }
        let tmuxDCSID = arrangement[SESSION_ARRANGEMENT_TMUX_DCS_ID] as? String
        let conductorDCSID = arrangement["Conductor DCS ID"] as? String
        screen.performBlock(joinedThreads: { terminal, _, _ in
            if gateway, let tmuxDCSID {
                terminal?.parser?.startTmuxRecoveryMode(withID: tmuxDCSID)
            }
            if let tree, let conductorDCSID {
                terminal?.parser?.startConductorRecoveryMode(withID: conductorDCSID, tree: tree)
            }
        })
    }
}

// MARK: - Wave 29 Swift Implementations

extension PTYSession {
    @objc(drawArrangementPreview:frame:dark:)
    static func drawArrangementPreview(_ arrangement: [AnyHashable: Any], frame: NSRect, dark: Bool) {
        let bookmarkDict = arrangement[SESSION_ARRANGEMENT_BOOKMARK] as? [AnyHashable: Any]
        let guid = bookmarkDict?[KEY_GUID] as? String
        let modelBookmark = guid.flatMap { ProfileModel.sharedInstance()?.bookmark(withGuid: $0) }
        let theBookmark = modelBookmark ?? bookmarkDict ?? [:]
        let color = iTermProfilePreferences.color(forKey: KEY_BACKGROUND_COLOR, dark: dark, profile: theBookmark)
        color?.set()
        frame.fill()
    }

    @objc(setSizeFromArrangement:)
    func restoreGridSize(from arrangement: [AnyHashable: Any]) {
        setSize(PTYSessionArrangementState.savedGridSize(from: arrangement as NSDictionary))
    }

    @objc(repairedArrangement:settingCustomLocale:)
    static func repairedArrangement(_ arrangement: [AnyHashable: Any], settingCustomLocale lang: String?) -> [AnyHashable: Any] {
        (PTYSessionArrangementProfile.repair(arrangement: arrangement as NSDictionary, customLocale: lang) as? [AnyHashable: Any]) ?? [:]
    }

    @objc func didFinishRestoration() {
        PTYSessionRestoration.finishRestoration(for: self)
    }

    @objc(newSessionForChannelID:command:)
    func newSession(forChannelID channelID: String, command: String) -> PTYSession? {
        PTYSessionRestoration.newSession(forChannelID: channelID, command: command, parentSession: self)
    }

    @objc(sessionFromArrangement:named:inView:withDelegate:forObjectType:partialAttachments:options:)
    static func session(
        fromArrangement arrangement: [AnyHashable: Any],
        named arrangementName: String?,
        in sessionView: SessionView?,
        with delegate: PTYSessionDelegate?,
        for objectType: iTermObjectType,
        partialAttachments: [AnyHashable: Any]?,
        options: [AnyHashable: Any]?
    ) -> PTYSession? {
        guard let sessionView else {
            return nil
        }
        return PTYSessionRestoration.session(
            fromArrangement: arrangement as NSDictionary,
            named: arrangementName,
            in: sessionView,
            delegate: delegate,
            objectType: objectType,
            partialAttachments: partialAttachments as NSDictionary?,
            options: options as NSDictionary?
        )
    }

    @objc(arrangementWithName:hasBadPWD:)
    func arrangement(withName arrangementName: String, hasBadPWD pwd: String) {
        guard let guid = arrangementGUIDValue,
              iTermController.sharedInstance().arrangement(withName: arrangementName, hasSessionWithGUID: guid, pwd: pwd) else {
            return
        }
        naggingController.arrangement(withName: arrangementName, hasInvalidPWD: pwd, forSessionWithGuid: guid)
    }

    @discardableResult
    @objc(encodeArrangementWithContents:encoder:)
    func encodeArrangement(withContents includeContents: Bool, encoder result: iTermEncoderAdapter) -> Bool {
        encodeArrangement(
            withContents: includeContents,
            encoder: result,
            replacementProfile: nil,
            saveProgram: true,
            pendingJumps: nil,
            options: nil
        )
    }

    @discardableResult
    @objc(encodeArrangementWithContents:encoder:replacementProfile:saveProgram:pendingJumps:options:)
    func encodeArrangement(
        withContents includeContents: Bool,
        encoder result: iTermEncoderAdapter,
        replacementProfile: [AnyHashable: Any]?,
        saveProgram: Bool,
        pendingJumps: [SSHReconnectionInfoObjC]?,
        options: [AnyHashable: Any]?
    ) -> Bool {
        PTYSessionArrangementState.encodeArrangement(
            of: self,
            includeContents: includeContents,
            encoder: result,
            replacementProfile: replacementProfile,
            saveProgram: saveProgram,
            pendingJumps: pendingJumps,
            options: options as NSDictionary?
        )
    }

    @objc(arrangementForChannelID:profile:workingDirectory:size:)
    static func arrangement(
        forChannelID channelID: String,
        profile: [AnyHashable: Any],
        workingDirectory: String?,
        size: VT100GridSize
    ) -> [AnyHashable: Any] {
        PTYSessionArrangementState.arrangement(
            forChannelID: channelID,
            profile: profile,
            workingDirectory: workingDirectory,
            size: size
        )
    }

    @objc(arrangementFromTmuxParsedLayout:bookmark:tmuxController:window:)
    static func arrangement(
        fromTmuxParsedLayout parseNode: [AnyHashable: Any],
        bookmark: [AnyHashable: Any],
        tmuxController: TmuxController,
        window: Int32
    ) -> [AnyHashable: Any] {
        PTYSessionArrangementState.arrangementFromTmuxParsedLayout(
            parseNode,
            bookmark: bookmark,
            tmuxController: tmuxController,
            window: window
        )
    }
}
