import Foundation

/// Tracks the keys owned by a divorced pane as its shared and local profiles change.
@objc final class PTYSessionProfileOverrides: NSObject {
    typealias Profile = [AnyHashable: Any]
    @objc private(set) var fields = Set<String>()
    @objc private(set) var original: Profile?
    @objc private(set) var isDivorced = false
    private var decree = ""
    private static let identity: Set<String> = [KEY_GUID, KEY_ORIGINAL_GUID]

    func beginDivorce() {
        fields = Self.identity
        isDivorced = true
    }

    @objc(inheritFrom:decree:)
    func inherit(from parent: PTYSessionProfileOverrides, decree: String) {
        self.decree = decree
        fields = parent.fields.union(Self.identity)
        isDivorced = true
    }

    @objc func remarry() {
        isDivorced = false
        fields.removeAll()
        decree = ""
    }

    @objc(remarryWithOriginal:)
    func remarry(original: Profile?) {
        self.original = original
        remarry()
    }

    @objc(willInstallProfile:)
    func willInstall(_ profile: Profile) {
        // A restored arrangement or split may already have a local GUID.
        // A missing parent must not overwrite the snapshot needed for reset.
        if let guid = profile[KEY_ORIGINAL_GUID] as? String, let parent = sharedProfile(guid) {
            original = parent
        } else if original == nil {
            original = profile
        }
    }

    private func sharedProfile(_ guid: String?) -> Profile? {
        guid.flatMap { ProfileModel.sharedInstance()?.bookmark(withGuid: $0) }
    }

    private func localProfile(_ profile: Profile) -> Profile? {
        guard isDivorced, let guid = profile[KEY_GUID] as? String else { return nil }
        return ProfileModel.sessionsInstance()?.bookmark(withGuid: guid)
    }

    @objc(divorceSession:)
    @discardableResult
    func divorce(_ session: PTYSession) -> String {
        var profile = session.justProfile
        let current = profile[KEY_GUID] as? String
        if isDivorced, let current {
            it_assert(localProfile(profile) != nil,
                      "Missing session profile \(current). \(decree)\n\(ProfileModel.compressedLog() ?? "")")
            return current
        }
        guard let guid = ProfileModel.freshGuid(), let model = ProfileModel.sessionsInstance() else {
            it_fatalError("Cannot allocate a session profile")
        }
        let originalGUID = profile[KEY_ORIGINAL_GUID] as? String
        if originalGUID == nil || originalGUID != original?[KEY_GUID] as? String || sharedProfile(originalGUID) == nil {
            profile[KEY_ORIGINAL_GUID] = current
        }
        // Publish one fully formed local profile. Installing the shared GUID
        // and rewriting it later can expose that temporary identity to observers.
        profile[KEY_GUID] = guid
        decree = "Session profile \(guid) from \(current ?? "(unknown)")"
        ProfileModel.log(decree)
        beginDivorce()
        model.addBookmark(profile)
        guard let installed = model.bookmark(withGuid: guid) else {
            it_fatalError("Session profile disappeared during registration. \(decree)")
        }
        session.profile = installed
        return guid
    }

    @objc(selectProfile:forSession:preservingName:adjustWindow:)
    func select(_ profile: Profile, for session: PTYSession, preservingName: Bool, adjustWindow: Bool) {
        var selected = profile
        if preservingName, let name = session.justProfile[KEY_NAME] {
            selected[KEY_NAME] = name
        }
        // An outer automatic profile switch may already suppress window resizing.
        func applySelection() {
            session.profile = selected
            session.setPreferencesFromAddressBookEntry(selected)
        }
        if adjustWindow {
            applySelection()
        } else {
            session.withWindowAdjustmentDisabled { applySelection() }
        }
        remarry(original: profile)
    }

    private func install(_ updated: Profile, in session: PTYSession) {
        // Color and font changes compare against the old profile while applying.
        session.setPreferencesFromAddressBookEntry(updated)
        session.profile = updated
    }

    @objc(refreshSession:)
    func refresh(_ session: PTYSession) {
        guard let updated = localProfile(session.justProfile) else { return }
        installLocal(updated, in: session)
    }

    private func installLocal(_ updated: Profile, in session: PTYSession) {
        sessionChanged(from: session.justProfile, to: updated, shared: original)
        install(updated, in: session)
        NotificationCenter.default.post(name: Notification.Name(kSessionProfileDidChange), object: updated[KEY_GUID])
    }

    @objc(reloadSession:)
    func reload(_ session: PTYSession) -> Bool {
        let current = session.justProfile
        let local = localProfile(current)
        if let shared = sharedProfile(original?[KEY_GUID] as? String), !Self.equal(shared, original) {
            var updated = shared
            if isDivorced, let guid = current[KEY_GUID] as? String {
                updated = merge(shared: shared, latestSession: local ?? current, previousSession: current)
                ProfileModel.sessionsInstance()?.setBookmark(updated, withGuid: guid)
            }
            install(updated, in: session)
            original = shared
            return true
        }
        // A recorded session can legitimately have no live sessions-model entry.
        guard let local, !Self.equal(local, current) else { return false }
        installLocal(local, in: session)
        return true
    }

