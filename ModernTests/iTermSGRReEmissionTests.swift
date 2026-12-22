//
//  iTermSGRReEmissionTests.swift
//  ModernTests
//
//  Tests for +[VT100Terminal sgrCodesForCharacter:externalAttributes:],
//  specifically dual-mode underline color re-emission (SGR 58:12 / 58:13).
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSGRReEmissionTests: XCTestCase {


    private func render(_ input: String) -> (VT100GraphicRendition, screen_char_t, iTermExternalAttribute?) {
        let terminal = TerminalTestHarness(width: 12, height: 2)
        terminal.feedEscapeSequence(Array((input + "x").utf8))
        var result = (VT100GraphicRendition(), screen_char_t(), nil as iTermExternalAttribute?)
        terminal.screen.performBlock(joinedThreads: { terminal, state, _ in
            guard let terminal, let line = state.currentGrid.screenChars(atLineNumber: 0) else {
                XCTFail("Missing terminal grid")
                return
            }
            let info = state.currentGrid.lineInfo(atLineNumber: 0)
            let attrs = info?.externalAttributesCreatingIfNeeded(false)
            result = (terminal.graphicRendition, line[0], attrs?.attribute(at: 0))
        })
        return result
    }

    func testInverseColorReportAndCellCopyUseTheSameLogicalColors() throws {
        let (state, cell, attr) = render("\u{1b}[31;44;1;7m")
        let report = TerminalRendition.report(for: state)
        XCTAssertEqual(report, "0;31;44;1;7")
        XCTAssertEqual(cell.foregroundColor, 4)
        XCTAssertEqual(cell.backgroundColor, 1)
        let copy = try XCTUnwrap(VT100Terminal.sgrCodes(forCharacter: cell, externalAttributes: attr))
        XCTAssertEqual(copy.array as? [String], report.components(separatedBy: ";"))
    }

    func testCompleteDualColorReportSurvivesARealParserRoundTrip() throws {
        let input = "\u{1b}[38:12:1:2:3:4:5:6;48:12:7:8:9:10:11:12m" +
                    "\u{1b}[1;2;3;4:3;5;7;8;9;58:12:13:14:15:16:17:18m"
        let (state, cell, attr) = render(input)
        let report = TerminalRendition.report(for: state)
        XCTAssertEqual(report, "0;38:2:1:1:2:3;38:12:1:2:3:4:5:6;48:2:1:7:8:9;48:12:7:8:9:10:11:12;" +
                       "1;2;3;4:3;5;8;7;9;58:2:13:14:15;58:12:13:14:15:16:17:18")
        let copy = try XCTUnwrap(VT100Terminal.sgrCodes(forCharacter: cell, externalAttributes: attr))
        XCTAssertEqual(copy.array as? [String], report.components(separatedBy: ";"))
        let (restored, second, metadata) = render("\u{1b}[\(report)m")
        XCTAssertEqual(restored.foreground, state.foreground)
        XCTAssertEqual(restored.background, state.background)
        XCTAssertEqual(restored.underlineColor, state.underlineColor)
        XCTAssertEqual(second, cell)
        XCTAssertEqual(metadata, attr)
        XCTAssertEqual(metadata?.dualModeForeground.dark.blue, 12)
        XCTAssertEqual(metadata?.dualModeBackground.dark.blue, 6)
        XCTAssertEqual(metadata?.underlineColor.blueDark, 18)
    }

    func testSimplePaletteColorReplacesOnlyTheSelectedDualColor() throws {
        let setup = "\u{1b}[38:13:19:203;48:13:20:204m"
        let (state, cell, original) = render(setup + "\u{1b}[31m")
        let attr = try XCTUnwrap(original)
        XCTAssertFalse(state.hasDualModeFg.boolValue)
        XCTAssertFalse(attr.dualModeForeground.valid.boolValue)
        XCTAssertEqual(attr.dualModeBackground.dark.red, 204)
        XCTAssertEqual(cell.foregroundColorMode, ColorModeNormal.rawValue)
        XCTAssertEqual(cell.foregroundColor, 1)
        let (updated, second, cleared) = render(setup + "\u{1b}[31;104m")
        XCTAssertFalse(updated.hasDualModeBg.boolValue)
        XCTAssertNil(cleared)
        XCTAssertEqual(second.backgroundColorMode, ColorModeNormal.rawValue)
        XCTAssertEqual(second.backgroundColor, 12)
    }

    private func emptyChar() -> screen_char_t {
        return screen_char_t()
    }

    private func makeUnderlineEA(_ uc: VT100TerminalColorValue) -> iTermExternalAttribute {
        return iTermExternalAttribute(havingUnderlineColor: true,
                                      underlineColor: uc,
                                      url: nil,
                                      blockIDList: nil,
                                      controlCode: nil,
                                      dualModeForeground: iTermDualModeColor(),
                                      dualModeBackground: iTermDualModeColor())!
    }

    // The class method is declared without nonnull annotations in Obj-C, so
    // Swift bridges the return as Optional. Unwrap it for the assertion site.
    private func codes(for ea: iTermExternalAttribute) -> NSOrderedSet {
        guard let result = VT100Terminal.sgrCodes(forCharacter: emptyChar(),
                                                  externalAttributes: ea) else {
            XCTFail("expected non-nil SGR code set"); return NSOrderedSet()
        }
        return result
    }

    private func anyHasPrefix(_ codes: NSOrderedSet, _ prefix: String) -> Bool {
        for obj in codes {
            if let s = obj as? String, s.hasPrefix(prefix) { return true }
        }
        return false
    }

    // SGR 58 single-color path — the existing fallback emission must not regress.
    func testSGRSingleUnderlineRGBEmits58_2() {
        let uc = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        let result = codes(for: makeUnderlineEA(uc))
        XCTAssertTrue(result.contains("58:2:11:22:33"))
        XCTAssertFalse(anyHasPrefix(result, "58:12"))
    }

    func testSGRSingleUnderlineIndexedEmits58_5() {
        let uc = VT100TerminalColorValue(red: 208, green: 0, blue: 0, mode: ColorModeNormal,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        let result = codes(for: makeUnderlineEA(uc))
        XCTAssertTrue(result.contains("58:5:208"))
        XCTAssertFalse(anyHasPrefix(result, "58:13"))
    }

    // Dual-mode RGB underline must emit BOTH the universal-fallback 58:2 and a
    // chained 58:12. Order matters: fallback first so non-supporting parsers
    // land on a usable color, then dual-mode-aware parsers pick up the override.
    func testSGRDualUnderlineRGBEmitsFallbackAndChained() {
        let uc = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                         hasDarkVariant: true, redDark: 44, greenDark: 55, blueDark: 66)
        let result = codes(for: makeUnderlineEA(uc))
        XCTAssertTrue(result.contains("58:2:11:22:33"))
        XCTAssertTrue(result.contains("58:12:11:22:33:44:55:66"))
    }

    func testSGRDualUnderlineIndexedEmitsFallbackAndChained() {
        let uc = VT100TerminalColorValue(red: 208, green: 0, blue: 0, mode: ColorModeNormal,
                                         hasDarkVariant: true, redDark: 120, greenDark: 0, blueDark: 0)
        let result = codes(for: makeUnderlineEA(uc))
        XCTAssertTrue(result.contains("58:5:208"))
        XCTAssertTrue(result.contains("58:13:208:120"))
    }
}
