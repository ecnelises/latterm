import AppKit

/// Make a pane independently of starting its task. Split and restoration
/// callers must be able to install the view before the job produces bytes.
@objc class iTermSessionFactory: NSObject {
    @objc var promptingDisabled = false

    @objc(newSessionWithProfile:parent:)
    func newSession(withProfile profile: [AnyHashable: Any], parent: PTYSession?) -> PTYSession {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let session = PTYSession(synthetic: false) else {
            it_fatalError("Unable to allocate a terminal session")
        }
        session.needsNewTerminalKeyboardForced = true
        if (profile[KEY_SHORT_LIVED_SINGLE_USE] as? NSNumber)?.boolValue == true {
            session.shortLivedSingleUse = true
        }
        session.profile = profile
        if let parent { session.setParentScope(parent.genericScope) }
        if let guid = profile[KEY_GUID] as? String, let name = profile[KEY_NAME] as? String {
            ProfileDocument.addToRecents(guid: guid, name: name)
        }
        return session
    }

    func attachOrLaunch(with request: SessionLaunchRequest) {
        // Directory providers may answer on their own queue. Literal
        // expressions and ordinary AppKit launches still finish inline.
        SessionLaunchOperation.onMain { [self] in
            request.perform { key, parent in
                if self.promptingDisabled { return "" }
                return SessionParameterSheet(key: key).run(in: parent)
            }
        }
    }
}
