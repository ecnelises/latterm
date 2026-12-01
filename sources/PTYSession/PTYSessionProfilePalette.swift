import AppKit

/// Resolves the color-map entries sent to the screen when a profile is applied.
@objc final class PTYSessionProfilePalette: NSObject {
    private static let ansiDefaults = [
        NSColor(srgbRed: 0.078431375, green: 0.098039217, blue: 0.117647059, alpha: 1), // Black
        NSColor(srgbRed: 0.707443237, green: 0.236600697, blue: 0.163000375, alpha: 1), // Red
        NSColor(srgbRed: 0.0, green: 0.760784328, blue: 0.0, alpha: 1), // Green
        NSColor(srgbRed: 0.780586481, green: 0.769594848, blue: 0.0, alpha: 1), // Yellow
        NSColor(srgbRed: 0.154043003, green: 0.264743567, blue: 0.782161772, alpha: 1), // Blue
        NSColor(srgbRed: 0.752197266, green: 0.249316841, blue: 0.744943619, alpha: 1), // Magenta
        NSColor(srgbRed: 0.0, green: 0.774259031, blue: 0.781662047, alpha: 1), // Cyan
        NSColor(srgbRed: 0.781039774, green: 0.781058252, blue: 0.781048298, alpha: 1), // White
        NSColor(srgbRed: 0.407817602, green: 0.407827884, blue: 0.407822371, alpha: 1), // Bright Black
        NSColor(srgbRed: 0.865951538, green: 0.475240767, blue: 0.458332241, alpha: 1), // Bright Red
        NSColor(srgbRed: 0.345007032, green: 0.904281616, blue: 0.565419376, alpha: 1), // Bright Green
        NSColor(srgbRed: 0.92590332, green: 0.883377552, blue: 0.0, alpha: 1), // Bright Yellow
        NSColor(srgbRed: 0.653490782, green: 0.670447171, blue: 0.948532105, alpha: 1), // Bright Blue
        NSColor(srgbRed: 0.882156372, green: 0.492726654, blue: 0.882156372, alpha: 1), // Bright Magenta
        NSColor(srgbRed: 0.375975311, green: 0.992632926, blue: 1.0, alpha: 1), // Bright Cyan
        NSColor(srgbRed: 0.999996006, green: 1.0, blue: 1.0, alpha: 1)  // Bright White
    ]

    private static let roles: [(Int32, String)] = [
        (kColorMapForeground, KEY_FOREGROUND_COLOR), (kColorMapBackground, KEY_BACKGROUND_COLOR),
        (kColorMapSelection, KEY_SELECTION_COLOR), (kColorMapSelectedText, KEY_SELECTED_TEXT_COLOR),
        (kColorMapBold, KEY_BOLD_COLOR), (kColorMapLink, KEY_LINK_COLOR), (kColorMapMatch, KEY_MATCH_COLOR),
        (kColorMapCursor, KEY_CURSOR_COLOR), (kColorMapCursorText, KEY_CURSOR_TEXT_COLOR), (kColorMapIMECursor, KEY_IME_CURSOR_COLOR)
    ]

    @objc(tableForProfile:dark:)
    static func table(profile: [AnyHashable: Any], dark: Bool) -> [NSNumber: Any] {
        var table = [NSNumber: Any]()
        func resolve(_ key: String) -> Any {
            let amended = iTermAmendedColorKey(key, profile, dark)
            return iTermProfilePreferences.color(forKey: amended, dark: dark, profile: profile) as Any? ?? NSNull()
        }
        for (role, key) in roles { table[NSNumber(value: role)] = resolve(key) }
        let underline = iTermAmendedColorKey(KEY_USE_UNDERLINE_COLOR, profile, dark)
        table[NSNumber(value: kColorMapUnderline)] = iTermProfilePreferences.bool(forKey: underline, inProfile: profile)
            ? resolve(KEY_UNDERLINE_COLOR) : NSNull()
        for (index, fallback) in ansiDefaults.enumerated() {
            let base = String(format: KEYTEMPLATE_ANSI_X_COLOR, index)
            let key = iTermAmendedColorKey(base, profile, dark)
            table[NSNumber(value: Int(kColorMap8bitBase) + index)] = ITAddressBookMgr.decodeColor(profile[key]) ?? fallback
        }
        return table
    }

    /// COLORFGBG uses the highest matching ANSI index when colors repeat.
    @objc(colorFgBgForProfile:keyProfile:dark:)
    static func colorFgBg(profile: [AnyHashable: Any], keyProfile: [AnyHashable: Any]?, dark: Bool) -> String? {
        func decoded(_ base: String) -> NSColor? {
            let key = iTermAmendedColorKey(base, keyProfile ?? [:], dark)
            return ITAddressBookMgr.decodeColor(profile[key])
        }
        let foreground = decoded(KEY_FOREGROUND_COLOR)
        let background = decoded(KEY_BACKGROUND_COLOR)
        var foregroundIndex: Int?
        var backgroundIndex: Int?
        for index in ansiDefaults.indices {
            let candidate = decoded(String(format: KEYTEMPLATE_ANSI_X_COLOR, index))
            if let foreground, foreground.isEqual(candidate) { foregroundIndex = index }
            if let background, background.isEqual(candidate) { backgroundIndex = index }
        }
        if let foregroundIndex, let backgroundIndex { return "\(foregroundIndex);\(backgroundIndex)" }
        guard iTermAdvancedSettingsModel.useColorfgbgFallback() else { return nil }
        return (foreground?.brightnessComponent ?? 0) > (background?.brightnessComponent ?? 0) ? "15;0" : "0;15"
    }
}
