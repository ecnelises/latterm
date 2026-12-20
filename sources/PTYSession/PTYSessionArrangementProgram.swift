import AppKit

/// Decodes the restart information saved with a session. Old arrangements may
/// include only part of it. Those fields are restored on the session, but the
/// new job takes its command, environment and encoding from the profile.
@objc final class PTYSessionArrangementProgram: NSObject {
    @objc var command: String?
    @objc let customShell: String?
    @objc let environment: [AnyHashable: Any]?
    @objc let utf8: NSNumber?
    @objc let substitutions: [AnyHashable: Any]?
    let complete: Bool

    @objc(initWithCommand:customShell:environment:isUTF8:substitutions:)
    init(command: String, customShell: String?, environment: [AnyHashable: Any]?,
         isUTF8: Bool, substitutions: [AnyHashable: Any]?) {
        self.command = command
        self.customShell = customShell
        self.environment = environment ?? [:]
        self.utf8 = NSNumber(value: isUTF8)
        self.substitutions = substitutions ?? [:]
        complete = true
    }

    @objc(initWithArrangement:)
    init(arrangement: NSDictionary) {
        let descriptor = arrangement[SESSION_ARRANGEMENT_PROGRAM] as? [String: Any]
        let recognized: Bool
        switch descriptor?[kProgramType] as? String {
        case kProgramTypeShellLauncher:
            recognized = true
            customShell = nil
            command = ITAddressBookMgr.shellLauncherCommand(withCustomShell: nil)
        case kProgramTypeCustomShell:
            recognized = true
            customShell = descriptor?[kCustomShell] as? String
            command = ITAddressBookMgr.shellLauncherCommand(withCustomShell: customShell)
        case kProgramTypeCommand:
            recognized = true
            customShell = nil
            command = descriptor?[kProgramCommand] as? String
        default:
            recognized = false
            customShell = nil
            command = nil
        }
        environment = arrangement[SESSION_ARRANGEMENT_ENVIRONMENT] as? [AnyHashable: Any]
        let encoding = arrangement[SESSION_ARRANGEMENT_IS_UTF_8]
        utf8 = (encoding as? NSNumber) ?? (encoding as? NSString).map { NSNumber(value: $0.boolValue) }
        substitutions = arrangement[SESSION_ARRANGEMENT_SUBSTITUTIONS] as? [AnyHashable: Any]
        complete = recognized && environment != nil && utf8 != nil && substitutions != nil
    }

    @objc(usesShellLauncher:customShell:)
    static func usesShellLauncher(_ command: String?, customShell: String?) -> Bool {
        guard let command else { return false }
        return command == ITAddressBookMgr.shellLauncherCommand(withCustomShell: customShell)
    }

    @objc(encodeCommand:customShell:)
    static func encode(command: String?, customShell: String?) -> [String: String]? {
        guard let command else { return nil }
        if usesShellLauncher(command, customShell: customShell) {
            if let customShell, !customShell.isEmpty {
                return [kProgramType: kProgramTypeCustomShell, kCustomShell: customShell]
            }
            return [kProgramType: kProgramTypeShellLauncher]
        }
        return [kProgramType: kProgramTypeCommand, kProgramCommand: command]
    }

    @objc(requestForSession:type:oldCWD:hasContents:arrangementName:completion:)
    func request(for session: PTYSession, type: iTermObjectType, oldCWD: String?, hasContents: Bool,
                 arrangementName: String?, completion: @escaping (PTYSession?, Bool) -> Void) -> iTermSessionAttachOrLaunchRequest {
        var launchCommand = complete ? command : nil
        if oldCWD != nil, let command = launchCommand,
           command == ITAddressBookMgr.standardLoginCommand() || command == ITAddressBookMgr.legacyStandardLoginCommand() {
            // A bare login command would discard the restored directory.
            launchCommand = ITAddressBookMgr.shellLauncherCommand(withCustomShell: customShell)
        }
        let request = iTermSessionAttachOrLaunchRequest(session: session, canPrompt: false, objectType: type,
                                                        hasServerConnection: false, serverConnection: iTermGeneralServerConnection(),
                                                        urlString: nil, allowURLSubs: false,
                                                        environment: complete ? environment : [:],
                                                        customShell: complete ? customShell : nil, oldCWD: oldCWD,
                                                        forceUseOldCWD: hasContents && !(oldCWD ?? "").isEmpty,
                                                        command: launchCommand, isUTF8: complete ? utf8 : nil,
                                                        substitutions: complete ? substitutions : nil,
                                                        windowController: session.delegate?.realParentWindow() as? PseudoTerminal,
                                                        ready: nil, completion: completion)
        request.fromArrangement = true
        request.arrangementName = arrangementName
        return request
    }
}
