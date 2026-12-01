import AppKit
import Carbon

extension VT100MutableScreenConfiguration {
    /// KVO records every setter in dirtyKeyPaths. Avoid setting unchanged values
    /// so the mutation thread only processes fields that actually changed.
    private func update<T: Equatable>(_ key: ReferenceWritableKeyPath<VT100MutableScreenConfiguration, T>,
                                      _ value: T, dirty: inout Bool) {
        if self[keyPath: key] != value {
            self[keyPath: key] = value
            dirty = true
        }
    }

    @objc(updateSessionWithGuid:unicodeVersion:doubleWidth:tmux:logging:alert:publishing:)
    func updateSession(guid: String?, unicodeVersion: Int, doubleWidth: Bool, tmux: Bool,
                       logging: Bool, alert: Bool, publishing: Bool) -> Bool {
        var dirty = false
        update(\.sessionGuid, guid, dirty: &dirty)
        update(\.treatAmbiguousCharsAsDoubleWidth, doubleWidth, dirty: &dirty)
        update(\.unicodeVersion, unicodeVersion, dirty: &dirty)
        update(\.isTmuxClient, tmux, dirty: &dirty)
        update(\.loggingEnabled, logging, dirty: &dirty)
        update(\.alertOnNextMark, alert, dirty: &dirty)
        update(\.publishing, publishing, dirty: &dirty)
        return dirty
    }

    @objc(updateWindowWithFrame:grid:cellSize:screenScale:miniaturized:visible:iconTitle:windowTitle:dimming:)
    func updateWindow(frame: CGRect, grid: VT100GridSize, cellSize: CGSize, screenScale: CGFloat, miniaturized: Bool,
                      visible: Bool, iconTitle: String?, windowTitle: String?, dimming: Double) -> Bool {
        var dirty = false
        update(\.windowFrame, frame, dirty: &dirty)
        update(\.theoreticalGridSize, grid, dirty: &dirty)
        update(\.cellSize, cellSize, dirty: &dirty)
        update(\.backingScaleFactor, screenScale, dirty: &dirty)
        update(\.miniaturized, miniaturized, dirty: &dirty)
        update(\.sessionIsVisible, visible, dirty: &dirty)
        update(\.iconTitle, iconTitle, dirty: &dirty)
        update(\.windowTitle, windowTitle, dirty: &dirty)
        update(\.dimmingAmount, dimming, dirty: &dirty)
        update(\.dimOnlyText, iTermPreferences.dimOnlyText(), dirty: &dirty)
        if maximumTheoreticalImageDimension == 0 {
            maximumTheoreticalImageDimension = 16384
            dirty = true
        }
        return dirty
    }

    @objc(updatePermissionsWithPrinting:clearScrollback:osc52:)
    func updatePermissions(printing: Bool, clearScrollback: Bool, osc52: Bool) -> Bool {
        var dirty = false
        update(\.printingAllowed, printing, dirty: &dirty)
        update(\.clearScrollbackAllowed, clearScrollback, dirty: &dirty)
        update(\.clipboardAccessAllowed, iTermPreferences.allowClipboardAccessFromTerminal(), dirty: &dirty)
        update(\.osc52, osc52, dirty: &dirty)
        return dirty
    }

    @objc(updateComposerEnabled:desiredRows:)
    func updateComposer(enabled: Bool, desiredRows: NSNumber?) -> Bool {
        var dirty = false
        update(\.desiredComposerRows, desiredRows, dirty: &dirty)
        update(\.autoComposerEnabled, enabled, dirty: &dirty)
        update(\.useLineStyleMarks, enabled || iTermAdvancedSettingsModel.alwaysUseLineStyleMarks(), dirty: &dirty)
        return dirty
    }

