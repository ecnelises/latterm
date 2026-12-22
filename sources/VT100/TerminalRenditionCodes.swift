import Foundation

extension TerminalRendition {
    @objc(codesForCharacter:attributes:)
    static func codes(for cell: screen_char_t, attributes: iTermExternalAttribute?) -> NSOrderedSet {
        let rendition = VT100GraphicRendition(cell: cell, attributes: attributes)
        return NSOrderedSet(array: rendition.sgrCodes)
    }

    @objc(reportForRendition:)
    static func report(for rendition: VT100GraphicRendition) -> String {
        rendition.sgrCodes.joined(separator: ";")
    }
}

extension VT100GraphicRendition {
    /// Color fallbacks must precede dual-mode overrides. The same order
    /// works for styled copies and for a status report replayed by a TUI.
    var sgrCodes: [String] {
        var result = ["0"]
        foreground.appendCodes(plane: .foreground, reversed: reversed.boolValue, to: &result)
        background.appendCodes(plane: .background, reversed: reversed.boolValue, to: &result)
        if bold.boolValue { result.append("1") }
        if faint.boolValue { result.append("2") }
        if italic.boolValue { result.append("3") }
        if underline.boolValue {
            switch underlineStyle {
            case .single: result.append("4")
            case .curly: result.append("4:3")
            case .double: result.append("21")
            case .dotted: result.append("4:4")
            case .dashed: result.append("4:5")
            @unknown default: break
            }
        }
        if blink.boolValue { result.append("5") }
        if invisible.boolValue { result.append("8") }
        if reversed.boolValue { result.append("7") }
        if strikethrough.boolValue { result.append("9") }
        if hasUnderlineColor.boolValue {
            underlineColor.appendCodes(plane: .underline, to: &result)
        }
        return result
    }
}

private extension VT100TerminalColorValue {
    enum Plane: Int {
        case foreground = 38
        case background = 48
        case underline = 58
    }

    func appendCodes(plane: Plane, reversed: Bool = false, to result: inout [String]) {
        let code = plane.rawValue
        switch mode {
        case ColorModeNormal:
            if plane != .underline && (0..<16).contains(red) {
                let base = code - 8 + (red < 8 ? 0 : 60)
                result.append(String(base + Int(red % 8)))
            } else {
                result.append("\(code):5:\(red)")
            }
            if hasDarkVariant.boolValue {
                result.append("\(code):13:\(red):\(redDark)")
            }
        case ColorMode24bit:
            let light = "\(red):\(green):\(blue)"
            let space = plane == .underline ? "" : "1:"
            result.append("\(code):2:\(space)\(light)")
            if hasDarkVariant.boolValue {
                result.append("\(code):12:\(light):\(redDark):\(greenDark):\(blueDark)")
            }
        case ColorModeAlternate where plane != .underline &&
            (red == ALTSEM_REVERSED_DEFAULT || (reversed && red == ALTSEM_DEFAULT)):
            result.append(String(code + 1))
        default: break
        }
    }
}
