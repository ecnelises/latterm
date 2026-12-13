import AppKit
import XCTest
@testable import iTerm2SharedARC

final class TerminalTabTitleTests: XCTestCase {
    private final class Fonts: NSObject, PSMPUAFontProvider {
        var requests: [UTF32Char] = []

        func font(forPUACodePoint codePoint: UTF32Char) -> NSFont? {
            requests.append(codePoint)
            return NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        }
    }

    private func inputs(_ title: String, vertical: Bool = false, markup: Bool = false,
                        provider: PSMPUAFontProvider? = nil) -> PSMCachedTitleInputs {
        PSMCachedTitleInputs(title: title, truncationStyle: .byTruncatingHead, color: .labelColor,
                             graphic: nil, orientation: vertical ? .verticalOrientation : .horizontalOrientation,
                             fontSize: 13, parseHTML: markup, puaFontProvider: provider)
    }

    func testLengthLimitKeepsWholeGraphemes() {
        let prefix = String(repeating: "a", count: 254)
        XCTAssertEqual(inputs(prefix + "中").title, prefix + "中")
        XCTAssertEqual(inputs(prefix + "中日").title, prefix + "中…")
        for cluster in ["😊", "e\u{301}", "👩🏽‍💻", "🇨🇦"] {
            XCTAssertEqual(inputs(prefix + cluster + "Z").title, prefix + "…")
        }
    }

