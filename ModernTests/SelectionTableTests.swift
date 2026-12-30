import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SelectionTableTests: XCTestCase {
    func testExplicitSeparatorsAndEscaping() throws {
        let table = try XCTUnwrap(SelectionTable("name\tnote\textra\r\n张三\ta,b\t\r\n\t\"A\"\tx|y\r\n"))
        XCTAssertEqual(table.tsv, "name\tnote\textra\n张三\ta,b\t\n\t\"A\"\tx|y")
        XCTAssertEqual(table.csv, "name,note,extra\r\n张三,\"a,b\",\r\n,\"\"\"A\"\"\",x|y")
        XCTAssertEqual(table.markdown, """
        | name | note | extra |
        | --- | --- | --- |
        | 张三 | a,b |  |
        |  | "A" | x\\|y |
        """)
        XCTAssertEqual(SelectionTable("| Name | Size |\n| :--- | ---: |\n| foo | |")?.tsv, "Name\tSize\nfoo\t")
        XCTAssertEqual(SelectionTable("+---+---+\n| a | b |\n+---+---+\n| 1 | 2 |\n+---+---+")?.csv, "a,b\r\n1,2")
    }

    func testRejectsRaggedOutputAndLargeSelections() {
        for text in ["", "a  b", "a b\nc d", "a  b\nc  d  e", "a  b\n\nc  d", "a\tb\n1  2",
                     "| a | b |\n| 1 | 2", "| a | b |\n| x\\|y | z |",
                     String(repeating: "a  b\n", count: 513), String(repeating: "a", count: 32768) + "  b\nc  d"] {
            XCTAssertNil(SelectionTable(text))
        }
    }

    func testMenuCapturesAlignedOutputAndColumnValues() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let text = """
        NAME     STATUS       PORT
        api      Up 2 hours   8080
        worker   Up 4 days    9000
        db       Up 5 days    5432
        """
        session.screen.performBlock(joinedThreads: { _, state, _ in state.terminalEnabled = true })
        TerminalTestHarness.feedEscapeSequence(Array(text.replacingOccurrences(of: "\n", with: "\r\n").utf8),
                                               into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let selection = try XCTUnwrap(view.selection)
        selection.begin(at: VT100GridAbsCoordMake(0, 0), mode: .kiTermSelectionModeCharacter, resume: false, append: false)
        selection.moveEndpoint(to: VT100GridAbsCoordMake(26, 3))
        selection.endLive()
        let point = NSPoint(x: CGFloat(iTermPreferences.sideMargins()) + 1.5 * view.charWidth,
                            y: view.visibleRect.minY + view.lineHeight / 2)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                                    modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        menu.update()
        let submenu = try XCTUnwrap(menu.items.first { $0.subtitle?.contains("×") == true }?.submenu,
                                    menu.items.map(\.title).joined(separator: ", "))
        submenu.update()
        let items = submenu.items.filter { $0.representedObject is String }
        XCTAssertTrue(items.allSatisfy { $0.isEnabled && $0.action == NSSelectorFromString("copyString:") })
        let table = try XCTUnwrap(SelectionTable(text))
        let alternates = items.filter(\.isAlternate)
        XCTAssertTrue(alternates.allSatisfy { $0.keyEquivalentModifierMask == .option })
        XCTAssertEqual(alternates.compactMap { $0.representedObject as? String },
                       ["NAME\napi\nworker\ndb", "STATUS\nUp 2 hours\nUp 4 days\nUp 5 days", "PORT\n8080\n9000\n5432"])
        XCTAssertEqual(items.filter { !$0.isAlternate }.compactMap { $0.representedObject as? String },
                       [table.tsv, table.csv, table.markdown, "api\nworker\ndb", "Up 2 hours\nUp 4 days\nUp 5 days", "8080\n9000\n5432"])
        let preview = try XCTUnwrap(submenu.items.first?.view)
        let bitmap = try XCTUnwrap(preview.bitmapImageRepForCachingDisplay(in: preview.bounds))
        preview.cacheDisplay(in: preview.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: preview.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Selection table"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
