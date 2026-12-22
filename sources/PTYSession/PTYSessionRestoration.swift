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
              let identifier = PTYSession.restorationServer(in: fields),
              iTermAdvancedSettingsModel.runJobsInServers(), iTermMultiServerJobManager.available() else {
            selectSource(session, arrangement: arrangement, options: options, attachments: attachments)
            completion(session)
            return
        }

        // Saved layouts, buried sessions and workgroup peers can be opened
        // outside a window batch. Use an independent manager so a late reply
        // can never overwrite a freshly launched shell’s file descriptors.
        guard let batch = Self.lookup(for: session, orphan: { attachments in
            iTermOrphanServerAdopter.sharedInstance()?.adoptPartialAttachments(attachments)
        }, completion: { [self] current, results in
            selectSource(current, arrangement: arrangement, options: options, attachments: results as NSDictionary)
            completion(current)
        }) else { return }
        PTYSession.openJobAttachment(for: identifier, makeManager: iTermMultiServerJobManager.init(queue:)) { results in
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
        if let pid = arrangement[SESSION_ARRANGEMENT_SERVER_PID] as? NSNumber {
            guard pid.int32Value > 0 else { return false }
            let tty = arrangement[SESSION_ARRANGEMENT_TTY] as? String
            return session.withRestorationAttachment { task in
                task.tryToAttachToServer(withProcessId: pid.int32Value, tty: tty) ? .attached : []
            }.contains(.attached)
        }
        guard let identifier = arrangement[SESSION_ARRANGEMENT_SERVER_DICT] as? NSDictionary,
              let partial = attachments?[identifier] as? iTermPartialAttachment else { return false }
        return session.finishAttaching(partial).contains(.attached)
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
}
