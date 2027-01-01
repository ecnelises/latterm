import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SelectionURLInspectorTests: XCTestCase {
    func testOriginalEncodingAndIndependentDuplicateParameters() throws {
        let original = "HTTP://Example.org:8080/a%2fb?tag=a+b&tag=a%2Bb&empty=&flag&x=a=b%26c#one?two"
        let url = try XCTUnwrap(SelectionURL(" \n" + original + "\n"))
        XCTAssertEqual(url.base, "HTTP://Example.org:8080/a%2fb")
        XCTAssertEqual(url.parts.map(\.value), ["a+b", "a+b", "", nil, "a=b&c", "one?two"])
        XCTAssertEqual(url.keeping(IndexSet(integersIn: url.parts.indices)), original)
        XCTAssertEqual(url.keeping([1, 3, 4, 5]), url.base + "?tag=a%2Bb&flag&x=a=b%26c#one?two")
        XCTAssertEqual(url.keeping([5]), url.base + "#one?two")
        XCTAssertEqual(url.keeping([]), url.base)
        for string in ["https://example.org/?", "https://example.org/#", "https://example.org/?a&&b=&",
                       "https://example.org/?x=%FF#%2f", "https://[::1]/?a=b"] {
            let parsed = try XCTUnwrap(SelectionURL(string))
            XCTAssertEqual(parsed.keeping(IndexSet(integersIn: parsed.parts.indices)), string)
        }
    }

    func testLiteralUnicodeAndEncodedControlCharacters() throws {
        let original = "https://example.org/文档?语言=中文&note=first%0Asecond&%09key=%E7%BB%88%E7%AB%AF#目录"
        let url = try XCTUnwrap(SelectionURL(original))
        XCTAssertEqual(url.parts.map(\.name), ["语言", "note", "%09key", "#"])
        XCTAssertEqual(url.parts.map(\.value), ["中文", "first%0Asecond", "终端", "目录"])
        XCTAssertEqual(url.keeping([0, 1, 2, 3]), original)
        XCTAssertEqual(url.keeping([0, 3]), "https://example.org/文档?语言=中文#目录")
    }

    func testTrackingNamesAndRejectedInput() throws {
        let url = try XCTUnwrap(SelectionURL("https://example.org/?UTM_source=1&%67clid=2&utm_custom=3&q=fbclid#utm_source"))
        XCTAssertEqual(url.parts.map(\.isTracking), [true, true, false, false, false])
        for text in ["", "https://example.org", "file:///tmp/test?a=b", "mailto:test@example.org?a=b",
                     "http://?a=b", "https://user:pass@example.org?a=b", "https://example.org/?q=a b",
                     "https://example.org/?q=a\nb", "https://example.org/?bad=%2",
                     "https://example.org/?" + String(repeating: "a&", count: 129),
                     "https://example.org/?q=" + String(repeating: "x", count: 16384)] {
            XCTAssertNil(SelectionURL(text))
        }
    }

    func testWrappedLinkInTerminalAndCopyActions() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let link = "https://example.org/search?q=%E7%BB%88%E7%AB%AF%20Swift&tag=macOS&tag=AppKit&utm_source=newsletter&page=2#results"
        session.screen.performBlock(joinedThreads: { _, state, _ in state.terminalEnabled = true })
        TerminalTestHarness.feedEscapeSequence(Array(link.utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let width = try XCTUnwrap(view.dataSource).width()
        let length = Int32(link.utf8.count)
        XCTAssertGreaterThan(width, 0)
        let selection = try XCTUnwrap(view.selection)
        selection.begin(at: VT100GridAbsCoordMake(0, 0), mode: .kiTermSelectionModeCharacter, resume: false, append: false)
        selection.moveEndpoint(to: VT100GridAbsCoordMake(length % width, Int64(length / width)))
        selection.endLive()
        let point = NSPoint(x: CGFloat(iTermPreferences.sideMargins()) + 3 * view.charWidth,
                            y: view.visibleRect.minY + view.lineHeight / 2)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                                    modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        menu.update()
        let item = try XCTUnwrap(menu.items.first { $0.action == NSSelectorFromString("showDetail:") })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let popover = try XCTUnwrap(SelectionActions.terminal.popover)
        defer { popover.close() }
        let content = try XCTUnwrap(popover.contentViewController?.view as? SelectionURLView)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        content.pasteboard = board
        func click(_ button: NSButton) {
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
        }
        func button(_ row: Int, image: Bool) throws -> NSButton {
            let cell = try XCTUnwrap(content.table.view(atColumn: 0, row: row, makeIfNecessary: true))
            return try XCTUnwrap(cell.subviews.compactMap { $0 as? NSButton }.first {
                ($0.imagePosition == .imageOnly) == image
            })
        }
        XCTAssertEqual(content.output, link)
        XCTAssertEqual(content.table.numberOfRows, 6)
        click(try button(0, image: true))
        XCTAssertEqual(board.string(forType: .string), "终端 Swift")
        click(content.removeTracking)
        XCTAssertFalse(content.removeTracking.isEnabled)
        XCTAssertEqual(content.output, link.replacingOccurrences(of: "&utm_source=newsletter", with: ""))
        content.layoutSubtreeIfNeeded()
        content.window?.displayIfNeeded()
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: content.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = "URL inspector"
        attachment.lifetime = .keepAlways
        add(attachment)
        let toggle = try button(1, image: false)
        toggle.state = .off
        click(toggle)
        click(content.copyURL)
        XCTAssertEqual(board.string(forType: .string),
                       "https://example.org/search?q=%E7%BB%88%E7%AB%AF%20Swift&tag=AppKit&page=2#results")
        click(content.restore)
        XCTAssertEqual(content.output, link)
        XCTAssertFalse(content.restore.isEnabled)
    }
}
