//
//  iTermGraphicRenditionRoundTripTests.swift
//  ModernTests
//
//  Round-trip tests for VT100GraphicRendition through the dictionary form
//  used by DECSC/DECRC saved cursors and stateDictionary state restoration.
//
//  These pin that dual-mode foreground, background, and underline color all
//  survive save/restore — without these tests the dark variants are silently
//  dropped and a restored cursor decays to single-color SGR.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermGraphicRenditionRoundTripTests: XCTestCase {

    private func feed(_ input: String, to terminal: VT100Terminal) {
        let parser = terminal.parser!
        parser.encoding = String.Encoding.utf8.rawValue
        let bytes = Array(input.utf8)
        bytes.withUnsafeBufferPointer { parser.putStreamData($0.baseAddress, length: Int32($0.count)) }
        var tokens = CVector()
        CVectorCreate(&tokens, 16)
        defer {
            CVectorReleaseObjects(&tokens)
            CVectorDestroy(&tokens)
        }
        _ = parser.addParsedTokens(to: &tokens)
        for i in 0..<CVectorCount(&tokens) {
            let token = CVectorGetObject(&tokens, i) as! VT100Token
            terminal.execute(token)
        }
    }

    func testRestoreSingleFrameAndItsDualModeAttributes() throws {
        let terminal = VT100Terminal()
        feed("\u{1b}[1;38:13:11:100;48:13:12:101;7;4:3;58:13:2:91m", to: terminal)
        feed("\u{1b}[#{\u{1b}[0;32m", to: terminal)
        let snapshot = try XCTUnwrap(terminal.stateDictionary)
        let restored = VT100Terminal()
        restored.setStateFrom(snapshot)
        XCTAssertEqual((restored.stateDictionary?["SGR Stack"] as? [Any])?.count, 1)
        feed("\u{1b}[#}", to: restored)
        let r = restored.graphicRendition
        XCTAssertTrue(r.bold.boolValue)
        XCTAssertTrue(r.reversed.boolValue)
        XCTAssertTrue(r.underline.boolValue)
        XCTAssertEqual(r.underlineStyle, .curly)
        XCTAssertEqual(r.underlineColor.redDark, 91)
        XCTAssertEqual(r.foreground.redDark, 100)
        XCTAssertEqual(r.background.redDark, 101)
        let attrs = try XCTUnwrap(restored.externalAttributes)
        XCTAssertEqual(attrs.dualModeForeground.dark.red, 101)
        XCTAssertEqual(attrs.dualModeBackground.dark.red, 100)
        XCTAssertEqual(attrs.underlineColor.redDark, 91)
        XCTAssertEqual((restored.stateDictionary?["SGR Stack"] as? [Any])?.count, 0)
    }

    func testSelectivePopKeepsNewBackgroundAndRebuildsColorMetadata() throws {
        let terminal = VT100Terminal()
        feed("\u{1b}[1;38:13:11:100;44m\u{1b}[30#{\u{1b}[22;32;48:13:13:102;3m\u{1b}[#}", to: terminal)
        let r = terminal.graphicRendition
        XCTAssertFalse(r.bold.boolValue)
        XCTAssertTrue(r.italic.boolValue)
        XCTAssertEqual(r.foreground.red, 11)
        XCTAssertTrue(r.foreground.hasDarkVariant.boolValue)
        XCTAssertEqual(r.background.red, 13)
        let attrs = try XCTUnwrap(terminal.externalAttributes)
        XCTAssertEqual(attrs.dualModeForeground.dark.red, 100)
        XCTAssertEqual(attrs.dualModeBackground.dark.red, 102)
    }

    func testCursorAndTerminalRestoreRepublishExternalColors() throws {
        let terminal = VT100Terminal()
        feed("\u{1b}[38:13:12:91;58:13:8:99;4m\u{1b}7\u{1b}[0m\u{1b}8", to: terminal)
        XCTAssertEqual(terminal.graphicRendition.foreground.redDark, 91)
        XCTAssertEqual(terminal.externalAttributes?.dualModeForeground.dark.red, 91)
        XCTAssertEqual(terminal.externalAttributes?.underlineColor.redDark, 99)
        let second = VT100Terminal()
        second.setStateFrom(terminal.stateDictionary)
        XCTAssertEqual(second.externalAttributes?.dualModeForeground.dark.red, 91)
        XCTAssertEqual(second.externalAttributes?.underlineColor.redDark, 99)
    }

    func testMalformedStackKeepsTheValidPrefixAndNeverReusesOldFrames() throws {
        let terminal = VT100Terminal()
        feed("\u{1b}[32m\u{1b}[#{\u{1b}[31m\u{1b}[#{\u{1b}[0m", to: terminal)
        var state = try XCTUnwrap(terminal.stateDictionary)
        var frames = try XCTUnwrap(state["SGR Stack"] as? [[String: Any]])
        XCTAssertEqual(frames.count, 2)
        frames[1]["elements"] = Array(repeating: 30, count: Int(VT100CSIPARAM_MAX) + 1)
        state["SGR Stack"] = frames
        terminal.setStateFrom(state)
        XCTAssertEqual((terminal.stateDictionary?["SGR Stack"] as? [Any])?.count, 1)
        feed("\u{1b}[#}", to: terminal)
        XCTAssertEqual(terminal.graphicRendition.fgColorCode, 2)
        state["SGR Stack"] = Array(repeating: frames[0], count: 11)
        terminal.setStateFrom(state)
        XCTAssertEqual((terminal.stateDictionary?["SGR Stack"] as? [Any])?.count, 10)
        state["SGR Stack"] = []
        terminal.setStateFrom(state)
        XCTAssertEqual((terminal.stateDictionary?["SGR Stack"] as? [Any])?.count, 0)
        feed("\u{1b}[#}", to: terminal)
        XCTAssertEqual(terminal.graphicRendition.fgColorMode, ColorModeAlternate)
    }

    func testSoftResetClearsStaleDarkVariantsAndTheSavedStyleStack() throws {
        let terminal = VT100Terminal()
        feed("\u{1b}[2;3;38:13:2:145;48:13:7:123;58:13:5:66;4m\u{1b}[#{\u{1b}[!p\u{1b}[#}", to: terminal)
        XCTAssertEqual(terminal.graphicRendition.sgrCodes, ["0"])
        XCTAssertNil(terminal.externalAttributes)
    }

    func testSettingAndRestoringMessageColorsClearsOnlyActiveOverrides() throws {
        let terminal = VT100Terminal()
        feed("\u{1b}[38:13:2:145;48:13:7:123m", to: terminal)
        let saved = terminal.graphicRendition
        let original = try XCTUnwrap(terminal.externalAttributes)
        terminal.setForegroundColor(5, alternateSemantics: false)
        XCTAssertFalse(terminal.graphicRendition.hasDualModeFg.boolValue)
        XCTAssertEqual(terminal.externalAttributes?.dualModeBackground.dark.red, 123)
        terminal.setBackgroundColor(4, alternateSemantics: false)
        XCTAssertNil(terminal.externalAttributes)
        terminal.graphicRendition = saved
        XCTAssertEqual(terminal.externalAttributes, original)
    }

    private func roundTrip(_ rendition: VT100GraphicRendition) -> VT100GraphicRendition {
        guard let dict = VT100Terminal.dictionary(for: rendition) else {
            XCTFail("expected dict"); return VT100GraphicRendition()
        }
        return VT100Terminal.graphicRendition(from: dict)
    }

    func testDualModeFgRoundTrip() {
        var r = VT100GraphicRendition()
        r.fgColorCode = 11; r.fgGreen = 22; r.fgBlue = 33; r.fgColorMode = ColorMode24bit
        r.hasDualModeFg = true
        r.fgDarkColorCode = 44; r.fgDarkGreen = 55; r.fgDarkBlue = 66; r.fgDarkColorMode = ColorMode24bit

        let restored = roundTrip(r)
        XCTAssertTrue(restored.hasDualModeFg.boolValue)
        XCTAssertEqual(restored.fgDarkColorCode, 44)
        XCTAssertEqual(restored.fgDarkGreen, 55)
        XCTAssertEqual(restored.fgDarkBlue, 66)
        XCTAssertEqual(restored.fgDarkColorMode, ColorMode24bit)
    }

    func testDualModeBgRoundTrip() {
        var r = VT100GraphicRendition()
        r.bgColorCode = 200; r.bgGreen = 0; r.bgBlue = 0; r.bgColorMode = ColorModeNormal
        r.hasDualModeBg = true
        r.bgDarkColorCode = 16; r.bgDarkColorMode = ColorModeNormal

        let restored = roundTrip(r)
        XCTAssertTrue(restored.hasDualModeBg.boolValue)
        XCTAssertEqual(restored.bgDarkColorCode, 16)
        XCTAssertEqual(restored.bgDarkColorMode, ColorModeNormal)
    }

    func testDualModeUnderlineRoundTrip() {
        var r = VT100GraphicRendition()
        r.hasUnderlineColor = true
        r.underlineColor = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                                    hasDarkVariant: true, redDark: 44, greenDark: 55, blueDark: 66)

        let restored = roundTrip(r)
        XCTAssertTrue(restored.hasUnderlineColor.boolValue)
        XCTAssertTrue(restored.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(restored.underlineColor.redDark, 44)
        XCTAssertEqual(restored.underlineColor.greenDark, 55)
        XCTAssertEqual(restored.underlineColor.blueDark, 66)
    }

    // A pre-dual-mode dictionary (no dual-mode keys) must restore to a
    // single-color rendition without any phantom dark variants. Pins
    // backward compatibility for state files written by older iTerm2.
    func testPreDualModeDictRestoresAsSingleColor() {
        // Mirror a dict written by code that knew nothing about dual mode.
        let dict: [String: Any] = [
            "Bold": false, "Blink": false, "Invisible": false,
            "Underline": false, "Strikethrough": false, "Underline Style": 0,
            "Reversed": false, "Faint": false, "Italic": false,
            "FG Color/Red": 11, "FG Green": 22, "FG Blue": 33, "FG Mode": Int(ColorMode24bit.rawValue),
            "BG Color/Red": 0, "BG Green": 0, "BG Blue": 0, "BG Mode": Int(ColorModeAlternate.rawValue),
            "Has underline color": true,
            "Underline Color/Red": 99, "Underline Green": 0, "Underline Blue": 0,
            "Underline Mode": Int(ColorModeNormal.rawValue),
        ]
        let restored = VT100Terminal.graphicRendition(from: dict)
        XCTAssertFalse(restored.hasDualModeFg.boolValue)
        XCTAssertFalse(restored.hasDualModeBg.boolValue)
        XCTAssertTrue(restored.hasUnderlineColor.boolValue)
        XCTAssertFalse(restored.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(restored.underlineColor.redDark, 0)
        XCTAssertEqual(restored.underlineColor.greenDark, 0)
        XCTAssertEqual(restored.underlineColor.blueDark, 0)
    }

    // No dual-mode state should leak into the dict when the rendition has
    // none. Future readers must observe identical-shape output to what
    // pre-dual-mode iTerm2 wrote (modulo new keys having NSNull / absence).
    func testSingleColorRenditionEncodesWithoutDualKeys() {
        var r = VT100GraphicRendition()
        r.fgColorCode = 11; r.fgGreen = 22; r.fgBlue = 33; r.fgColorMode = ColorMode24bit
        r.bgColorMode = ColorModeAlternate

        guard let dict = VT100Terminal.dictionary(for: r) else { XCTFail(); return }
        // The "has dual" flags must not claim a dual-mode value — either
        // absent or false. This protects against future readers seeing
        // hasDualModeFg=YES with stale fgDark* fields.
        if let fg = dict["Has Dual Mode FG"] as? NSNumber {
            XCTAssertFalse(fg.boolValue)
        }
        if let bg = dict["Has Dual Mode BG"] as? NSNumber {
            XCTAssertFalse(bg.boolValue)
        }
        if let ul = dict["Has Dark Underline"] as? NSNumber {
            XCTAssertFalse(ul.boolValue)
        }
    }
}
