import Foundation

extension VT100TerminalColorValue {
    static var defaultColor: Self {
        Self(red: ALTSEM_DEFAULT, green: 0, blue: 0, mode: ColorModeAlternate,
             hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
    }

    static func indexed(_ index: Int32) -> Self {
        Self(red: index, green: 0, blue: 0, mode: ColorModeNormal,
             hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
    }

    fileprivate init(red: UInt32, green: UInt32, blue: UInt32, mode: UInt32,
                     reversed: Bool, dual: iTermDualModeColor?) {
        let colorMode = ColorMode(rawValue: mode)
        if colorMode == ColorModeExternal, let dual, dual.valid.boolValue {
            self = dual.light
            hasDarkVariant = true
            redDark = dual.dark.red
            greenDark = dual.dark.green
            blueDark = dual.dark.blue
        } else if reversed && colorMode == ColorModeAlternate && red == ALTSEM_REVERSED_DEFAULT {
            self = .defaultColor
        } else {
            self.init(red: Int32(red), green: Int32(green), blue: Int32(blue), mode: colorMode,
                      hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        }
    }
}

extension VT100GraphicRendition {
    /// The rendition always holds logical colors. A screen cell already has
    /// inverse video applied, including the positions of its external colors.
    init(cell: screen_char_t, attributes: iTermExternalAttribute?) {
        self.init()
        bold = ObjCBool(cell.bold != 0)
        blink = ObjCBool(cell.blink != 0)
        invisible = ObjCBool(cell.invisible != 0)
        underline = ObjCBool(cell.underline != 0)
        underlineStyle = cell.underlineStyle
        strikethrough = ObjCBool(cell.strikethrough != 0)
        reversed = ObjCBool(cell.inverse != 0)
        faint = ObjCBool(cell.faint != 0)
        italic = ObjCBool(cell.italic != 0)
        if let color = attributes?.value.underline {
            hasUnderlineColor = true
            underlineColor = color
        }
        let fg = VT100TerminalColorValue(red: cell.foregroundColor, green: cell.fgGreen,
                                         blue: cell.fgBlue, mode: cell.foregroundColorMode,
                                         reversed: reversed.boolValue, dual: attributes?.value.foreground)
        let bg = VT100TerminalColorValue(red: cell.backgroundColor, green: cell.bgGreen,
                                         blue: cell.bgBlue, mode: cell.backgroundColorMode,
                                         reversed: reversed.boolValue, dual: attributes?.value.background)
        foreground = reversed.boolValue ? bg : fg
        background = reversed.boolValue ? fg : bg
    }

    var foreground: VT100TerminalColorValue {
        get {
            VT100TerminalColorValue(red: fgColorCode, green: fgGreen, blue: fgBlue, mode: fgColorMode,
                                    hasDarkVariant: hasDualModeFg, redDark: fgDarkColorCode,
                                    greenDark: fgDarkGreen, blueDark: fgDarkBlue)
        }
        set {
            fgColorCode = newValue.red
            fgGreen = newValue.green
            fgBlue = newValue.blue
            fgColorMode = newValue.mode
            hasDualModeFg = newValue.hasDarkVariant
            fgDarkColorCode = newValue.redDark
            fgDarkGreen = newValue.greenDark
            fgDarkBlue = newValue.blueDark
            fgDarkColorMode = newValue.mode
        }
    }

    var background: VT100TerminalColorValue {
        get {
            VT100TerminalColorValue(red: bgColorCode, green: bgGreen, blue: bgBlue, mode: bgColorMode,
                                    hasDarkVariant: hasDualModeBg, redDark: bgDarkColorCode,
                                    greenDark: bgDarkGreen, blueDark: bgDarkBlue)
        }
        set {
            bgColorCode = newValue.red
            bgGreen = newValue.green
            bgBlue = newValue.blue
            bgColorMode = newValue.mode
            hasDualModeBg = newValue.hasDarkVariant
            bgDarkColorCode = newValue.redDark
            bgDarkGreen = newValue.greenDark
            bgDarkBlue = newValue.blueDark
            bgDarkColorMode = newValue.mode
        }
    }

    mutating func styling(_ original: iTermExternalAttribute?) -> iTermExternalAttribute? {
        var value = original?.value ?? TerminalAttributeValue()
        value.underline = hasUnderlineColor.boolValue ? underlineColor : nil
        value.foreground = VT100GraphicRenditionDualModeFg(&self)
        value.background = VT100GraphicRenditionDualModeBg(&self)
        if value.isEmpty { return nil }
        if value == original?.value { return original }
        return iTermExternalAttribute(value)
    }
}
