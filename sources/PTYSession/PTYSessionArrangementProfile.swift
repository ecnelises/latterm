import AppKit

/// Resolves the profile a restored pane will use before attaching its screen or launching a job.
@objc final class PTYSessionArrangementProfile: NSObject {
    typealias Profile = [AnyHashable: Any]

    @objc private(set) var profile: Profile?
    @objc private(set) var needsDivorce = false
    @objc let missingProfile: Bool

    @objc(initWithArrangement:)
    convenience init(arrangement: NSDictionary) {
        let model = ProfileModel.sharedInstance()
        self.init(arrangement: arrangement, dark: NSApp.effectiveAppearance.it_isDark,
                  lookup: { model?.bookmark(withGuid: $0) }, defaultProfile: { model?.defaultBookmark() })
    }

    init(arrangement: NSDictionary, dark: Bool, lookup: (String) -> Profile?, defaultProfile: () -> Profile?) {
        let saved = arrangement[SESSION_ARRANGEMENT_BOOKMARK] as? Profile
        let guid = saved?[KEY_GUID] as? String
        let originalGUID = saved?[KEY_ORIGINAL_GUID] as? String
        let shared = guid.flatMap(lookup)
        let original = shared == nil ? originalGUID.flatMap(lookup) : nil
        missingProfile = shared == nil && original == nil
        needsDivorce = shared == nil && saved != nil
        profile = shared ?? saved ?? defaultProfile()
        super.init()

        guard var resolved = profile else { return }
        if let fonts = arrangement[SESSION_ARRANGEMENT_FONT_OVERRIDES] as? Profile {
            resolved.merge(fonts) { _, override in override }
            resolved = resolved.filter { !($0.value is NSNull) }
        }
        if let map = arrangement[SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES] as? Profile {
            resolved[KEY_KEYBOARD_MAP] = map
        }
        switch iTermMigrationHelper.shouldRemoveDeprecatedKeyMappings() {
        case .yes, .noneFound:
            if let map = resolved[KEY_KEYBOARD_MAP] as? Profile,
               let migrated = iTermMigrationHelper.keyMappingsByRemovingDeprecatedKeyMappings(from: map) {
                resolved[KEY_KEYBOARD_MAP] = migrated
            }
        default:
            break
        }

        var preserved = Set([KEY_GUID, KEY_ORIGINAL_GUID])
        if arrangement[SESSION_ARRANGEMENT_TMUX_PANE] != nil,
           let color = arrangement[SESSION_ARRANGEMENT_TMUX_TAB_COLOR] as? String {
            let changes = Self.tabColorChanges(color, profile: resolved, dark: dark)
            if !changes.isEmpty {
                needsDivorce = true
                preserved.formUnion(changes.keys)
                resolved.merge(changes) { _, override in override }
            }
        }

        if needsDivorce {
            let underlyingGUID = shared != nil ? guid : (original != nil ? originalGUID : nil)
            if let underlyingGUID {
                resolved[KEY_ORIGINAL_GUID] = underlyingGUID
            }
            resolved[KEY_GUID] = ProfileModel.freshGuid()

            // Old arrangements may have no list of overrides. Their entire saved
            // profile remains authoritative. Newer arrangements inherit current
            // settings except for fields explicitly changed in this pane.
            if let fields = arrangement[SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS] as? [String],
               var underlying = shared ?? original {
                preserved.formUnion(fields)
                for key in preserved {
                    underlying[key] = resolved[key]
                }
                resolved = underlying
            }
        }
        profile = resolved
    }

    @objc(setCustomLocale:inProfile:model:)
    static func setCustomLocale(_ locale: String?, in profile: Profile, model: ProfileModel) {
        let guid = profile[KEY_GUID] as? String
        var update: Profile = [KEY_SET_LOCALE_VARS: locale == nil ? iTermSetLocalVarsMode.minimal.rawValue :
                                                                   iTermSetLocalVarsMode.custom.rawValue]
        update[KEY_CUSTOM_LOCALE] = locale
        iTermProfilePreferences.setObjectsFrom(update, inProfile: profile, model: model)
        NotificationCenter.default.post(name: Notification.Name(kSessionProfileDidChange), object: guid)
    }

