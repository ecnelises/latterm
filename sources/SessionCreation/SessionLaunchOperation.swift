import AppKit

extension iTermSessionFactory {
    @MainActor
    @objc(launchSession:objectType:inWindow:previousDirectory:environment:ready:completion:)
    func launchSession(_ session: PTYSession, objectType: iTermObjectType,
                       in window: PseudoTerminal, previousDirectory: String?,
                       environment: [AnyHashable: Any]?, ready: ((Bool) -> Void)?,
                       completion: ((PTYSession?, Bool) -> Void)?) {
        let request = SessionLaunchRequest(
            session: session, canPrompt: true, objectType: objectType,
            environment: environment, oldCWD: previousDirectory,
            windowController: window, ready: ready, completion: completion)
        attachOrLaunch(with: request)
    }

    /// URL launches and direct split requests already have a pane in the window.
    @MainActor
    @objc(launchPreparedSession:objectType:inWindow:urlString:didCreate:completion:)
    func launchPreparedSession(_ session: PTYSession, objectType: iTermObjectType,
                               in window: PseudoTerminal, urlString: String?,
                               didCreate: @escaping (PTYSession?, Bool) -> Void,
                               completion: @escaping (Bool) -> Void) {
        let request = SessionLaunchRequest(
            session: session, canPrompt: true, objectType: objectType,
            urlString: urlString, allowURLSubs: true, environment: [:],
            windowController: window,
            ready: { ok in didCreate(ok ? session : nil, true) },
            completion: { _, ok in completion(ok) })
        attachOrLaunch(with: request)
    }
}

/// One operation owns command resolution, prompting, directory evaluation and
/// the final attachment or exec. Callbacks may complete synchronously.
@MainActor
final class SessionLaunchOperation {
    typealias Prompt = (String, NSWindow?) -> String?
    private enum Phase { case command, directory, opening, finished }

    private let request: SessionLaunchRequest
    private let prompt: Prompt
    private weak var task: PTYTask?
    private var phase = Phase.command
    private var pendingDirectory: iTermInitialDirectory?
    private var environment: [AnyHashable: Any]?
    private var resolvedSubstitutions: [AnyHashable: Any]?

    private var session: PTYSession { request.session }
    private var isCurrent: Bool { task === session.shell && !session.exited }
    private var attaching: Bool {
        if case .adoption = request.origin { return true }
        return false
    }

    init(request: SessionLaunchRequest, prompt: @escaping Prompt) {
        self.request = request
        self.prompt = prompt
        environment = request.environment
        task = request.session.shell
    }

