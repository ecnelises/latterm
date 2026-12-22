import Foundation

/// Shared by terminal state, the two saved cursors, and nested XTPUSHSGR
/// entries. Keep existing property-list keys readable in both directions.
extension TerminalRendition {
    @objc(archiveRendition:)
    static func archive(_ rendition: VT100GraphicRendition) -> [String: NSNumber] {
        rendition.savedAttributes
    }

    @objc(renditionFromArchive:)
    static func restore(_ archive: NSDictionary?) -> VT100GraphicRendition {
        guard let archive else { return VT100GraphicRendition() }
        return VT100GraphicRendition(savedAttributes: archive)
    }
}

extension VT100GraphicRendition {
    var savedAttributes: [String: NSNumber] {
        var values: [String: NSNumber] = [
            "Bold": NSNumber(value: bold.boolValue),
            "Blink": NSNumber(value: blink.boolValue),
            "Invisible": NSNumber(value: invisible.boolValue),
            "Underline": NSNumber(value: underline.boolValue),
            "Strikethrough": NSNumber(value: strikethrough.boolValue),
            "Underline Style": NSNumber(value: underlineStyle.rawValue),
            "Reversed": NSNumber(value: reversed.boolValue),
            "Faint": NSNumber(value: faint.boolValue),
            "Italic": NSNumber(value: italic.boolValue),
            "Has underline color": NSNumber(value: hasUnderlineColor.boolValue)
        ]
        func save(_ color: VT100TerminalColorValue, as name: String, darkMode: ColorMode? = nil) {
            values["\(name) Color/Red"] = NSNumber(value: color.red)
            values["\(name) Green"] = NSNumber(value: color.green)
            values["\(name) Blue"] = NSNumber(value: color.blue)
            values["\(name) Mode"] = NSNumber(value: color.mode.rawValue)
            guard color.hasDarkVariant.boolValue else { return }
            if let darkMode {
                values["Has Dual Mode \(name)"] = true
                values["\(name) Dark Mode"] = NSNumber(value: darkMode.rawValue)
            } else if hasUnderlineColor.boolValue {
                values["Has Dark Underline"] = true
            } else {
                return
            }
            values["\(name) Dark/Red"] = NSNumber(value: color.redDark)
            values["\(name) Dark Green"] = NSNumber(value: color.greenDark)
            values["\(name) Dark Blue"] = NSNumber(value: color.blueDark)
        }
        save(foreground, as: "FG", darkMode: fgDarkColorMode)
        save(background, as: "BG", darkMode: bgDarkColorMode)
        save(underlineColor, as: "Underline")
        return values
    }

    init(savedAttributes values: NSDictionary) {
        self.init()
        func flag(_ key: String) -> ObjCBool {
            ObjCBool((values[key] as? NSNumber)?.boolValue ?? false)
        }
        func integer(_ key: String) -> Int32 {
            (values[key] as? NSNumber)?.int32Value ?? 0
        }
        func mode(_ key: String) -> ColorMode {
            let value = ColorMode(rawValue: UInt32(bitPattern: integer(key)))
            switch value {
            case ColorModeAlternate, ColorModeNormal, ColorMode24bit, ColorModeExternal: return value
            default: return ColorModeAlternate
            }
        }
        func color(_ name: String, dark: Bool) -> VT100TerminalColorValue {
            VT100TerminalColorValue(red: integer("\(name) Color/Red"), green: integer("\(name) Green"),
                                    blue: integer("\(name) Blue"), mode: mode("\(name) Mode"),
                                    hasDarkVariant: ObjCBool(dark),
                                    redDark: dark ? integer("\(name) Dark/Red") : 0,
                                    greenDark: dark ? integer("\(name) Dark Green") : 0,
                                    blueDark: dark ? integer("\(name) Dark Blue") : 0)
        }
        bold = flag("Bold")
        blink = flag("Blink")
        invisible = flag("Invisible")
        underline = flag("Underline")
        strikethrough = flag("Strikethrough")
        let rawStyle = UInt32(bitPattern: integer("Underline Style"))
        underlineStyle = VT100UnderlineStyle(rawValue: rawStyle) ?? .single
        reversed = flag("Reversed")
        faint = flag("Faint")
        italic = flag("Italic")
        foreground = color("FG", dark: flag("Has Dual Mode FG").boolValue)
        background = color("BG", dark: flag("Has Dual Mode BG").boolValue)
        fgDarkColorMode = hasDualModeFg.boolValue ? mode("FG Dark Mode") : ColorModeAlternate
        bgDarkColorMode = hasDualModeBg.boolValue ? mode("BG Dark Mode") : ColorModeAlternate
        hasUnderlineColor = flag("Has underline color")
        underlineColor = color("Underline", dark: hasUnderlineColor.boolValue && flag("Has Dark Underline").boolValue)
    }
}