    @objc(repairArrangement:customLocale:)
    static func repair(arrangement: NSDictionary, customLocale: String?) -> NSDictionary {
        guard let sharedModel = ProfileModel.sharedInstance(), let sessionModel = ProfileModel.sessionsInstance() else { return arrangement }
        return repair(arrangement: arrangement, locale: customLocale,
                      lookup: { sharedModel.bookmark(withGuid: $0) },
                      defaultProfile: { sharedModel.defaultBookmark() },
                      updateShared: { setCustomLocale(customLocale, in: $0, model: sharedModel) },
                      updateSession: { setCustomLocale(customLocale, in: $0, model: sessionModel) })
    }

    static func repair(arrangement: NSDictionary, locale: String?, lookup: (String) -> Profile?,
                       defaultProfile: () -> Profile?, updateShared: (Profile) -> Void,
                       updateSession: (Profile) -> Void) -> NSDictionary {
        let saved = arrangement[SESSION_ARRANGEMENT_BOOKMARK] as? Profile
        if let guid = saved?[KEY_GUID] as? String, let shared = lookup(guid) {
            updateShared(shared)
            return arrangement
        }
        let modified = arrangement.mutableCopy() as! NSMutableDictionary
        if let original = saved?[KEY_ORIGINAL_GUID] as? String, var profile = lookup(original) {
            let overrides = arrangement[SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS] as? [String] ?? []
            let localeFields: Set<String> = [KEY_CUSTOM_LOCALE, KEY_SET_LOCALE_VARS]
            if !localeFields.isDisjoint(with: overrides) {
                updateSession(profile)
                modified[SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS] = Array(localeFields.union(overrides))
            }
            if let locale {
                profile[KEY_CUSTOM_LOCALE] = locale
                profile[KEY_SET_LOCALE_VARS] = iTermSetLocalVarsMode.custom.rawValue
            } else {
                profile[KEY_SET_LOCALE_VARS] = iTermSetLocalVarsMode.minimal.rawValue
            }
            modified[SESSION_ARRANGEMENT_BOOKMARK] = profile
        } else if var profile = saved {
            // When the original was deleted, repair the embedded copy directly.
            updateSession(profile)
            profile[KEY_CUSTOM_LOCALE] = locale
            profile[KEY_SET_LOCALE_VARS] = iTermSetLocalVarsMode.custom.rawValue
            modified[SESSION_ARRANGEMENT_BOOKMARK] = profile
        } else if let profile = defaultProfile() {
            updateShared(profile)
            modified[SESSION_ARRANGEMENT_BOOKMARK] = defaultProfile()
        } else {
            return arrangement
        }
        return modified
    }

    private static func tabColorChanges(_ value: String, profile: Profile, dark: Bool) -> [String: Any] {
        let enabled = iTermProfilePreferences.bool(forTabColorKey: KEY_USE_TAB_COLOR, dark: dark, profile: profile)
        let enableKey = iTermAmendedColorKey(KEY_USE_TAB_COLOR, profile, dark)
        if let color = NSColor(fromHexString: value), let encoded = ITAddressBookMgr.encode(color) {
            let previous = iTermProfilePreferences.object(forTabColorKey: KEY_TAB_COLOR, dark: dark, profile: profile)
            if enabled && NSObject.object(previous as? NSObject, isApproximatelyEqualTo: encoded as NSDictionary,
                                          epsilon: 1.0 / 255.0) {
                return [:]
            }
            let colorKey = iTermAmendedColorKey(KEY_TAB_COLOR, profile, dark)
            return [colorKey: encoded, enableKey: true]
        }
        if enabled && value == iTermTmuxTabColorNone {
            return [enableKey: false]
        }
        return [:]
    }
}