    // Literal expressions finish inline. Preserve that ordering, but hop back
    // to the main actor if an expression provider delivers from another queue.
    private nonisolated static func onMain(_ action: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { action() }
        } else {
            DispatchQueue.main.async(execute: action)
        }
    }

    func start() {
        guard isCurrent else { return cancel() }
        if attaching {
            // A reservation already owns the process. Its pane title can be
            // initialized without evaluating the profile's launch command.
            resolve(command: "", ssh: false)
            return
        }
        if let command = request.command {
            resolve(command: command, ssh: false)
            return
        }
        var profile = request.launchProfile
        if request.forceUseOldCWD {
            profile[KEY_CUSTOM_DIRECTORY] = kProfilePreferenceInitialDirectoryCustomValue
        }
        ITAddressBookMgr.computeCommand(forProfile: profile, objectType: request.objectType,
                                         scope: session.genericScope) { command, ssh in
            Self.onMain {
                guard let command else { return self.cancel() }
                self.resolve(command: command, ssh: ssh)
            }
        }
    }

    private func resolve(command: String, ssh: Bool) {
        guard phase == .command else { return }
        guard isCurrent else { return cancel() }
        phase = .directory
        let profile = request.launchProfile
        let name = profile[KEY_NAME] as? String ?? ""
        let directory = !attaching && request.canPrompt && !request.forceUseOldCWD
            ? iTermInitialDirectory(fromProfile: profile, objectType: request.objectType) : nil
        let customDirectory = directory?.customDirectoryFormat ?? ""
        guard let substitutions = request.substitutions ?? substitutions(for: [command, name, customDirectory]),
              isCurrent else { return cancel() }
        resolvedSubstitutions = substitutions
        if let host = substitutions["$$HOST$$"] as? String {
            session.genericScope.setValue(host, forVariableNamed: iTermVariableKeySessionHostname)
        }
        if let user = substitutions["$$USER$$"] as? String {
            session.genericScope.setValue(user, forVariableNamed: iTermVariableKeySessionUsername)
        }
        let title = (name as NSString).performingSubstitutions(substitutions)
        session.didInitializeSession(withName: title)
        session.setSessionSpecificProfileValues([KEY_NAME: title])

        if let directory, !(ssh && directory.mode == .home) {
            // Directory evaluation belongs to this request, even when two
            // requests overlap on the same session.
            pendingDirectory = directory
            directory.evaluate(withOldPWD: request.oldCWD, scope: session.genericScope,
                               substitutions: substitutions as? [String: String]) { suggestion in
                Self.onMain {
                    self.pendingDirectory = nil
                    self.open(command: command, ssh: ssh, directory: suggestion ?? "")
                }
            }
        } else {
            // The home directory of a remote login is chosen by the server.
            let suggestion = ssh && directory?.mode == .home ? nil : request.oldCWD ?? ""
            open(command: command, ssh: ssh, directory: suggestion)
        }
        // A new pane can be displayed while async directory evaluation or
        // exec is pending. Adoption must wait for an actual attachment result.
        if !attaching && phase != .finished { ready(true) }
    }

    private func substitutions(for fields: [String]) -> [AnyHashable: Any]? {
        var values: [AnyHashable: Any] = ["$$$$": "$$"]
        if request.allowURLSubs {
            let url = request.urlString.flatMap { NSURL(string: $0) }
            values["$$URL$$"] = request.urlString ?? ""
            values["$$HOST$$"] = url?.host ?? ""
            values["$$USER$$"] = url?.user ?? ""
            values["$$PASSWORD$$"] = url?.password ?? ""
            values["$$PORT$$"] = url?.port?.stringValue ?? ""
            values["$$PATH$$"] = url?.path ?? ""
            values["$$RES$$"] = url?.resourceSpecifier ?? ""
        }
        for field in fields {
            let keys = (field as NSString).doubleDollarVariables().compactMap { $0 as? String }
            for key in keys.sorted() where values[key] == nil {
                guard isCurrent else { return nil }
                if !attaching && request.canPrompt {
                    guard let value = prompt(key, request.windowController?.window) else { return nil }
                    values[key] = value
                } else {
                    values[key] = ""
                }
            }
        }
        return values
    }

    private func applyDirectory(_ suggestion: String, ssh: Bool) {
        var path: String
        if !suggestion.isEmpty {
            path = suggestion
        } else if let previous = request.oldCWD {
            path = previous
        } else if ssh {
            return
        } else {
            path = NSHomeDirectory()
        }
        if !ssh && !path.isEmpty {
            let resolved = (path as NSString).standardizingPath
            var isDirectory: ObjCBool = false
            if !FileManager.default.fileExists(atPath: resolved, isDirectory: &isDirectory) || !isDirectory.boolValue {
                session.unavailableWorkingDirectory = path
                path = NSHomeDirectory()
            }
        }
        if environment == nil { environment = [:] }
        environment?["PWD"] = path
    }

    private func open(command: String, ssh: Bool, directory: String?) {
        guard phase == .directory else { return }
        guard isCurrent else { return cancel() }
        phase = .opening
        switch request.origin {
        case .adoption(let attachment):
            let result = session.finishAttaching(attachment)
            finish(success: result.contains(.attached))
        case .new, .arrangement:
            if let directory { applyDirectory(directory, ssh: ssh) }
            session.startProgram(command, ssh: ssh, environment: environment, customShell: request.customShell,
                                 isUTF8: request.isUTF8, substitutions: resolvedSubstitutions,
                                 arrangement: request.arrangementName, fromArrangement: request.fromArrangement) { ok in
                self.finish(success: ok)
            }
            if phase == .opening && isCurrent && request.windowController?.window?.title == "Window" {
                request.windowController?.setWindowTitle()
            }
        }
    }

    private func ready(_ success: Bool) {
        let notify = request.ready
        request.ready = nil
        notify?(success)
    }

    private func cancel() {
        guard phase == .command || phase == .directory else { return }
        if isCurrent {
            // The window may still be installing this session. A replacement
            // task must not be closed by the canceled prompt's delayed cleanup.
            DispatchQueue.main.async { [weak session, weak task] in
                guard let session, let task, session.shell === task, !session.exited else { return }
                iTermController.sharedInstance()?.terminal(with: session)?.closeSessionWithoutConfirmation(session)
            }
        }
        finish(success: false)
    }

    private func finish(success: Bool) {
        guard phase != .finished else { return }
        let opened = phase == .opening
        phase = .finished
        let current = task === session.shell
        let ok = current && success && (!session.exited || session.isArchive)
        if current && !session.exited {
            if ok && !attaching { request.windowController?.setWindowTitle() }
            // The arrangement restorer finishes the session after reinstalling
            // its screen contents, identifiers and other saved state.
            if !request.fromArrangement || !ok { session.didFinishInitialization() }
        }
        let notify = request.completion
        request.completion = nil
        notify?(opened && current ? session : nil, ok)
        ready(ok)
    }
}
