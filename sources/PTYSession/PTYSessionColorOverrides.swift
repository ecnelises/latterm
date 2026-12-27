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

    enum TabColorChannel {
        case red
        case green
        case blue
    }

    static func tabColor(
        byReplacing channel: TabColorChannel,
        value: CGFloat,
        in currentColor: NSColor?
    ) -> NSColor {
        let base = currentColor ?? NSColor.it_colorInDefaultColorSpace(withRed: 0, green: 0, blue: 0, alpha: 0)
        switch channel {
        case .red:
            return base.it_color(withRed: value, green: base.greenComponent, blue: base.blueComponent, alpha: 1)
        case .green:
            return base.it_color(withRed: base.redComponent, green: value, blue: base.blueComponent, alpha: 1)
        case .blue:
            return base.it_color(withRed: base.redComponent, green: base.greenComponent, blue: value, alpha: 1)
        }
    }

    @objc(tabColorByReplacingRed:inColor:)
    static func tabColorByReplacingRed(_ red: CGFloat, in currentColor: NSColor?) -> NSColor {
        tabColor(byReplacing: .red, value: red, in: currentColor)
    }

    @objc(tabColorByReplacingGreen:inColor:)
    static func tabColorByReplacingGreen(_ green: CGFloat, in currentColor: NSColor?) -> NSColor {
        tabColor(byReplacing: .green, value: green, in: currentColor)
    }

    @objc(tabColorByReplacingBlue:inColor:)
    static func tabColorByReplacingBlue(_ blue: CGFloat, in currentColor: NSColor?) -> NSColor {
        tabColor(byReplacing: .blue, value: blue, in: currentColor)
    }

    @objc(resetColorWithKey:fromProfile:profileKey:dark:)
    func resetColor(
        withKey colorKey: Int32,
        fromProfile profile: [AnyHashable: Any]?,
        profileKey: String?,
        dark: Bool
    ) -> [NSNumber: Any] {
        guard let profile,
              let profileKey,
              let color = iTermProfilePreferences.color(forKey: profileKey, dark: dark, profile: profile) else {
            return [:]
        }
        context?.setSessionSpecificProfileValues([profileKey: color.dictionaryValue])
        return [:]
    }

    @objc(profileColorResetChangesForBaseKeys:overriddenKeys:originalProfile:)
    static func profileColorResetChanges(
        baseKeys: [String],
        overriddenKeys: Set<String>,
        originalProfile: [AnyHashable: Any]
    ) -> [String: Any] {
        let suffixes = ["", COLORS_DARK_MODE_SUFFIX, COLORS_LIGHT_MODE_SUFFIX]
        var changes: [String: Any] = [:]
        for baseKey in baseKeys {
            for suffix in suffixes {
                let key = baseKey + suffix
                guard overriddenKeys.contains(key) else {
                    continue
                }
                changes[key] = originalProfile[key] ?? NSNull()
            }
        }
        return changes
    }

    @objc(restoreColorsFromProfileWithBaseKeys:overrides:originalProfile:)
    func restoreColorsFromProfile(
        baseKeys: [String],
        overrides: PTYSessionProfileOverrides,
        originalProfile: [AnyHashable: Any]
    ) {
        let suffixes = ["", COLORS_DARK_MODE_SUFFIX, COLORS_LIGHT_MODE_SUFFIX]
        var changes: [String: Any] = [:]
        for baseKey in baseKeys {
            for suffix in suffixes {
                let key = baseKey + suffix
                guard overrides.contains(key) else {
                    continue
                }
                changes[key] = originalProfile[key] ?? NSNull()
            }
        }
        guard !changes.isEmpty else {
            return
        }
        context?.setSessionSpecificProfileValues(changes)
    }

    @objc(profileColorsSnapshotForProfile:previousProfile:dark:)
    static func profileColorsSnapshot(
        forProfile profile: [AnyHashable: Any],
        previousProfile: [AnyHashable: Any]?,
        dark: Bool
    ) -> PTYSessionProfileColorsSnapshot {
        let colorTable = PTYSessionProfilePalette.table(profile: profile, dark: dark)
        let prev = previousProfile ?? [:]
        let prevSelectedKey = iTermAmendedColorKey(KEY_USE_SELECTED_TEXT_COLOR, prev, dark)
        let nextSelectedKey = iTermAmendedColorKey(KEY_USE_SELECTED_TEXT_COLOR, profile, dark)
        let didUseSelectedTextColor = iTermProfilePreferences.bool(forKey: prevSelectedKey, inProfile: prev)
        let willUseSelectedTextColor = iTermProfilePreferences.bool(forKey: nextSelectedKey, inProfile: profile)

        let harmonizeKey = iTermAmendedColorKey(KEY_HARMONIZE_256_COLORS, profile, dark)
        let harmonize = iTermProfilePreferences.bool(forKey: harmonizeKey, inProfile: profile)

        let cursorGuideColorKey = iTermAmendedColorKey(KEY_CURSOR_GUIDE_COLOR, profile, dark)
        let cursorGuideColor = (iTermProfilePreferences.object(forKey: cursorGuideColorKey, inProfile: profile) as? NSDictionary)?
            .colorValue(forKey: cursorGuideColorKey)

        let useCursorGuideKey = iTermAmendedColorKey(KEY_USE_CURSOR_GUIDE, profile, dark)
        let useCursorGuide = iTermProfilePreferences.bool(forKey: useCursorGuideKey, inProfile: profile)

        let useActivePaneBorderKey = iTermAmendedColorKey(KEY_USE_ACTIVE_PANE_BORDER, profile, dark)
        let useActivePaneBorder = iTermProfilePreferences.bool(forKey: useActivePaneBorderKey, inProfile: profile)

        let activePaneBorderColorKey = iTermAmendedColorKey(KEY_ACTIVE_PANE_BORDER_COLOR, profile, dark)
        let activePaneBorderColor = (iTermProfilePreferences.object(forKey: activePaneBorderColorKey, inProfile: profile) as? NSDictionary)?
            .colorValue(forKey: activePaneBorderColorKey)

        let smartCursorColorKey = iTermAmendedColorKey(KEY_SMART_CURSOR_COLOR, profile, dark)
        let smartCursorColor = iTermProfilePreferences.bool(forKey: smartCursorColorKey, inProfile: profile)

        let minimumContrastKey = iTermAmendedColorKey(KEY_MINIMUM_CONTRAST, profile, dark)
        let minimumContrast = Float(iTermProfilePreferences.float(forKey: minimumContrastKey, inProfile: profile))

        return PTYSessionProfileColorsSnapshot(
            colorTable: colorTable,
            harmonize: harmonize,
            selectedTextColorChanged: didUseSelectedTextColor != willUseSelectedTextColor,
            willUseSelectedTextColor: willUseSelectedTextColor,
            cursorGuideColor: cursorGuideColor,
            useCursorGuide: useCursorGuide,
            useActivePaneBorder: useActivePaneBorder,
            activePaneBorderColor: activePaneBorderColor,
            smartCursorColor: smartCursorColor,
            minimumContrast: minimumContrast,
            minimumContrastKey: minimumContrastKey
        )
    }
}

