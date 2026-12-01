import AppKit

protocol PTYSessionColorProfile: AnyObject {
    var profile: [AnyHashable: Any]? { get }
    func setSessionSpecificProfileValues(_ newValues: [AnyHashable: Any])
}

extension PTYSession: PTYSessionColorProfile {}

/// Remembers Edit Session colors while the terminal temporarily overrides them.
@objc final class PTYSessionColorOverrides: NSObject {
    private weak var context: PTYSessionColorProfile?
    private let modeKey = KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE
    private var baselines = [String: Any]()

    init(context: PTYSessionColorProfile) {
        self.context = context
    }

    @objc(initWithSession:)
    convenience init(session: PTYSession) {
        self.init(context: session)
    }

    private struct Variants {
        let base: String
        var light: String { base + COLORS_LIGHT_MODE_SUFFIX }
        var dark: String { base + COLORS_DARK_MODE_SUFFIX }
        var all: [String] { [base, light, dark] }

        init(_ key: String) {
            for suffix in [COLORS_LIGHT_MODE_SUFFIX, COLORS_DARK_MODE_SUFFIX] where key.hasSuffix(suffix) {
                base = String(key.dropLast(suffix.count))
                return
            }
            base = key
        }
    }

    private var usesModes: Bool {
        iTermProfilePreferences.bool(forKey: modeKey, inProfile: context?.profile ?? [:])
    }

    @objc(discardBaselinesForKeys:)
    func discardBaselines(for keys: [String]) {
        for key in keys {
            baselines.removeValue(forKey: key)
        }
    }

    // The profile writer invalidates baselines when a user edits the profile.
    // Save the first values across that synchronous callback for terminal edits.
    private func preserve(_ keys: [String], includingMode: Bool, apply: () -> Void) {
        let profile = context?.profile
        var saved = [String: Any]()
        for key in keys {
            saved[key] = baselines[key] ?? profile?[key] ?? NSNull()
        }
        if includingMode {
            saved[modeKey] = baselines[modeKey] ?? usesModes
        }
        apply()
        baselines.merge(saved) { _, first in first }
    }

    @objc(setColor:profileKey:)
    func set(_ color: NSColor?, profileKey: String?) -> Bool {
        guard let color else { return false }
        guard let profileKey else { return true }
        let keys = Variants(profileKey).all
        let value = color.dictionaryValue
        preserve(keys, includingMode: true) {
            context?.setSessionSpecificProfileValues(Dictionary(uniqueKeysWithValues: keys.map { ($0, value) }))
        }
        return false
    }

    @objc(resetColorWithProfileKey:)
    func reset(profileKey: String?) -> Bool {
        guard let profileKey else { return false }
        let variants = Variants(profileKey)
        let mode = baselines[modeKey] as? NSNumber
        var restored = [String: Any]()
        for key in variants.all {
            restored[key] = baselines[key]
        }
        guard !restored.isEmpty else { return false }

        // When leaving separate appearance colors, the old profile may have
        // had only suffixed colors. Choose an actual color for its base key.
        if mode?.boolValue == true && !usesModes,
           let color = variants.all.compactMap({ restored[$0] }).first(where: { !($0 is NSNull) }) {
            restored[variants.base] = color
        }

        DLog("Restoring terminal color \(variants.base) from the session profile")
        discardBaselines(for: Array(restored.keys))
        context?.setSessionSpecificProfileValues(restored)
        if let mode, baselines.keys.allSatisfy({ $0 == modeKey }) {
            baselines.removeValue(forKey: modeKey)
            context?.setSessionSpecificProfileValues([modeKey: mode])
        }
        return true
    }

    @objc(applyPresetWithBaseKeys:apply:)
    func applyPreset(baseKeys: [String], apply: () -> Void) {
        let separate = usesModes
        let profile = context?.profile
        let keys = baseKeys.flatMap { key -> [String] in
            let variants = Variants(key)
            return separate ? [variants.light, variants.dark] : [variants.base]
        }.filter { profile?[$0] != nil }
        preserve(keys, includingMode: true, apply: apply)
    }

    @objc(setTabColor:fromEscapeSequence:)
    func setTabColor(_ color: NSColor?, fromEscapeSequence: Bool) {
        let separate = usesModes
        let enabled = separate ? Variants(KEY_USE_TAB_COLOR).all : [KEY_USE_TAB_COLOR]
        let colors = separate ? Variants(KEY_TAB_COLOR).all : [KEY_TAB_COLOR]
        let keys = enabled + colors
        if fromEscapeSequence && color == nil {
            let profile = context?.profile
            var restored = [String: Any]()
            for key in keys {
                restored[key] = baselines.removeValue(forKey: key) ?? profile?[key] ?? NSNull()
            }
            context?.setSessionSpecificProfileValues(restored)
            return
        }

        var changes = [String: Any]()
        for key in enabled {
            changes[key] = color != nil
        }
        if let color, let encoded = ITAddressBookMgr.encode(color) {
            for key in colors {
                changes[key] = encoded
            }
        }
        if fromEscapeSequence {
            preserve(keys, includingMode: false) { context?.setSessionSpecificProfileValues(changes) }
        } else {
            context?.setSessionSpecificProfileValues(changes)
        }
    }

    @objc(restoreColorsFromSlot:)
    func restoreColors(from slot: SavedColorsSlot) {
        var changes = [String: Any]()
        func add(_ key: String, _ color: NSColor) {
            let encoded = color.dictionaryValue
            for variant in Variants(key).all {
                changes[variant] = encoded
            }
        }
        add(KEY_FOREGROUND_COLOR, slot.text)
        add(KEY_BACKGROUND_COLOR, slot.background)
        add(KEY_SELECTED_TEXT_COLOR, slot.selectionText)
        add(KEY_SELECTION_COLOR, slot.selectionBackground)
        for (index, color) in slot.indexedColors.prefix(16).enumerated() {
            add(String(format: KEYTEMPLATE_ANSI_X_COLOR, index), color)
        }
        preserve(Array(changes.keys), includingMode: true) {
            context?.setSessionSpecificProfileValues(changes)
        }
    }
}
