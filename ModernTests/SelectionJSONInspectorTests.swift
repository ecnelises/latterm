import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SelectionJSONInspectorTests: XCTestCase {
    func testSourceSpansAndPointerTokens() throws {
        let text = #" { "a/b~c": [ 1.00e+2, {"": "a\u0020b"} ], "中文": true, "x": null, "k": {}} "#
        let fields = try XCTUnwrap(SelectionJSON(text)).fields
        XCTAssertEqual(fields.map(\.pointer), ["/a~1b~0c", "/a~1b~0c/0", "/a~1b~0c/1", "/a~1b~0c/1/", "/中文", "/x", "/k"])
        XCTAssertEqual(fields[0].json, #"[ 1.00e+2, {"": "a\u0020b"} ]"#)
        XCTAssertEqual(fields[1].value, "1.00e+2")
        XCTAssertEqual(fields[3].json, #""a\u0020b""#)
        XCTAssertEqual(fields[3].value, "a b")
        XCTAssertEqual(fields[3].summary, "“a b”")
        XCTAssertEqual(fields[4].value, "true")
        XCTAssertEqual(fields[5].value, "null")
        XCTAssertEqual(fields[6].childCount, 0)
        let array = try XCTUnwrap(SelectionJSON(#"[9007199254740993,"a\"b",[]]"#))
        XCTAssertEqual(array.fields.map(\.value), ["9007199254740993", "a\"b", "[]"])
    }

    func testRejectsIncompleteAmbiguousAndOversizedSelections() {
        for input in ["", "null", "[]", "{}", "[1,", "[1,]", "[1] more", #"{"x":1,"\u0078":2}"#,
                      String(repeating: "[", count: 34) + "1" + String(repeating: "]", count: 34),
                      "[" + String(repeating: "1,", count: 2048) + "2]",
                      "[\"" + String(repeating: "x", count: 32768) + "\"]"] {
            XCTAssertNil(SelectionJSON(input))
        }
    }

    func testSelectionPopoverFiltersAndCopiesSnapshot() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let text = #"{"items":[{"name":"red","ms":12},{"name":"sea\u0020blue","ms":45}],"ok":true}"#
        session.screen.performBlock(joinedThreads: { _, state, _ in state.terminalEnabled = true })
        TerminalTestHarness.feedEscapeSequence(Array(text.utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let selection = try XCTUnwrap(view.selection)
        selection.begin(at: VT100GridAbsCoordMake(0, 0), mode: .kiTermSelectionModeCharacter, resume: false, append: false)
        selection.moveEndpoint(to: VT100GridAbsCoordMake(Int32(text.utf8.count), 0))
        selection.endLive()
        let point = NSPoint(x: CGFloat(iTermPreferences.sideMargins()) + 2 * view.charWidth,
                            y: view.visibleRect.minY + view.lineHeight / 2)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                                    modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        menu.update()
        let item = try XCTUnwrap(menu.items.first { $0.action == NSSelectorFromString("inspectJSON:") })
        TerminalTestHarness.feedEscapeSequence(Array("\rchanged".utf8), into: session.screen)
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let popover = try XCTUnwrap(SelectionJSONInspector.shared.popover)
        defer { popover.close() }
        let content = try XCTUnwrap(popover.contentViewController?.view as? SelectionJSONView)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        content.pasteboard = board
        XCTAssertEqual(content.table.numberOfRows, 8)
        content.table.selectRowIndexes(IndexSet(integer: 5), byExtendingSelection: false)
        content.layoutSubtreeIfNeeded()
        content.window?.displayIfNeeded()
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: content.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = "JSON inspector"
        attachment.lifetime = .keepAlways
        add(attachment)
        func filter(_ query: String) {
            content.search.stringValue = query
            content.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: content.search))
        }
        filter("BLUE")
        XCTAssertEqual(content.table.numberOfRows, 1)
        for (button, value) in [(content.copyValue, "sea blue"), (content.copyJSON, #""sea\u0020blue""#),
                                (content.copyPointer, "/items/1/name")] {
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
            XCTAssertEqual(board.string(forType: .string), value)
        }
        filter("/items/0")
        XCTAssertEqual(content.table.numberOfRows, 3)
        let editor = NSTextView()
        XCTAssertTrue(content.control(content.search, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(content.table.selectedRow, 1)
        XCTAssertTrue(content.control(content.search, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(board.string(forType: .string), "red")
        XCTAssertTrue(content.control(content.search, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(content.table.selectedRow, 0)
        filter("no such field")
        XCTAssertFalse(content.copyJSON.isEnabled)
        XCTAssertFalse(content.copyPointer.isEnabled)
        XCTAssertFalse(content.copyValue.isEnabled)
    }
}