@objc final class PTYSessionProfileColorsSnapshot: NSObject {
    @objc let colorTable: [NSNumber: Any]
    @objc let harmonize: Bool
    @objc let selectedTextColorChanged: Bool
    @objc let willUseSelectedTextColor: Bool
    @objc let cursorGuideColor: NSColor?
    @objc let useCursorGuide: Bool
    @objc let useActivePaneBorder: Bool
    @objc let activePaneBorderColor: NSColor?
    @objc let smartCursorColor: Bool
    @objc let minimumContrast: Float
    @objc let minimumContrastKey: String

    init(
        colorTable: [NSNumber: Any],
        harmonize: Bool,
        selectedTextColorChanged: Bool,
        willUseSelectedTextColor: Bool,
        cursorGuideColor: NSColor?,
        useCursorGuide: Bool,
        useActivePaneBorder: Bool,
        activePaneBorderColor: NSColor?,
        smartCursorColor: Bool,
        minimumContrast: Float,
        minimumContrastKey: String
    ) {
        self.colorTable = colorTable
        self.harmonize = harmonize
        self.selectedTextColorChanged = selectedTextColorChanged
        self.willUseSelectedTextColor = willUseSelectedTextColor
        self.cursorGuideColor = cursorGuideColor
        self.useCursorGuide = useCursorGuide
        self.useActivePaneBorder = useActivePaneBorder
        self.activePaneBorderColor = activePaneBorderColor
        self.smartCursorColor = smartCursorColor
        self.minimumContrast = minimumContrast
        self.minimumContrastKey = minimumContrastKey
        super.init()
    }
}