    func testMarkupAndAlignmentKeepTheSameFontRuns() throws {
        let raw = "a<b>文<u>b</u></b>&lt;&amp;"
        let literal = PSMCachedTitle(inputs(raw))
        XCTAssertEqual(literal.attributedStringForcingLeftAlignment(false, truncatedForWidth: 1).string, raw)
        let title = PSMCachedTitle(inputs(raw, markup: true))
        let centered = title.attributedStringForcingLeftAlignment(false, truncatedForWidth: 200)
        let left = title.attributedStringForcingLeftAlignment(true, truncatedForWidth: 100)
        XCTAssertEqual(centered.string, "a文b<&")
        XCTAssertEqual(left.string, centered.string)
        for value in [centered, left] {
            let style = try XCTUnwrap(value.attribute(.paragraphStyle, at: 2, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(style.alignment, value === centered ? .center : .left)
            XCTAssertEqual(style.lineBreakMode, .byTruncatingHead)
            let font = try XCTUnwrap(value.attribute(.font, at: 1, effectiveRange: nil) as? NSFont)
            XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
            XCTAssertEqual(value.attribute(.underlineStyle, at: 2, effectiveRange: nil) as? Int, 1)
            XCTAssertNil(value.attribute(.underlineStyle, at: 3, effectiveRange: nil))
        }
        XCTAssertTrue(title.attributedStringForcingLeftAlignment(false, truncatedForWidth: 1) === centered)
        XCTAssertTrue(title.attributedStringForcingLeftAlignment(true, truncatedForWidth: 200) === left)
    }

    func testVerticalTitleAndEmptyTitle() throws {
        let title = PSMCachedTitle(inputs("shell", vertical: true))
        let value = title.attributedStringForcingLeftAlignment(false, truncatedForWidth: 10)
        let style = try XCTUnwrap(value.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.alignment, .left)
        XCTAssertTrue(value === title.attributedStringForcingLeftAlignment(true, truncatedForWidth: 20))
        let empty = PSMCachedTitle(inputs(""))
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(empty.attributedStringForcingLeftAlignment(true, truncatedForWidth: 0).length, 0)
    }

    func testPrivateUseFontsUseUTF16OffsetsAndRespectScanLimit() throws {
        let fonts = Fonts()
        let text = NSAttributedString(string: "🌿\u{e000}\u{f0000}\u{10fffd}x" + String(repeating: "a", count: 248) + "\u{e000}")
        let result = TerminalTitleFormatting.applyPUAFonts(text, provider: fonts, fontSize: 15)
        XCTAssertEqual(fonts.requests, [0xe000, 0xf0000, 0x10fffd])
        for i in 2...6 {
            let font = try XCTUnwrap(result.attribute(.font, at: i, effectiveRange: nil) as? NSFont)
            XCTAssertEqual(font.pointSize, 15)
        }
        for i in [0, 1, 7, 256] {
            XCTAssertNil(result.attribute(.font, at: i, effectiveRange: nil))
        }
        XCTAssertTrue(TerminalTitleFormatting.applyPUAFonts(text, provider: nil, fontSize: 15) === text)
        XCTAssertNil(text.attribute(.font, at: 2, effectiveRange: nil))
    }

    func testCacheInputsIncludeProviderIdentityWithoutRetainingIt() {
        var provider: Fonts? = Fonts()
        let first = inputs("name", provider: provider)
        XCTAssertEqual(first, inputs("name", provider: provider))
        XCTAssertNotEqual(first, inputs("name"))
        XCTAssertNotEqual(first, inputs("name", vertical: true, provider: provider))
        XCTAssertNotEqual(first, inputs("name", markup: true, provider: provider))
        provider = nil
        XCTAssertNil(first.puaFontProvider)
    }

    func testPinnedTitleUsesFirstRenderedGraphemeAndItsAttributes() {
        let title = PSMCachedTitle(inputs("<u>👩🏽‍💻</u> work", markup: true))
        let pinned = title.pinnedTitle
        XCTAssertEqual(pinned.string, "👩🏽‍💻")
        XCTAssertEqual(pinned.attribute(.underlineStyle, at: pinned.length - 1, effectiveRange: nil) as? Int, 1)
        XCTAssertTrue(pinned === title.pinnedTitle)
        XCTAssertEqual(PSMCachedTitle(inputs("")).pinnedTitle.length, 0)
    }

    func testCachePromotesPreviousRenderingAndEvictsLeastRecent() throws {
        let cache = TerminalTabTitleCache()
        let first = try XCTUnwrap(cache.title(for: inputs("A")))
        let second = try XCTUnwrap(cache.title(for: inputs("B")))
        XCTAssertTrue(first === cache.title(for: inputs("A")))
        XCTAssertNil(cache.title(for: nil))
        XCTAssertNotNil(cache.title(for: inputs("C")))
        XCTAssertTrue(first === cache.title(for: inputs("A")))
        XCTAssertFalse(second === cache.title(for: inputs("B")))
    }

    func testReleasedProviderDoesNotReuseStaleFontRuns() throws {
        let cache = TerminalTabTitleCache()
        var fonts: Fonts? = Fonts()
        let first = try XCTUnwrap(cache.title(for: inputs("\u{e000}", provider: fonts)))
        _ = first.size
        fonts = nil
        XCTAssertNil(first.inputs.puaFontProvider)
        XCTAssertFalse(first === cache.title(for: inputs("\u{e000}")))
    }

    func testSmartTruncationIgnoresChangingSpinnersAndUsesStableSuffixes() {
        for spinner in ["⠂", "⠐", "✳️", "👩🏽‍💻"] {
            let titles = ["⠂ project alpha", spinner + " project bravo", "hi"]
            XCTAssertEqual(TerminalTitleFormatting.truncation(forTitles: titles, ignoringTrailingParentheses: false),
                           .byTruncatingHead)
        }
        let titles = ["project alpha (shell)", "project bravo (shell)"]
        XCTAssertEqual(TerminalTitleFormatting.truncation(forTitles: titles, ignoringTrailingParentheses: false),
                       .byTruncatingTail)
        XCTAssertEqual(TerminalTitleFormatting.truncation(forTitles: titles, ignoringTrailingParentheses: true),
                       .byTruncatingHead)
    }

    func testTruncationComparesWholeCharactersAtTheSampleBoundary() {
        let titles = ["same😊 alpha", "same😇 bravo"]
        XCTAssertEqual(TerminalTitleFormatting.truncation(forTitles: titles, ignoringTrailingParentheses: true),
                       .byTruncatingTail)
        XCTAssertEqual(TerminalTitleFormatting.truncation(forTitles: ["*****", "....."], ignoringTrailingParentheses: true),
                       .byTruncatingTail)
    }
}
