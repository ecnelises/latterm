import AppKit

enum SessionAttachment {
    case shared(MultiServerJobIdentity)
    case reserved(iTermPartialAttachment)
}

/// Capture the configuration before prompts or directory lookups can change
/// the session. Only the operation has mutable, resolved launch parameters.
@objc final class SessionLaunchRequest: NSObject {
    enum Origin {
        case new
        case arrangement(String?)
        case adoption(SessionAttachment)
    }

    let session: PTYSession
    let canPrompt: Bool
    let objectType: iTermObjectType
    let origin: Origin
    let urlString: String?
    let allowURLSubs: Bool
    let environment: [AnyHashable: Any]?
    let customShell: String?
    let oldCWD: String?
    let forceUseOldCWD: Bool
    let command: String?
    let isUTF8: Bool
    let substitutions: [AnyHashable: Any]?
    let windowController: PseudoTerminal?
    let launchProfile: [AnyHashable: Any]

    // A pane can be shown after resolving its parameters. A recovered job
    // is ready only when it has actually been attached.
    var ready: ((Bool) -> Void)?
    var completion: ((PTYSession?, Bool) -> Void)?
    @MainActor private var submitted = false

    init(session: PTYSession, canPrompt: Bool = false, objectType: iTermObjectType,
         origin: Origin = .new, urlString: String? = nil, allowURLSubs: Bool = false,
         environment: [AnyHashable: Any]? = nil, customShell: String? = nil,
         oldCWD: String? = nil, forceUseOldCWD: Bool = false, command: String? = nil,
         isUTF8: NSNumber? = nil, substitutions: [AnyHashable: Any]? = nil,
         windowController: PseudoTerminal? = nil, ready: ((Bool) -> Void)? = nil,
         completion: ((PTYSession?, Bool) -> Void)? = nil) {
        let profile = session.profile ?? [:]
        self.session = session
        self.canPrompt = canPrompt
        self.objectType = objectType
        self.origin = origin
        self.urlString = urlString
        self.allowURLSubs = allowURLSubs
        self.environment = environment
        self.customShell = customShell ?? ITAddressBookMgr.customShell(forProfile: profile)
        self.oldCWD = oldCWD
        self.forceUseOldCWD = forceUseOldCWD
        self.command = command
        self.isUTF8 = isUTF8?.boolValue ?? (iTermProfilePreferences.unsignedInteger(
            forKey: KEY_CHARACTER_ENCODING, inProfile: profile) == String.Encoding.utf8.rawValue)
        self.substitutions = substitutions
        self.windowController = windowController
        self.launchProfile = profile
        self.ready = ready
        self.completion = completion
    }

    var fromArrangement: Bool {
        if case .arrangement = origin { return true }
        return false
    }

    var arrangementName: String? {
        if case .arrangement(let name) = origin { return name }
        return nil
    }

    // Even opt-in diagnostics must not include launch arguments or secrets.
    override var description: String {
        let source: String
        switch origin {
        case .new: source = "new"
        case .arrangement: source = "arrangement"
        case .adoption(.shared): source = "shared"
        case .adoption(.reserved): source = "reserved"
        }
        return "<SessionLaunchRequest \(source) objectType=\(objectType.rawValue) canPrompt=\(canPrompt) utf8=\(isUTF8)>"
    }

    @MainActor
    @objc(performWithParameterPrompt:)
    func perform(parameterPrompt: @escaping SessionLaunchOperation.Prompt) {
        guard !submitted else {
            DLog("Ignoring a duplicate session launch request")
            return
        }
        submitted = true
        RLog("Submitting \(self)")
        SessionLaunchOperation(request: self, prompt: parameterPrompt).start()
    }
}
