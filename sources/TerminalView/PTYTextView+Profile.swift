import AppKit

extension PTYTextView {
    @objc(applyCursorProfile:type:)
    func applyCursorProfile(_ profile: [AnyHashable: Any], type: ITermCursorType) {
        func flag(_ key: String) -> Bool { iTermProfilePreferences.bool(forKey: key, inProfile: profile) }
        func number(_ key: String) -> Double { iTermProfilePreferences.float(forKey: key, inProfile: profile) }

        blinkAllowed = flag(KEY_BLINK_ALLOWED)
        cursorShadow = flag(KEY_CURSOR_SHADOW)
        hideCursorWhenUnfocused = flag(KEY_CURSOR_HIDDEN_WITHOUT_FOCUS)
        animateMovement = flag(KEY_ANIMATE_MOVEMENT)
        animateMovementOnlyInInteractiveApps = flag(KEY_ANIMATE_MOVEMENT_ONLY_IN_INTERACTIVE_APPS)
        cursorSmoothSlide = flag(KEY_CURSOR_SMOOTH_SLIDE)
        cursorSmoothBlink = flag(KEY_CURSOR_SMOOTH_BLINK)
        cursorBlinkFadeInDuration = number(KEY_CURSOR_BLINK_FADE_IN_DURATION)
        cursorBlinkFadeOutDuration = number(KEY_CURSOR_BLINK_FADE_OUT_DURATION)
        cursorBlinkFadeInCurve = Int(iTermProfilePreferences.int(forKey: KEY_CURSOR_BLINK_FADE_IN_CURVE, inProfile: profile))
        cursorBlinkFadeOutCurve = Int(iTermProfilePreferences.int(forKey: KEY_CURSOR_BLINK_FADE_OUT_CURVE, inProfile: profile))
        cursorBlinkVisibleDwell = number(KEY_CURSOR_BLINK_VISIBLE_DWELL)
        cursorBlinkHiddenDwell = number(KEY_CURSOR_BLINK_HIDDEN_DWELL)
        blinkingCursor = flag(KEY_BLINKING_CURSOR)
        setCursorType(type)
    }

    @objc(applySelectionAndGlyphProfile:)
    func applySelectionAndGlyphProfile(_ profile: [AnyHashable: Any]) {
        func flag(_ key: String) -> Bool { iTermProfilePreferences.bool(forKey: key, inProfile: profile) }
        smartSelectionRules = profile[KEY_SMART_SELECTION_RULES] as? [[String: Any]]
        setSemanticHistoryPrefs(profile[KEY_SEMANTIC_HISTORY] as? [AnyHashable: Any])
        useNonAsciiFont = flag(KEY_USE_NONASCII_FONT)
        setAntiAlias(flag(KEY_ASCII_ANTI_ALIASED), nonAscii: flag(KEY_NONASCII_ANTI_ALIASED))
        useNativePowerlineGlyphs = flag(KEY_POWERLINE)
    }
}
