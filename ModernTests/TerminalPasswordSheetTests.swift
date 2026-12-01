import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalPasswordSheetTests: XCTestCase {
    private final class Pane: PTYSession {
        var focusChanges = [Int]()
        var usernames = [String]()
        var receivedPassword = false
        override func incrementDisableFocusReporting(_ delta: Int) { focusChanges.append(delta) }
        override func enterUsername(_ username: String) { usernames.append(username) }
        override func enterPassword(_ password: String) { receivedPassword = true }
    }

    private final class Host: TerminalPasswordSheetHost {
        var window: NSWindow?
        var passwordEntrySession: PTYSession?
        var passwordBroadcastSessions = [PTYSession]()
    }

    func testSheetCloseBalancesFocusOnOriginalPanesAcrossNestedCallbacks() throws {
        let host = Host()
        let first = try XCTUnwrap(Pane(synthetic: true))
        let second = try XCTUnwrap(Pane(synthetic: true))
        let sheet = TerminalPasswordSheet(host: host)
        host.passwordEntrySession = first
        sheet.iTermPasswordManagerWillClose()
        host.passwordEntrySession = second
        sheet.iTermPasswordManagerWillClose()
        sheet.iTermPasswordManagerDidClose()
        sheet.iTermPasswordManagerDidClose()
        sheet.iTermPasswordManagerDidClose()
        XCTAssertEqual(first.focusChanges, [1, -1])
        XCTAssertEqual(second.focusChanges, [1, -1])
    }

    func testClosingAnAttachedSheetRestoresFocusReportingAfterEndSheet() throws {
        let host = Host()
        let pane = try XCTUnwrap(Pane(synthetic: true))
        host.passwordEntrySession = pane
        let frame = NSRect(x: 0, y: 0, width: 240, height: 120)
        let parent = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: false)
        host.window = parent
        let window = iTermPasswordManagerPanel(contentRect: frame, styleMask: .titled,
                                               backing: .buffered, defer: false)
        // Start with an empty panel so the test can close the real controller without fetching credentials.
        let controller = iTermPasswordManagerWindowController(window: window)
        window.delegate = controller as? NSWindowDelegate
        let sheet = TerminalPasswordSheet(host: host)
        sheet.present(controller, in: parent, selecting: nil)
        XCTAssertTrue(sheet.isOpen)
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("closeCurrentSession:"), to: controller, from: nil))
        XCTAssertFalse(sheet.isOpen)
        XCTAssertEqual(pane.focusChanges.first, 1)
        XCTAssertEqual(pane.focusChanges.last, -1)
        XCTAssertEqual(pane.focusChanges.reduce(0, +), 0)
    }

    func testEntryUsesCurrentPaneUnlessBroadcastIsSelected() throws {
        let host = Host()
        let first = try XCTUnwrap(Pane(synthetic: true))
        let second = try XCTUnwrap(Pane(synthetic: true))
        host.passwordEntrySession = second
        host.passwordBroadcastSessions = [first, second]
        let sheet = TerminalPasswordSheet(host: host)
        XCTAssertTrue(sheet.iTermPasswordManagerCanBroadcast())
        sheet.iTermPasswordManagerEnterUserName("selected", broadcast: false)
        sheet.iTermPasswordManagerEnterUserName("group", broadcast: true)
        XCTAssertEqual(first.usernames, ["group"])
        XCTAssertEqual(second.usernames, ["selected", "group"])
        sheet.iTermPasswordManagerEnterPassword("fixture", broadcast: false)
        XCTAssertFalse(first.receivedPassword)
        XCTAssertTrue(second.receivedPassword)
    }
}
