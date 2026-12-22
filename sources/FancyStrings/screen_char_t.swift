//  screen_char_t.swift
//  StyleMap
//
//  Created by George Nachman on 4/7/25.
//

import AppKit

extension VT100TerminalColorValue: Hashable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.red == rhs.red, lhs.green == rhs.green, lhs.blue == rhs.blue, lhs.mode == rhs.mode,
              lhs.hasDarkVariant.boolValue == rhs.hasDarkVariant.boolValue else { return false }
        return !lhs.hasDarkVariant.boolValue ||
            (lhs.redDark == rhs.redDark && lhs.greenDark == rhs.greenDark && lhs.blueDark == rhs.blueDark)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(mode.rawValue)
        hasher.combine(red)
        hasher.combine(green)
        hasher.combine(blue)
        hasher.combine(hasDarkVariant.boolValue)
        if hasDarkVariant.boolValue {
            hasher.combine(redDark)
            hasher.combine(greenDark)
            hasher.combine(blueDark)
        }
    }
}

extension iTermDualModeColor: Hashable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.valid.boolValue == rhs.valid.boolValue &&
            (!lhs.valid.boolValue || (lhs.light == rhs.light && lhs.dark == rhs.dark))
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(valid.boolValue)
        if valid.boolValue {
            hasher.combine(light)
            hasher.combine(dark)
        }
    }
}

extension screen_char_t: Equatable {
    public static func == (lhs: screen_char_t, rhs: screen_char_t) -> Bool {
        var ltemp = lhs
        var rtemp = rhs
        return memcmp(&ltemp, &rtemp, MemoryLayout<screen_char_t>.size) == 0
    }
}

extension screen_char_t {
    var underlineStyle: VT100UnderlineStyle {
        get {
            return VT100UnderlineStyle(rawValue: underlineStyle0 | (underlineStyle1 << 2)) ?? .single
        }
        set {
            underlineStyle0 = newValue.rawValue & 3
            underlineStyle1 = (newValue.rawValue >> 2) & 1
        }
    }
}

extension VT100UnderlineStyle {
    var part0: UInt32 {
        rawValue & 3
    }
    var part1: UInt32 {
        (rawValue >> 2) & 1
    }
}
