import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SelectionStatisticsTests: XCTestCase {
    func testDecimalStatisticsPreserveOrderAndUnits() throws {
        let stats = try XCTUnwrap(SelectionStatistics(" +0.2ms\t-.5ms\r\n0.1ms  1ms "))
        XCTAssertEqual(stats.samples.map(stats.formatted), ["0.2ms", "-0.5ms", "0.1ms", "1ms"])
        XCTAssertEqual(stats.formatted(stats.sum), "0.8ms")
        XCTAssertEqual(stats.formatted(stats.average), "0.2ms")
        XCTAssertEqual(stats.formatted(stats.median), "0.15ms")
        XCTAssertEqual(stats.formatted(stats.minimum), "-0.5ms")
        XCTAssertEqual(stats.formatted(stats.maximum), "1ms")
        XCTAssertEqual(SelectionStatistics("0.000000000001 0")?.average, Decimal(string: "0.0000000000005"))
        XCTAssertEqual(SelectionStatistics("3% 3% 3%")?.median, 3)
        XCTAssertEqual(SelectionStatistics("9007199254740993 -9007199254740992")?.sum, 1)
        XCTAssertEqual(SelectionStatistics("0.1 0.2")?.sum, Decimal(string: "0.3"))
    }

    func testRejectsAmbiguousOrOversizedSelections() {
        for text in ["", "1", "1e2 3", "1,234 5", "5ms 1s", "1 2ms", "3% 4", "1 2x 3",
                     "1.2.3 4", "NaN 2", "2 -", "2 0.0000000000001", "1 234567890123456789012",
                     String(repeating: "1 ", count: 2049), String(repeating: " ", count: 32768) + "1 2"] {
            XCTAssertNil(SelectionStatistics(text))
        }
        XCTAssertEqual(SelectionStatistics(String(repeating: "1 ", count: 2048))?.sum, 2048)
    }

    func testBoxSelectionMenuUsesOnlyTheTimingColumn() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let samples = [12, 17, 14, 19, 65, 18, 13, 24, 15]
        let output = samples.enumerated().map { "run\($0.offset)  \($0.element)ms  ok" }.joined(separator: "\r\n")
        session.screen.performBlock(joinedThreads: { _, state, _ in state.terminalEnabled = true })
        TerminalTestHarness.feedEscapeSequence(Array(output.utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let selection = try XCTUnwrap(view.selection)
        selection.begin(at: VT100GridAbsCoordMake(6, 0), mode: .kiTermSelectionModeBox, resume: false, append: false)
        selection.moveEndpoint(to: VT100GridAbsCoordMake(10, 8))
        selection.endLive()
        let point = NSPoint(x: CGFloat(iTermPreferences.sideMargins()) + 7.5 * view.charWidth,
                            y: view.visibleRect.minY + view.lineHeight / 2)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                                    modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        menu.update()
        let root = try XCTUnwrap(menu.items.first { $0.subtitle?.contains("197ms") == true },
                                 menu.items.map(\.title).joined(separator: ", "))
        let submenu = try XCTUnwrap(root.submenu)
        submenu.update()
        let items = submenu.items.filter { $0.representedObject is String }
        XCTAssertEqual(items.compactMap { $0.representedObject as? String },
                       ["197ms", "21.888889ms", "17ms", "12ms", "65ms", "9"])
        XCTAssertTrue(items.allSatisfy { $0.isEnabled && $0.action == NSSelectorFromString("copyString:") })
        let chart = try XCTUnwrap(submenu.items.first?.view)
        let caption = try XCTUnwrap(chart.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertTrue(caption.stringValue.contains("65ms"))
        XCTAssertTrue(caption.stringValue.hasSuffix("5") || caption.stringValue.hasSuffix("5 项"))
        XCTAssertTrue(items[1].title.contains("≈"))
        let bitmap = try XCTUnwrap(chart.bitmapImageRepForCachingDisplay(in: chart.bounds))
        chart.cacheDisplay(in: chart.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: chart.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Selection trend"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
