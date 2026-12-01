import Foundation

/// Tracks the keys owned by a divorced pane as its shared and local profiles change.
@objc final class PTYSessionProfileOverrides: NSObject {
    typealias Profile = [AnyHashable: Any]
    @objc private(set) var fields = Set<String>()
    private static let identity: Set<String> = [KEY_GUID, KEY_ORIGINAL_GUID]

    @objc func clear() { fields.removeAll() }
    @objc func beginDivorce() { fields = Self.identity }
    @objc(inheritFrom:) func inherit(from parent: PTYSessionProfileOverrides) { fields = parent.fields }
    @objc(contains:) func contains(_ key: String) -> Bool { fields.contains(key) }

    @objc(mergeShared:latestSessionProfile:)
    func merge(shared: Profile, latestSession: Profile) -> Profile {
        // Another writer may have edited the session model since the pane read its profile.
        // Start from that copy to preserve updates to locally owned keys.
        var merged = latestSession
        let keys = Set(shared.keys).union(latestSession.keys)
        for key in keys {
            guard let name = key as? String else { continue }
            if fields.contains(name) {
                if let inherited = shared[key] as? NSObject, inherited.isEqual(latestSession[key]) {
                    fields.remove(name)
                    DLog("Shared profile now matches local value of \(name)")
                    if Self.identity.contains(name) { ProfileModel.log("DIVORCE_CRITICAL: removed matching identity field \(name)") }
                }
            } else {
                if Self.identity.contains(name) {
                    ProfileModel.log("DIVORCE_GUID_UPDATE: inheriting \(name) from shared profile")
                }
                merged[key] = shared[key]
            }
        }
        ProfileModel.log("DIVORCE_MERGE_END: finalGUID=\(String(describing: merged[KEY_GUID])), overriddenFields=\(fields)")
        return merged
    }

    @objc(sessionChangedFrom:to:shared:)
    func sessionChanged(from previous: Profile, to current: Profile, shared: Profile?) {
        for key in Set(current.keys).union(previous.keys) {
            guard let name = key as? String else { continue }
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

    @objc(modifications:changeProfile:)
    static func modifications(_ values: Profile, change profile: Profile) -> Bool {
        values.contains { key, value in
            guard let name = key as? String, !identity.contains(name) else { return false }
            return !equal(profile[key], value)
        }
    }

    @objc(profile:applyingModifications:)
    static func profile(_ profile: Profile, applying values: Profile) -> Profile {
        var result = profile
        for (key, value) in values {
            guard let name = key as? String, !identity.contains(name) else { continue }
            result[key] = value is NSNull ? nil : value
        }
        return result
    }

    @objc(profile:isEffectivelyEqualTo:)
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
