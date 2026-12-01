import AppKit

/// Presentation state shared by saved arrangements, archives and crash recovery.
@objc final class PTYSessionArrangementState: NSObject {
    private enum Key {
        static let name = "Name Controller State"
        static let activity = "Last Activity Ordinal"
        static let variables = "Variables"
        static let clippings = "Clippings"
        static let archive = "Clippings Archive"
        static let archiveIndex = "Clippings View Index"
        static let visible = "Clippings Visible"
        static let autoSend = "Auto Send Clippings When Idle"
        static let autoReview = "Auto Request Review When Idle"
        static let prompt = "Code Review Last Prompt"
    }

    @objc(restorePresentation:session:attached:)
    static func restorePresentation(_ arrangement: NSDictionary, session: PTYSession, attached: Bool) {
        session.nameController.restoreName(fromStateDictionary: arrangement[Key.name] as? [AnyHashable: Any])
        if let ordinal = arrangement[Key.activity] as? NSNumber {
            session.lastActivityOrdinal = ordinal.intValue
            FocusOrder.instance.ratchet(to: ordinal.intValue)
        }
        guard let variables = arrangement[Key.variables] as? [String: Any] else { return }
        for (name, value) in variables {
            // Legacy states also saved the global namespace. Bindings to
            // scopes, the live broadcasting flag and a new PTY must survive restore.
            guard !name.hasPrefix("iterm2."), name != iTermVariableKeyIsBroadcastSource,
                  attached || name != iTermVariableKeySessionTTY,
                  !(session.genericScope.value(forVariableName: name) is iTermVariables) else { continue }
            _ = session.genericScope.setValue(value, forVariableNamed: name)
        }
        session.textview?.setBadgeLabel(session.badgeLabel)
    }

    @objc(encodeNameOfSession:with:)
    static func encodeName(of session: PTYSession, with encoder: iTermEncoderAdapter) {
        encoder.setObject(session.nameController.stateDictionary(), forKey: Key.name)
    }

    @objc(encodeVariables:with:)
    static func encodeVariables(_ variables: iTermVariables, with encoder: iTermEncoderAdapter) {
        encoder.setObject(variables.encodableDictionaryValue, forKey: Key.variables)
    }

    @objc(encodeActivityOfSession:with:)
    static func encodeActivity(of session: PTYSession, with encoder: iTermEncoderAdapter) {
        if session.lastActivityOrdinal > 0 { encoder.setObject(session.lastActivityOrdinal, forKey: Key.activity) }
    }

    @objc(restoreClippings:session:)
    static func restoreClippings(_ arrangement: NSDictionary, session: PTYSession) {
        if let live = arrangement[Key.clippings] as? [[String: String]] {
            session.setLocalClippingsFromDictionaries(live)
        }
        if let archive = arrangement[Key.archive] as? [[[String: String]]] {
            session.setLocalClippingsArchiveFromDictionaries(archive)
        }
        // A stale archive index can only be checked once the snapshots have decoded.
        if let index = arrangement[Key.archiveIndex] as? NSNumber {
            session.localClippingsViewIndex = PTYSession.clampClippingsViewIndex(index.intValue,
                                                                                 archiveCount: session.localClippingsArchive.count)
        }
        session.clippingsVisible = (arrangement[Key.visible] as? NSNumber)?.boolValue ?? false
        session.autoSendClippingsWhenIdle = (arrangement[Key.autoSend] as? NSNumber)?.boolValue ?? false
        session.autoRequestReviewWhenIdle = (arrangement[Key.autoReview] as? NSNumber)?.boolValue ?? false
    }

    @objc(encodeClippingsOfSession:with:)
    static func encodeClippings(of session: PTYSession, with encoder: iTermEncoderAdapter) {
        let live = session.localClippingsAsDictionaries
        if !live.isEmpty { encoder.setObject(live, forKey: Key.clippings) }
        let archive = session.localClippingsArchiveAsDictionaries
        if !archive.isEmpty { encoder.setObject(archive, forKey: Key.archive) }
        let index = session.localClippingsViewIndex
        if index != -1 { encoder.setObject(index, forKey: Key.archiveIndex) }
        encoder.setObject(session.clippingsVisible, forKey: Key.visible)
        if session.autoSendClippingsWhenIdle { encoder.setObject(true, forKey: Key.autoSend) }
        if session.autoRequestReviewWhenIdle { encoder.setObject(true, forKey: Key.autoReview) }
        if let prompt = session.codeReviewLastUsedPrompt { encoder.setObject(prompt, forKey: Key.prompt) }
    }

    @objc(restoreLastPrompt:session:)
    static func restoreLastPrompt(_ arrangement: NSDictionary, session: PTYSession) {
        if let prompt = arrangement[Key.prompt] as? String { session.codeReviewLastUsedPrompt = prompt }
    }
}
