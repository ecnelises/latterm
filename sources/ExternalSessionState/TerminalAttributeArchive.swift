import Foundation

// Binary scrollback and instant replay records are append-only. Each older
// writer can end its record after its last field, including between versions.
extension TerminalAttributeValue {
    init?(data: Data) {
        self.init()
        let decoder = iTermTLVDecoder(data: data)
        guard let underlined = decoder.flag() else { return nil }
        if underlined {
            guard let color = decoder.color() else { return nil }
            underline = color
        }

        // V2 stored an integer in a shared URL table. V3 replaced it with
        // UINT_MAX and an optional inline URL after the block and control code.
        var code: UInt32 = 0
        if !decoder.finished && !decoder.decodeUnsignedInt(&code) { return nil }
        if !decoder.finished {
            guard let bytes = decoder.decodeData() else { return nil }
            if !bytes.isEmpty { blockIDList = String(data: bytes, encoding: .utf8) }
        }
        if !decoder.finished {
            guard let raw = decoder.integer() else { return nil }
            controlCode = Self.validControlCode(raw)
        }
        var link: Data?
        if !decoder.finished {
            guard let bytes = decoder.decodeData() else { return nil }
            link = bytes
        }
        if link?.isEmpty == false || (code != 0 && code != .max) {
            url = iTermURL(data: link, code: Int32(bitPattern: code))
        }

        guard !decoder.finished else { return }
        guard let width = decoder.integer() else { return nil }
        lineAttribute = iTermLineAttribute(rawValue: width) ?? .singleWidth

        // V4 carries separate light and dark colors for foreground and
        // background. V5 adds just the dark channels of the underline.
        guard let fg = decoder.dualColor(), let bg = decoder.dualColor() else { return nil }
        foreground = fg
        background = bg
        if decoder.flag() == true {
            guard let r = decoder.integer(), let g = decoder.integer(), let b = decoder.integer() else {
                return nil
            }
            underline?.hasDarkVariant = true
            underline?.redDark = r
            underline?.greenDark = g
            underline?.blueDark = b
        }
    }

    func encoded() -> Data {
        let encoder = iTermTLVEncoder()
        encoder.encode(underline != nil)
        if let underline { encoder.color(underline) }
        encoder.encodeUnsignedInt(UInt32.max)
        encoder.encodeData(Data((blockIDList ?? "").utf8))
        encoder.encode(controlCode ?? -1)

        let darkUnderline = underline?.hasDarkVariant.boolValue == true
        let colors = foreground.valid.boolValue || background.valid.boolValue || darkUnderline
        let width = lineAttribute != .singleWidth || colors
        if url != nil || width { encoder.encodeData(url?.data ?? Data()) }
        if width { encoder.encode(lineAttribute.rawValue) }
        if colors {
            encoder.dualColor(foreground)
            encoder.dualColor(background)
        }
        if darkUnderline, let underline {
            encoder.encode(true)
            encoder.encode(underline.redDark)
            encoder.encode(underline.greenDark)
            encoder.encode(underline.blueDark)
        }
        return encoder.data
    }

    private static func validControlCode(_ code: Int32) -> Int32? {
        UInt8(exactly: code) == nil ? nil : code
    }
}

private extension iTermTLVDecoder {
    func integer() -> Int32? {
        var result: Int32 = 0
        return decodeInt(&result) ? result : nil
    }

    func flag() -> Bool? {
        var result = ObjCBool(false)
        return decodeBool(&result) ? result.boolValue : nil
    }

    func color() -> VT100TerminalColorValue? {
        guard let r = integer(), let g = integer(), let b = integer(), let mode = integer() else { return nil }
        return VT100TerminalColorValue(red: r, green: g, blue: b, mode: ColorMode(rawValue: UInt32(bitPattern: mode)),
                                       hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
    }

    func dualColor() -> iTermDualModeColor? {
        guard flag() == true else { return iTermDualModeColor() }
        guard let light = color(), let dark = color() else { return nil }
        return iTermDualModeColor(valid: true, light: light, dark: dark)
    }
}

private extension iTermTLVEncoder {
    func color(_ value: VT100TerminalColorValue) {
        encode(value.red)
        encode(value.green)
        encode(value.blue)
        encode(Int32(bitPattern: value.mode.rawValue))
    }

    func dualColor(_ value: iTermDualModeColor) {
        encode(value.valid.boolValue)
        if value.valid.boolValue {
            color(value.light)
            color(value.dark)
        }
    }
}

// Saved arrangements use mode-first color arrays, unlike binary records.
// Keep legacy four-channel arrays intact when a dark variant is absent.
extension TerminalAttributeValue {
    init?(dictionary: [AnyHashable: Any]) {
        self.init()
        blockIDList = dictionary["b"] as? String
        if let raw = dictionary["uc"], !(raw is NSNull) {
            guard let values = raw as? [NSNumber], values.count >= 4 else { return nil }
            var color = Self.color(values, at: 0)
            if values.count >= 7 {
                color.hasDarkVariant = true
                color.redDark = values[4].int32Value
                color.greenDark = values[5].int32Value
                color.blueDark = values[6].int32Value
            }
            underline = color
        }
        let code = (dictionary["url"] as? NSNumber)?.int32Value ?? 0
        let inline = dictionary["u"] as? Data
        url = iTermURL(data: code == 0 || code == -1 ? inline : nil, code: code)
        if let cc = dictionary["cc"] as? NSNumber { controlCode = Self.validControlCode(cc.int32Value) }
        if let width = dictionary["la"] as? NSNumber {
            lineAttribute = iTermLineAttribute(rawValue: width.int32Value) ?? .singleWidth
        }
        foreground = Self.dualColor(dictionary["dmf"])
        background = Self.dualColor(dictionary["dmb"])
    }

    private static func color(_ values: [NSNumber], at i: Int) -> VT100TerminalColorValue {
        VT100TerminalColorValue(red: values[i + 1].int32Value, green: values[i + 2].int32Value,
                                blue: values[i + 3].int32Value, mode: ColorMode(rawValue: values[i].uint32Value),
                                hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
    }

    private static func dualColor(_ raw: Any?) -> iTermDualModeColor {
        guard let values = raw as? [NSNumber], values.count >= 8 else { return iTermDualModeColor() }
        return iTermDualModeColor(valid: true, light: color(values, at: 0), dark: color(values, at: 4))
    }

    var dictionary: [AnyHashable: Any] {
        func color(_ value: VT100TerminalColorValue) -> [Int32] {
            [Int32(bitPattern: value.mode.rawValue), value.red, value.green, value.blue]
        }
        var result = [AnyHashable: Any]()
        if let url { result["u"] = url.data }
        if let blockIDList { result["b"] = blockIDList }
        if let controlCode { result["cc"] = controlCode }
        if lineAttribute != .singleWidth { result["la"] = lineAttribute.rawValue }
        if let underline {
            var array = color(underline)
            if underline.hasDarkVariant.boolValue {
                array.append(contentsOf: [underline.redDark, underline.greenDark, underline.blueDark])
            }
            result["uc"] = array
        }
        if foreground.valid.boolValue { result["dmf"] = color(foreground.light) + color(foreground.dark) }
        if background.valid.boolValue { result["dmb"] = color(background.light) + color(background.dark) }
        return result
    }
}