    @objc(applyProfile:name:dark:triggers:)
    func applyProfile(_ profile: [AnyHashable: Any], name: String?, dark: Bool, triggers: EventTriggerEvaluator) {
        func flag(_ key: String) -> Bool { iTermProfilePreferences.bool(forKey: key, inProfile: profile) }
        func colorSetting(_ key: String) -> Double {
            iTermProfilePreferences.float(forKey: iTermAmendedColorKey(key, profile, dark), inProfile: profile)
        }

        if darkMode != dark { darkMode = dark }
        shouldPlacePromptAtFirstColumn = flag(KEY_PLACE_PROMPT_AT_FIRST_COLUMN)
        enableTriggersInInteractiveApps = flag(KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS)
        triggerParametersUseInterpolatedStrings = flag(KEY_TRIGGERS_USE_INTERPOLATED_STRINGS)
        let definitions = iTermProfilePreferences.object(forKey: KEY_TRIGGERS, inProfile: profile) as? [[String: Any]] ?? []
        triggerProfileDicts = definitions
        triggers.loadFromProfileArray(definitions)
        triggers.triggerParametersUseInterpolatedStrings = triggerParametersUseInterpolatedStrings
        useSeparateColorsForLightAndDarkMode = flag(KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE)
        minimumContrast = Float(colorSetting(KEY_MINIMUM_CONTRAST))
        faintTextAlpha = Float(colorSetting(KEY_FAINT_TEXT_ALPHA))
        mutingAmount = colorSetting(KEY_CURSOR_BOOST)
        let raw = iTermProfilePreferences.integer(forKey: KEY_UNICODE_NORMALIZATION, inProfile: profile)
        normalization = iTermUnicodeNormalization(rawValue: UInt(bitPattern: raw)) ?? .none
        appendToScrollbackWithStatusBar = flag(KEY_SCROLLBACK_WITH_STATUS_BAR)
        saveToScrollbackInAlternateScreen = flag(KEY_SCROLLBACK_IN_ALTERNATE_SCREEN)
        unlimitedScrollback = flag(KEY_UNLIMITED_SCROLLBACK)
        reduceFlicker = flag(KEY_REDUCE_FLICKER)
        maxScrollbackLines = iTermProfilePreferences.int(forKey: KEY_SCROLLBACK_LINES, inProfile: profile)
        profileName = name
        terminalCanChangeBlink = flag(KEY_ALLOW_CHANGE_CURSOR_BLINK)
        optionIsMetaForSpecialChars = !flag(KEY_TREAT_OPTION_AS_ALT)
        audibleBell = !flag(KEY_SILENCE_BELL)
        showBellIndicator = flag(KEY_VISUAL_BELL)
        flashBell = flag(KEY_FLASHING_BELL)
        postUserNotifications = flag(KEY_BOOKMARK_USER_NOTIFICATIONS)
        cursorBlinks = flag(KEY_BLINKING_CURSOR)
        allowTitleReporting = flag(KEY_ALLOW_TITLE_REPORTING)
        allowAlternateMouseScroll = flag(KEY_ALLOW_ALTERNATE_MOUSE_SCROLL)
    }

    /// The keyboard handler digest is the invalidation key for terminal capability replies.
    @objc(updateTerminfoWithDigest:keypress:)
    func updateTerminfo(digest: [AnyHashable: Any], keypress: (UInt16, NSEvent.ModifierFlags, String) -> String?) -> Bool {
        if let terminalValuesDigest, (terminalValuesDigest as NSDictionary).isEqual(to: digest) { return false }
        terminalValuesDigest = digest
        var values = [String: Any]()
        for key in Self.terminfoKeys {
            values[key.name] = keypress(UInt16(key.code), key.flags, key.characters) as Any? ?? NSNull()
        }
        terminfoValues = values
        return true
    }

    private struct TerminfoKey {
        let name: String
        let code: Int
        let flags: NSEvent.ModifierFlags
        let characters: String

        init(_ name: String, _ code: Int, _ character: Int, _ flags: NSEvent.ModifierFlags = .function) {
            self.name = name
            self.code = code
            self.flags = flags
            characters = String(UnicodeScalar(character)!)
        }
    }

    private static let terminfoKeys: [TerminfoKey] = {
        let functionCodes = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                             kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19]
        let functions = functionCodes.enumerated().map { index, code in
            let name = index < 9 ? "k\(index + 1)" : (index == 9 ? "k;" : "F\(index - 9)")
            return TerminfoKey(name, code, NSF1FunctionKey + index)
        }
        return functions + [
            TerminfoKey("kb", kVK_Delete, 0x7f, []),
            TerminfoKey("@8", kVK_Return, 0x0d),
            TerminfoKey("kD", kVK_ForwardDelete, NSDeleteFunctionKey),
            TerminfoKey("kd", kVK_DownArrow, NSDownArrowFunctionKey),
            TerminfoKey("@7", kVK_End, NSEndFunctionKey),
            TerminfoKey("kh", kVK_Home, NSHomeFunctionKey),
            TerminfoKey("kl", kVK_LeftArrow, NSLeftArrowFunctionKey),
            TerminfoKey("kN", kVK_PageDown, NSPageDownFunctionKey),
            TerminfoKey("kP", kVK_PageUp, NSPageUpFunctionKey),
            TerminfoKey("kr", kVK_RightArrow, NSRightArrowFunctionKey),
            TerminfoKey("ku", kVK_UpArrow, NSUpArrowFunctionKey),
            TerminfoKey("*4", kVK_ForwardDelete, NSDeleteFunctionKey, [.function, .shift]),
            TerminfoKey("*7", kVK_End, NSEndFunctionKey, [.function, .shift]),
            TerminfoKey("#2", kVK_Home, NSHomeFunctionKey, [.function, .shift]),
            TerminfoKey("#4", kVK_LeftArrow, NSLeftArrowFunctionKey, [.function, .numericPad, .shift]),
            TerminfoKey("%i", kVK_RightArrow, NSRightArrowFunctionKey, [.function, .numericPad, .shift])
        ]
    }()
}
