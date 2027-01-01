import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SelectionLogTimelineTests: XCTestCase {
    func testExactFractionsDatesAndOffsets() throws {
        let sample = try XCTUnwrap(SelectionLogTimeline("""
        2026-12-31T23:59:59.999999999Z pending
        2027-01-01T08:00:00+08:00 done
        2027-01-01T00:00:00.000001Z flushed
        """))
        XCTAssertEqual(sample.entries.map(\.gap), [0, 1, 1000])
        XCTAssertEqual(sample.longest, 2)
        XCTAssertEqual(sample.entries[0].time, "23:59:59.999999999")
        XCTAssertEqual(SelectionLogTimeline.duration(sample.elapsed), "1.001 µs")
        let clock = try XCTUnwrap(SelectionLogTimeline("[11:20:30,12] start\r\n[11:20:30.120] ready"))
        XCTAssertEqual(clock.elapsed, 0)
        XCTAssertEqual(clock.entries[0].time, "11:20:30,12")
        XCTAssertEqual(clock.longest, 1)
        let date = try XCTUnwrap(SelectionLogTimeline("2024-02-29 23:59:59.1 a\n2024-03-01 00:00:00 b"))
        XCTAssertEqual(SelectionLogTimeline.duration(date.elapsed), "900 ms")
    }

    func testRejectsAmbiguousAndIncompleteSelections() {
        for text in ["", "11:00:00 one", "23:59:59 a\n00:00:01 b", "12:00:01\n12:00:00",
                     "09:59:00\n10:00:00Z", "10:00:00\n2024-01-01 10:00:02",
                     "10:00:00\n10:00:60", "10:00:00\n10:99:00", "10:00:00\n24:00:00",
                     "2023-02-29 01:00:00 a\n2023-03-01 01:00:00 b", "01:00:00Z\n01:00:01+25:00",
                     "10:00:00\nerror without a timestamp\n10:00:02", "[10:00:00\n[10:00:01]",
                     "01:00:00\n01:00:01.1234567890", String(repeating: "01:00:00 x\n", count: 513)] {
            XCTAssertNil(SelectionLogTimeline(text))
        }
    }

    func testLongSelectionScrollsToFirstLongestGap() throws {
        let lines = (0...20).map { String(format: "09:00:%02d event", $0) } + ["09:00:30 next", "09:00:40 last"]
        let timeline = try XCTUnwrap(SelectionLogTimeline(lines.joined(separator: "\n")))
        let content = LogTimelineView(timeline)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(content.table.selectedRow, 21)
        XCTAssertTrue(content.table.visibleRect.intersects(content.table.rect(ofRow: 21)))
    }

    func testLogMenuFindsGapAndCopiesOriginalPair() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let lines = ["14:03:01.000  Starting build", "14:03:01.120  Loaded configuration",
                     "14:03:01.480  Resolved packages", "14:03:02.040  Compiled Models.swift",
                     "14:03:04.840  Compiled Editor.swift", "14:03:05.050  Linked app",
                     "14:03:05.110  Build complete"]
        session.screen.performBlock(joinedThreads: { _, state, _ in state.terminalEnabled = true })
        TerminalTestHarness.feedEscapeSequence(Array(lines.joined(separator: "\r\n").utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let selection = try XCTUnwrap(view.selection)
        selection.begin(at: VT100GridAbsCoordMake(0, 0), mode: .kiTermSelectionModeCharacter, resume: false, append: false)
        selection.moveEndpoint(to: VT100GridAbsCoordMake(Int32(try XCTUnwrap(lines.last).utf8.count), 6))
        selection.endLive()
        let point = NSPoint(x: CGFloat(iTermPreferences.sideMargins()) + 2 * view.charWidth,
                            y: view.visibleRect.minY + view.lineHeight / 2)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                                    modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        menu.update()
        let item = try XCTUnwrap(menu.items.first { $0.action == NSSelectorFromString("showDetail:") })
        XCTAssertTrue(item.subtitle?.contains("4.11 s") == true)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let popover = try XCTUnwrap(SelectionActions.terminal.popover)
        defer { popover.close() }
        let content = try XCTUnwrap(popover.contentViewController?.view as? LogTimelineView)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        content.pasteboard = board
        XCTAssertEqual(content.table.selectedRow, 4)
        content.layoutSubtreeIfNeeded()
        content.window?.displayIfNeeded()
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: content.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Log timeline"
        attachment.lifetime = .keepAlways
        add(attachment)
        func click(_ button: NSButton) {
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
        }
        click(content.copyGap)
        XCTAssertEqual(board.string(forType: .string), "2.8 s")
        click(content.copyPair)
        XCTAssertEqual(board.string(forType: .string), lines[3] + "\n" + lines[4])
        content.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertFalse(content.copyPair.isEnabled)
        XCTAssertFalse(content.copyGap.isEnabled)
        content.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        click(content.copyGap)
        XCTAssertEqual(board.string(forType: .string), "120 ms")
        click(content.peak)
        XCTAssertEqual(content.table.selectedRow, 4)
    }
}