    @objc(applyModifications:toSession:reload:colors:)
    func apply(_ values: Profile, to session: PTYSession, reload: Bool, colors: PTYSessionColorOverrides) {
        let current = session.justProfile
        let pending = localProfile(current)
        var base = pending ?? current
        guard Self.modifications(values, change: base) else {
            if reload && !Self.equal(base, current) { _ = session.reloadProfile() }
            return
        }
        if let shared = sharedProfile(values[KEY_GUID] as? String) {
            session.setProfile(shared, preservingName: false, adjustWindow: true)
            if Self.profile(shared, isEffectivelyEqualTo: values) { return }
            base = session.justProfile
        }
        let updated = Self.profile(base, applying: values)
        guard !Self.profile(updated, isEffectivelyEqualTo: base) else {
            if reload && !Self.equal(base, current) { _ = session.reloadProfile() }
            return
        }
        let guid: String
        let result: Profile
        if isDivorced {
            // Replays without a live session-model entry have no editable copy.
            guard let identity = pending?[KEY_GUID] as? String else { return }
            guid = identity
            result = updated
        } else {
            guid = divorce(session)
            result = Self.profile(session.justProfile, applying: values)
        }
        colors.discardBaselines(for: values.keys.compactMap { $0 as? String })
        ProfileModel.perform(withLessLogging: session.tmuxMode != TMUX_NONE) {
            ProfileModel.sessionsInstance()?.setBookmark(result, withGuid: guid)
        }
        if reload { _ = session.reloadProfile() }
    }

    @objc(contains:) func contains(_ key: String) -> Bool { fields.contains(key) }

    func merge(shared: Profile, latestSession: Profile, previousSession: Profile? = nil) -> Profile {
        // Another writer may have edited the session model since the pane read its profile.
        // Start from that copy to preserve updates to locally owned keys.
        var merged = latestSession
        var keys = Set(shared.keys).union(latestSession.keys)
        if let previousSession { keys.formUnion(previousSession.keys) }
        for key in keys {
            guard let name = key as? String, !Self.identity.contains(name) else { continue }
            // A model edit can arrive before a shared profile reload, including
            // a new local field or a deletion that has not reached this pane.
            if let previousSession, !Self.equal(previousSession[key], latestSession[key]) {
                fields.insert(name)
            }
            if fields.contains(name) {
                if let inherited = shared[key] as? NSObject, inherited.isEqual(latestSession[key]) {
                    fields.remove(name)
                    DLog("Shared profile now matches local value of \(name)")
                }
            } else {
                merged[key] = shared[key]
            }
        }
        ProfileModel.log("DIVORCE_MERGE_END: finalGUID=\(String(describing: merged[KEY_GUID])), overriddenFields=\(fields)")
        return merged
    }

    func sessionChanged(from previous: Profile, to current: Profile, shared: Profile?) {
        for key in Set(current.keys).union(previous.keys) {
            guard let name = key as? String, !Self.identity.contains(name) else { continue }
            // A key removed from a local profile can remain an intentional removal,
            // including when the parent hasn't supplied a value for that key yet.
            if let new = current[key] as? NSObject, new.isEqual(shared?[key]) {
                fields.remove(name)
            } else {
                fields.insert(name)
            }
        }
        DLog("After session profile change overridden fields are \(fields)")
    }

    @objc(arrangementFieldsForProfile:replacement:)
    func arrangementFields(profile: Profile, replacement: Profile?) -> [String]? {
        guard !fields.isEmpty else { return nil }
        guard let replacement else { return Array(fields) }
        var result = fields
        for key in Set(profile.keys).union(replacement.keys) where !Self.equal(profile[key], replacement[key]) {
            if let name = key as? String { result.insert(name) }
        }
        return Array(result)
    }

    static func modifications(_ values: Profile, change profile: Profile) -> Bool {
        values.contains { key, value in
            guard let name = key as? String, !identity.contains(name) else { return false }
            return !equal(profile[key], value)
        }
    }

    static func profile(_ profile: Profile, applying values: Profile) -> Profile {
        var result = profile
        for (key, value) in values {
            guard let name = key as? String, !identity.contains(name) else { continue }
            result[key] = value is NSNull ? nil : value
        }
        return result
    }

    static func profile(_ first: Profile, isEffectivelyEqualTo second: Profile) -> Bool {
        for key in iTermProfilePreferences.nonDeprecatedKeys() {
            let lhs = iTermProfilePreferences.object(forKey: key, inProfile: first)
            let rhs = iTermProfilePreferences.object(forKey: key, inProfile: second)
            if !equal(lhs, rhs) { return false }
        }
        return true
    }

    private static func equal(_ lhs: Any?, _ rhs: Any?) -> Bool {
        NSObject.object(lhs as? NSObject, isEqualTo: rhs as? NSObject)
    }
}
