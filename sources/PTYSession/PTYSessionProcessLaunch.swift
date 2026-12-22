import AppKit

extension PTYSessionLifecycle {
    /// One attempt per PTY. A second command cannot replace an in-flight
    /// launch, even if resolving the logging path runs a nested event loop.
    enum Startup {
        case idle, restoring, preparing, launching, attaching, running, snapshot, failed
    }

    @MainActor
    @objc(startProgram:context:ssh:arrangement:fromArrangement:completion:)
    func start(_ program: PTYSessionArrangementProgram, context: PTYSessionLaunchContext, ssh: Bool,
               arrangement: String?, fromArrangement: Bool, completion: ((Bool) -> Void)?) {
        guard canLaunch, let session = activeSession, let command = program.command else {
            completion?(false)
            return
        }
        startup = .preparing
        session.swiftState.alertCoordinator.temporarilySuspendOffscreenMarkAlerts = fromArrangement
        session.swiftState.launchProgram = program
        session.sshProfileStateActive = ssh
        if session.isArchive {
            session.setExitedSilently(true)
            startup = .snapshot
            completion?(true)
            return
        }

        let argv = Self.arguments(for: command, substitutions: program.substitutions)
        let environment = PTYSessionLaunchEnvironment.environment(
            program.environment, context: context, substitutions: program.substitutions,
            arrangement: arrangement, fromArrangement: fromArrangement,
            sshConfiguration: session.profile?[KEY_SSH_CONFIG] as? NSDictionary, local: !ssh)
        guard activeSession != nil, !session.exited else {
            startup = .failed
            completion?(false)
            return
        }

        session.fetchAutoLogFilename { [self] path in
            guard startup == .preparing else { return }
            guard let session = activeSession, !session.exited else {
                startup = .failed
                completion?(false)
                return
            }
            startup = .launching
            let logging = session.swiftState.logging
            logging.stop()
            if let path {
                logging.start(at: path, style: session.profileLoggingStyle, append: nil, program: command)
            }
            if let arrangement, let directory = environment["PWD"] as? String {
                session.checkRestoredDirectory(directory, arrangement: arrangement)
            }
            guard activeSession != nil, !session.exited else {
                startup = .failed
                completion?(false)
                return
            }
            session.shell.launch(withPath: argv.path, arguments: argv.arguments, environment: environment,
                                 customShell: program.customShell, gridSize: session.screen.size,
                                 viewSize: session.screen.viewSize,
                                 maybeScaleFactor: session.textview?.window?.backingScaleFactor ?? 0,
                                 isUTF8: program.utf8?.boolValue ?? false) { [self] success in
                guard startup == .launching else { return }
                guard success, let session = activeSession, !session.exited else {
                    startup = .failed
                    completion?(false)
                    return
                }
                startup = .running
                sendInitialTextAfterLaunch()
                session.showUnavailableWorkingDirectoryNoticeIfNeeded()
                completion?(true)
            }
        }
    }

    static func arguments(for command: String, substitutions: [AnyHashable: Any]?) -> (path: String, arguments: [String]) {
        let expanded = (command as NSString).performingSubstitutions(substitutions ?? [:])
        let parts = (expanded as NSString).componentsInShellCommand()
        return (parts.first ?? expanded, Array(parts.dropFirst()))
    }

    @objc(attachToServer:completion:)
    func attach(toServer connection: iTermGeneralServerConnection, completion: ((Bool) -> Void)?) {
        guard canLaunch, let session = activeSession, iTermAdvancedSettingsModel.runJobsInServers() else {
            completion?(false)
            return
        }
        startup = .attaching
        session.shell.attach(toServer: connection) { [self] result in
            guard startup == .attaching else { return }
            guard let session = activeSession, !session.exited else {
                startup = .failed
                completion?(false)
                return
            }
            guard result.contains(.attached) else {
                startup = .failed
                brokenPipe()
                completion?(false)
                return
            }
            startup = .running
            session.updateSizeAfterAttach()
            completion?(true)
        }
    }
}

extension PTYSession {
    /// Reserve the same task as an ordinary launch. Failed restoration leaves
    /// it available for the saved command, while success consumes the attempt.
    func withRestorationAttachment(_ connect: (PTYTask) -> iTermJobManagerAttachResults) -> iTermJobManagerAttachResults {
        guard let driver = shell.delegate as? PTYSessionLifecycle, driver.canLaunch else { return [] }
        driver.startup = .attaching
        let result = connect(shell)
        guard driver.activeSession != nil, !exited else {
            driver.startup = .failed
            return []
        }
        driver.startup = result.contains(.attached) ? .running : .idle
        return result
    }
}
