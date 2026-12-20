import AppKit
import Carbon
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class CommandOutputBrowserTests: XCTestCase {
    private let example = """
    Building for debugging...
    [3/8] Compiling App Models.swift
    Sources/Models.swift:19:7: warning: immutable value was never used
    [4/8] Compiling App Editor.swift
    Sources/Editor.swift:42:11: error: cannot find 'document' in scope
      let title = document.title
                  ^
    Sources/Editor.swift:88:3: error: missing argument label
    Build failed
    """

    private func makeBrowser(remote: Bool = false, directory: String? = "/project",
                             output: String? = nil) -> CommandOutputBrowser {
        let snapshot = CommandOutputSnapshot(command: "swift build", directory: directory, isRemote: remote,
                                             exitCode: 1, duration: 2.73, text: output ?? example,
                                             truncated: false, isFallback: false)
        let browser = CommandOutputBrowser(snapshot: snapshot)
        browser.panel.contentView?.layoutSubtreeIfNeeded()
        return browser
    }

    private func key(_ text: String, code: Int, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                      timestamp: 0, windowNumber: 0, context: nil,
                                      characters: text, charactersIgnoringModifiers: text,
                                      isARepeat: false, keyCode: UInt16(code)))
    }

    func testFilteredRowsSelectionAndAgentPreviewAreDistinct() throws {
        let browser = makeBrowser()
        let panel = browser.panel
        var copies = [String]()
        browser.copy = { copies.append($0) }
        XCTAssertEqual(browser.outputText, example)
        panel.scope.selectedSegment = 1
        browser.applyFilter()
        XCTAssertEqual(browser.rows, [4, 7])
        panel.filter.stringValue = "DOCUMENT"
        browser.applyFilter()
        XCTAssertEqual(browser.rows, [4])
        browser.copyOutput()
        XCTAssertEqual(copies.count, 1)
        XCTAssertTrue(copies[0].contains("Editor.swift:42"))
        XCTAssertFalse(copies[0].contains("Editor.swift:88"))

        panel.filter.stringValue = ""
        browser.applyFilter()
        panel.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        browser.previewContext()
        XCTAssertEqual(copies.count, 1)
        XCTAssertFalse(panel.previewText.string.contains("swift build"))
        XCTAssertFalse(panel.previewText.string.contains("Editor.swift:42"))
        XCTAssertTrue(panel.previewText.string.contains("Editor.swift:88"))
        XCTAssertFalse(panel.previewText.string.contains("Build failed"))
        panel.nearby.state = .on
        browser.updatePreview()
        XCTAssertTrue(panel.previewText.string.contains("Build failed"))
        XCTAssertFalse(panel.previewText.string.contains("Editor.swift:42"))
        panel.nearby.state = .off
        panel.format.selectedSegment = 1
        panel.includeCommand.state = .on
        browser.updatePreview()
        let preview = panel.previewText.string
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(preview.utf8)) as? [String: Any])
        XCTAssertEqual(json["command"] as? String, "swift build")
        XCTAssertEqual(json["exitCode"] as? Int, 1)
        XCTAssertEqual(json["source"] as? String, "command")
        XCTAssertEqual(json["capturedLineCount"] as? Int, 9)
        XCTAssertEqual(json["truncated"] as? Bool, false)
        let rows = try XCTUnwrap(json["lines"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["number"] as? Int, 8)
        browser.copyContext()
        XCTAssertEqual(copies.last, preview)
        XCTAssertTrue(panel.preview.isHidden)
        XCTAssertEqual(panel.table.selectedRow, 1)
        browser.previewContext()
        XCTAssertFalse(panel.previewText.string.contains("swift build"))
        browser.cancel()
        XCTAssertEqual(copies.count, 2)
    }

    func testHintsRespectFilterAndNeverOpenRemotePaths() throws {
        for remote in [false, true] {
            let browser = makeBrowser(remote: remote)
            let panel = browser.panel
            var opened = [Int]()
            browser.openLocation = { location, directory in
                XCTAssertEqual(directory, "/project")
                opened.append(location.line)
                return true
            }
            panel.scope.selectedSegment = 1
            browser.applyFilter()
            XCTAssertTrue(browser.handleShortcut(try key("j", code: kVK_ANSI_J, flags: .command)))
            if remote {
                XCTAssertFalse(panel.pick.isEnabled)
                XCTAssertTrue(browser.hints.isEmpty)
            } else {
                XCTAssertEqual(browser.hints[0], "a")
                XCTAssertEqual(browser.hints[1], "s")
                XCTAssertTrue(browser.handleKey(try key("s", code: kVK_ANSI_S)))
                XCTAssertTrue(browser.hints.isEmpty)
                browser.toggleHints()
                XCTAssertTrue(browser.handleKey(try key("\u{1b}", code: kVK_Escape)))
                XCTAssertTrue(browser.hints.isEmpty)
            }
            XCTAssertEqual(opened, remote ? [] : [88])
        }
        let unknown = makeBrowser(directory: nil)
        XCTAssertFalse(unknown.panel.pick.isEnabled)
    }

    func testFastSearchKeepsOnlyMostRecentQueryAvailableForCopying() {
        let output = String(repeating: "Sources/Example.swift:10:9: warning: old value\n", count: 3000)
            + "Sources/Other.swift:100:17: error: unique"
        let browser = makeBrowser(output: output)
        let panel = browser.panel
        func waitForResults(_ count: Int) {
            let predicate = NSPredicate { _, _ in
                MainActor.assumeIsolated { browser.rows.count == count }
            }
            let ready = expectation(for: predicate, evaluatedWith: nil)
            wait(for: [ready], timeout: 10)
        }
        waitForResults(3001)
        panel.filter.stringValue = "old"
        browser.applyFilter()
        panel.filter.stringValue = "UNIQUE"
        browser.applyFilter()
        XCTAssertFalse(panel.copyLines.isEnabled)
        waitForResults(1)
        XCTAssertEqual(browser.outputText, "Sources/Other.swift:100:17: error: unique")
        XCTAssertTrue(panel.copyLines.isEnabled)
    }

    func testNoMatchClearsSelectionAndDisablesActions() {
        let browser = makeBrowser()
        let panel = browser.panel
        panel.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        panel.filter.stringValue = "no matching test text"
        browser.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.filter))
        XCTAssertEqual(panel.table.numberOfSelectedRows, 0)
        XCTAssertTrue(browser.outputText.isEmpty)
        XCTAssertFalse(panel.context.isEnabled)
        XCTAssertFalse(panel.pick.isEnabled)
        XCTAssertFalse(panel.save.isEnabled)
        XCTAssertFalse(panel.copyLines.isEnabled)
        XCTAssertFalse(panel.empty.isHidden)
    }

    func testLayoutAtMinimumAndWideSizes() {
        let browser = makeBrowser()
        let panel = browser.panel
        for size in [panel.contentMinSize, NSSize(width: 1040, height: 580)] {
            panel.setContentSize(size)
            panel.contentView?.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(panel.filter.frame.width, 150)
            XCTAssertLessThan(panel.filter.frame.maxX, panel.scope.frame.minX)
            XCTAssertGreaterThan(panel.scroll.frame.height, 120)
            XCTAssertLessThan(panel.scroll.frame.maxY, panel.summary.frame.minY)
            XCTAssertLessThan(panel.save.frame.maxX, panel.context.frame.minX)
            XCTAssertGreaterThan(panel.scroll.contentSize.width, 550)
        }
    }

    func testMenuActionPresentsOnlyOneSheetForTheCurrentSession() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let action = NSSelectorFromString("browseCommandOutput:")
        XCTAssertTrue(NSApp.sendAction(action, to: fixture.terminal, from: nil))
        let browser = try XCTUnwrap(session.swiftState.commandOutputBrowser)
        XCTAssertIdentical(fixture.window.attachedSheet, browser.panel)
        XCTAssertFalse(browser.panel.failure.isEnabled)
        session.showCommandOutputBrowser()
        XCTAssertIdentical(session.swiftState.commandOutputBrowser, browser)
        let closed = expectation(forNotification: NSWindow.didEndSheetNotification, object: fixture.window)
        browser.dismiss()
        await fulfillment(of: [closed], timeout: 5)
        XCTAssertNil(session.swiftState.commandOutputBrowser)
        XCTAssertNil(fixture.window.attachedSheet)
        XCTAssertIdentical(fixture.terminal.currentSession(), session)
    }

    func testLastFailureResetsFiltersAndSupportsNavigationBackToLatest() throws {
        let harness = TerminalTestHarness(width: 60, height: 12)
        for (command, text, code) in [("build", "error: missing file", 1), ("pwd", "/project", 0)] {
            harness.sendPromptStart()
            harness.appendText("$ ")
            harness.sendCommandStart()
            harness.appendText(command)
            harness.newline()
            harness.sendCommandEnd()
            harness.appendText(text)
            harness.newline()
            harness.sendReturnCode(Int32(code))
        }
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let browser = CommandOutputBrowser(snapshot: try XCTUnwrap(history.latest()), history: history)
        let panel = browser.panel
        XCTAssertEqual(browser.outputText, "/project")
        XCTAssertTrue(panel.failure.isEnabled)
        panel.filter.stringValue = "project"
        panel.scope.selectedSegment = 2
        browser.applyFilter()
        XCTAssertTrue(browser.rows.isEmpty)
        browser.lastFailure()
        XCTAssertEqual(panel.heading.stringValue, "build")
        XCTAssertEqual(browser.outputText, "error: missing file")
        XCTAssertTrue(browser.handleShortcut(try key("]", code: kVK_ANSI_RightBracket, flags: .command)))
        XCTAssertEqual(browser.outputText, "/project")
        XCTAssertTrue(browser.handleShortcut(try key("[", code: kVK_ANSI_LeftBracket, flags: .command)))
        XCTAssertEqual(browser.outputText, "error: missing file")
    }

    func testLiveSheetKeyboardNavigationAndEscape() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.center()
        parent.makeKeyAndOrderFront(nil)
        defer { parent.close() }
        let closed = expectation(description: "Returned to terminal")
        let browser = makeBrowser()
        let panel = browser.panel
        browser.present(in: parent) { closed.fulfill() }
        XCTAssertIdentical(parent.attachedSheet, panel)
        panel.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.table.numberOfRows, 9)
        XCTAssertTrue(panel.performKeyEquivalent(with: try key("j", code: kVK_ANSI_J, flags: .command)))
        XCTAssertFalse(browser.hints.isEmpty)
        let escape = try key("\u{1b}", code: kVK_Escape)
        panel.sendEvent(escape)
        XCTAssertTrue(browser.hints.isEmpty)
        XCTAssertIdentical(parent.attachedSheet, panel)
        browser.previewContext()
        panel.sendEvent(escape)
        XCTAssertTrue(panel.preview.isHidden)
        panel.sendEvent(escape)
        wait(for: [closed], timeout: 5)
        XCTAssertNil(parent.attachedSheet)
    }
}
