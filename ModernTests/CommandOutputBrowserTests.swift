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

    func testPinnedOutputOutlivesTerminalWindow() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer {
            if fixture.window.isVisible { fixture.close() }
            OutputPin.current?.close()
        }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.appendString(atCursor: "Build complete in 2.73s")
        })
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        session.showCommandOutputBrowser()
        let browser = try XCTUnwrap(session.swiftState.commandOutputBrowser)
        let first = try XCTUnwrap(browser.outputText.components(separatedBy: "\n").firstIndex(of: "Build complete in 2.73s"))
        browser.panel.table.selectRowIndexes(IndexSet(integer: first), byExtendingSelection: false)
        browser.panel.pin.performClick(nil)
        let pin = try XCTUnwrap(OutputPin.current)
        XCTAssertEqual(pin.text, "Build complete in 2.73s")
        XCTAssertIdentical(fixture.window.attachedSheet, browser.panel)
        let closed = expectation(forNotification: NSWindow.didEndSheetNotification, object: fixture.window)
        browser.dismiss()
        await fulfillment(of: [closed], timeout: 5)
        let second = fixture.addTab()
        XCTAssertFalse(second === session)
        XCTAssertTrue(pin.isVisible)
        fixture.close()
        XCTAssertTrue(pin.isVisible)
        XCTAssertEqual(pin.text, "Build complete in 2.73s")
    }

    func testPinSurvivesBrowserAndComparesAnotherSelection() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        defer { OutputPin.current?.close() }
        let other = makeBrowser(output: "outside\nitem same\nitem new\noutside")
        XCTAssertFalse(other.panel.pin.isEnabled)
        weak var previous: CommandOutputBrowser?
        try autoreleasepool {
            let browser = makeBrowser(remote: true, output: "private\nitem same\n/path/a.swift:2: error: old\nprivate")
            previous = browser
            let table = browser.panel.table
            table.selectRowIndexes(IndexSet(1...2), byExtendingSelection: false)
            let menu = try XCTUnwrap(browser.selectionMenu(for: 1))
            let index = try XCTUnwrap(menu.items.firstIndex { $0.action == #selector(browser.pinSelection) })
            menu.performActionForItem(at: index)
        }
        XCTAssertNil(previous)
        let pin = try XCTUnwrap(OutputPin.current)
        XCTAssertTrue(pin.isVisible)
        XCTAssertEqual(pin.table.numberOfRows, 2)
        XCTAssertEqual(pin.lines.map(\.number), [2, 3])
        pin.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertEqual(pin.selectedText, "/path/a.swift:2: error: old")
        XCTAssertFalse(pin.isRestorable)
        XCTAssertEqual(pin.text, "item same\n/path/a.swift:2: error: old")
        XCTAssertTrue(pin.lines.allSatisfy { $0.location == nil })
        XCTAssertTrue(other.panel.pin.isEnabled)
        var copied = ""
        other.copy = { copied = $0 }
        let menu = other.pinMenu()
        let copyIndex = try XCTUnwrap(menu.items.firstIndex { $0.action == NSSelectorFromString("copyPin") })
        menu.performActionForItem(at: copyIndex)
        XCTAssertEqual(copied, pin.text)
        other.panel.filter.stringValue = "item"
        other.applyFilter()
        other.panel.table.selectAll(nil)
        let options = other.pinMenu()
        let compare = try XCTUnwrap(options.items.firstIndex { $0.action == #selector(other.comparePin) })
        options.performActionForItem(at: compare)
        XCTAssertTrue(other.panel.pin.isHidden)
        XCTAssertEqual(other.outputText, "- /path/a.swift:2: error: old\n+ item new")
        XCTAssertFalse(other.panel.pick.isEnabled)
        other.cancel()
        XCTAssertFalse(other.panel.pin.isHidden)
        XCTAssertEqual(other.panel.filter.stringValue, "item")
        XCTAssertEqual(other.panel.table.selectedRowIndexes, IndexSet(0...1))
        other.panel.table.deselectAll(nil)
        pin.performClose(nil)
        XCTAssertNil(OutputPin.current)
        XCTAssertEqual(pin.text, "")
        XCTAssertTrue(pin.lines.isEmpty)
        XCTAssertEqual(pin.table.numberOfRows, 0)
        XCTAssertFalse(other.panel.pin.isEnabled)
    }

    func testPinRejectsGapsAndOversizeWithoutReplacingCurrentSelection() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        defer { OutputPin.current?.close() }
        let browser = makeBrowser(output: "zero\n\nsecond\n" + String(repeating: "x\n", count: 514))
        let table = browser.panel.table
        table.selectRowIndexes(IndexSet(0...2), byExtendingSelection: false)
        browser.panel.pin.performClick(nil)
        let pin = try XCTUnwrap(OutputPin.current)
        XCTAssertEqual(pin.text, "zero\n\nsecond")
        table.selectAll(nil)
        browser.pinSelection()
        XCTAssertEqual(pin.text, "zero\n\nsecond")
        table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        browser.pinSelection()
        XCTAssertEqual(pin.text, "zero\n\nsecond")
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        browser.pinSelection()
        XCTAssertIdentical(OutputPin.current, pin)
        XCTAssertEqual(pin.text, "second")
        XCTAssertEqual(pin.table.numberOfSelectedRows, 0)
        let clear = browser.pinMenu()
        let clearIndex = try XCTUnwrap(clear.items.firstIndex { $0.action == NSSelectorFromString("clearPin") })
        clear.performActionForItem(at: clearIndex)
        XCTAssertNil(OutputPin.current)
    }

    func testInspectionRequiresContiguousSourceLines() {
        let browser = makeBrowser(output: "10:00:00 test\nother\n10:00:10 test")
        let table = browser.panel.table
        table.deselectAll(nil)
        XCTAssertNil(browser.inspectionText())
        table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        XCTAssertNil(browser.inspectionText())
        browser.panel.filter.stringValue = "test"
        browser.applyFilter()
        table.selectAll(nil)
        XCTAssertEqual(browser.rows, [0, 2])
        XCTAssertNil(browser.inspectionText())
        browser.inspectSelection()
        XCTAssertNil(browser.inspector)
        XCTAssertEqual(browser.outputText, "10:00:00 test\n10:00:10 test")
    }

    func testSelectionMenuDefersExportsAndPreservesCopyTargets() throws {
        let browser = makeBrowser(output: "service  time\napi      12ms\nworker   24ms")
        let table = browser.panel.table
        table.selectAll(nil)
        var copied = ""
        browser.copy = { copied = $0 }
        let menu = try XCTUnwrap(browser.selectionMenu(for: 1))
        let formats = try XCTUnwrap(menu.items.first?.submenu)
        menu.update()
        XCTAssertEqual(formats.numberOfItems, 0)
        formats.delegate?.menuNeedsUpdate?(formats)
        XCTAssertGreaterThan(formats.numberOfItems, 0)
        let count = formats.numberOfItems
        formats.update()
        XCTAssertEqual(formats.numberOfItems, count)
        let csv = try XCTUnwrap(formats.items.firstIndex { $0.title == "CSV" })
        formats.performActionForItem(at: csv)
        XCTAssertEqual(copied, try XCTUnwrap(SelectionTable(browser.outputText)).csv)
        XCTAssertEqual(table.numberOfSelectedRows, 3)
        let column = try XCTUnwrap(formats.items.compactMap(\.submenu).first)
        let sum = try XCTUnwrap(column.items.firstIndex { ($0.representedObject as? String) == "36ms" })
        column.performActionForItem(at: sum)
        XCTAssertEqual(copied, "36ms")
        XCTAssertNotNil(browser.selectionMenu(for: 0))
        XCTAssertNil(browser.selectionMenu(for: -1))
    }

    func testSelectionMenuRanksOverlappingFormats() throws {
        let browser = makeBrowser(output: "10:00:00  start\n10:00:08  end")
        browser.panel.table.selectAll(nil)
        let menu = try XCTUnwrap(browser.selectionMenu(for: 0))
        XCTAssertEqual(menu.items.first?.action, NSSelectorFromString("showDetail:"))
        let more = try XCTUnwrap(menu.items.dropFirst().first?.submenu)
        XCTAssertEqual(more.items.count, 1)
        XCTAssertTrue(more.items.first?.subtitle?.contains("×") == true)
        let numbers = makeBrowser(output: "1ms 2ms 3ms")
        let stats = try XCTUnwrap(numbers.selectionMenu(for: 0)?.items.first?.submenu)
        XCTAssertTrue(stats.items.contains { ($0.representedObject as? String) == "6ms" })
        XCTAssertEqual(numbers.panel.table.selectedRow, 0)
    }

    func testInspectionBoundsLargeOutputBeforeJoining() {
        let wide = String(repeating: "界", count: 10922)
        let browser = makeBrowser(output: wide + "\nx\ny" + String(repeating: "\nz", count: 9997))
        let ready = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { browser.rows.count == 10000 }
        }, evaluatedWith: nil)
        wait(for: [ready], timeout: 10)
        let table = browser.panel.table
        table.selectAll(nil)
        XCTAssertNil(browser.inspectionText())
        table.selectRowIndexes(IndexSet(0..<2), byExtendingSelection: false)
        XCTAssertEqual(browser.inspectionText()?.utf8.count, 32768)
        table.selectRowIndexes(IndexSet(0..<3), byExtendingSelection: false)
        XCTAssertNil(browser.inspectionText())
        table.selectRowIndexes(IndexSet(9487..<10000), byExtendingSelection: false)
        XCTAssertNil(browser.inspectionText())
        table.selectRowIndexes(IndexSet(9488..<10000), byExtendingSelection: false)
        XCTAssertEqual(browser.inspectionText()?.utf8.count, 1023)
    }

    func testInspectOutputFromSheet() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let browser = makeBrowser(output: "https://example.org/?q=reader\n[1,2]\n10:00:00 start\n10:00:08 done")
        let panel = browser.panel
        browser.present(in: fixture.window) {}
        defer { browser.dismiss() }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertTrue(panel.inspect.isEnabled)
        panel.inspect.performClick(nil)
        let url = try XCTUnwrap(browser.inspector)
        XCTAssertTrue(url.contentViewController?.view is SelectionURLView)
        url.close()
        panel.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        panel.makeFirstResponder(panel.table)
        XCTAssertTrue(panel.performKeyEquivalent(with: try key("i", code: kVK_ANSI_I, flags: .command)))
        let json = try XCTUnwrap(browser.inspector)
        XCTAssertTrue(json.contentViewController?.view is SelectionJSONView)
        json.close()
        XCTAssertEqual(panel.table.selectedRow, 1)
        panel.filter.stringValue = "10:00"
        browser.applyFilter()
        panel.table.selectAll(nil)
        let rect = panel.table.rect(ofRow: 1)
        let point = panel.table.convert(NSPoint(x: 10, y: rect.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point,
                                                    modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(panel.table.menu(for: event))
        menu.performActionForItem(at: 0)
        let logs = try XCTUnwrap(browser.inspector)
        XCTAssertTrue(logs.contentViewController?.view is LogTimelineView)
        logs.close()
        XCTAssertEqual(panel.filter.stringValue, "10:00")
        XCTAssertEqual(panel.table.selectedRowIndexes, IndexSet(0..<2))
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

    func testPNGPreviewCopiesOnlyReviewedRowsAndResetsCommand() throws {
        let browser = makeBrowser()
        let panel = browser.panel
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        browser.imagePasteboard = board
        browser.copy = { _ in XCTFail("Unexpected text copy") }
        panel.scope.selectedSegment = 1
        browser.applyFilter()
        panel.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        browser.previewContext()
        panel.format.selectedSegment = 2
        XCTAssertTrue(panel.format.sendAction(panel.format.action, to: panel.format.target))
        XCTAssertTrue(panel.preview.isHidden)
        XCTAssertTrue(panel.previewText.string.isEmpty)
        XCTAssertFalse(panel.imageScroll.isHidden)
        let model = CommandOutputModel(text: example)
        func expected(_ indices: [Int], command: String? = nil) throws -> CommandOutputImage {
            try XCTUnwrap(CommandOutputImage(model: model, indices: indices, command: command, exitCode: 1, truncated: false))
        }
        let single = try expected([4])
        XCTAssertEqual(panel.imagePreview.image?.tiffRepresentation, single.preview.tiffRepresentation)
        panel.nearby.state = .on
        panel.includeCommand.state = .on
        browser.updatePreview()
        let expanded = try expected(Array(2...6), command: "swift build")
        XCTAssertNotEqual(expanded.png, single.png)
        XCTAssertEqual(panel.imagePreview.image?.tiffRepresentation, expanded.preview.tiffRepresentation)
        XCTAssertTrue(browser.handleShortcut(try key("c", code: kVK_ANSI_C, flags: .command)))
        let data = try XCTUnwrap(board.data(forType: .png))
        XCTAssertEqual(data, expanded.png)
        XCTAssertNil(board.string(forType: .string))
        XCTAssertNil(panel.imagePreview.image)
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "Output PNG"
        attachment.lifetime = .keepAlways
        add(attachment)
        browser.previewContext()
        XCTAssertEqual(panel.imagePreview.image?.tiffRepresentation, single.preview.tiffRepresentation)
        browser.cancel()
        XCTAssertFalse(panel.isPreviewing)
        XCTAssertEqual(panel.table.selectedRow, 0)
    }

    func testPNGWrapsLongRowsAndScrollsTallPreviews() throws {
        let message = "warning: " + String(repeating: "资源文件未找到 ", count: 12) + "END"
        let model = CommandOutputModel(text: [message, "not included", "完成 📝"].joined(separator: "\n"))
        let wrapped = try XCTUnwrap(CommandOutputImage(model: model, indices: [0, 2], command: nil,
                                                      exitCode: 0, truncated: true))
        let attachment = XCTAttachment(data: wrapped.png, uniformTypeIdentifier: "public.png")
        attachment.name = "Wrapped PNG"
        attachment.lifetime = .keepAlways
        add(attachment)
        let browser = makeBrowser(output: Array(repeating: "data", count: 32).joined(separator: "\n"))
        let panel = browser.panel
        panel.setContentSize(panel.contentMinSize)
        panel.format.selectedSegment = 2
        browser.previewContext()
        let image = try XCTUnwrap(panel.imagePreview.image)
        XCTAssertGreaterThan(image.size.height, panel.imageScroll.contentSize.height)
        XCTAssertEqual(image.size.height, panel.imagePreview.frame.height)
        XCTAssertEqual(panel.imageScroll.documentVisibleRect.minY, 0)
        panel.imagePreview.scroll(NSPoint(x: 0, y: 100))
        XCTAssertGreaterThan(panel.imageScroll.documentVisibleRect.minY, 0)
        browser.updatePreview()
        XCTAssertEqual(panel.imageScroll.documentVisibleRect.minY, 0)
    }

    func testOversizedImageNeverCopiesStalePreview() throws {
        let browser = makeBrowser(output: Array(repeating: "test", count: 41).joined(separator: "\n"))
        let panel = browser.panel
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("unchanged", forType: .string)
        browser.imagePasteboard = board
        panel.table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        panel.format.selectedSegment = 2
        browser.previewContext()
        XCTAssertNotNil(panel.imagePreview.image)
        browser.cancel()
        panel.table.deselectAll(nil)
        browser.previewContext()
        XCTAssertFalse(panel.copyPreview.isEnabled)
        XCTAssertFalse(panel.empty.isHidden)
        XCTAssertNil(panel.imagePreview.image)
        browser.copyContext()
        XCTAssertEqual(board.string(forType: .string), "unchanged")
        panel.format.selectedSegment = 0
        browser.updatePreview()
        XCTAssertTrue(panel.copyPreview.isEnabled)
        XCTAssertFalse(panel.preview.isHidden)
        XCTAssertTrue(panel.empty.isHidden)
        XCTAssertTrue(panel.previewText.string.contains("41 | test"))
        let huge = CommandOutputModel(text: String(repeating: "字", count: 10000))
        XCTAssertNil(CommandOutputImage(model: huge, indices: [0], command: nil, exitCode: nil, truncated: false))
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

    func testRevealTracksDuplicateByIndexAndRestoresScrolledMatches() throws {
        let text = (0..<100).map { "step \($0)\nerror: duplicate" }.joined(separator: "\n")
        let browser = makeBrowser(output: text)
        let panel = browser.panel
        panel.scope.selectedSegment = 1
        panel.filter.stringValue = "duplicate"
        browser.applyFilter()
        XCTAssertEqual(browser.rows.count, 100)
        XCTAssertFalse(panel.reveal.isEnabled)
        panel.table.selectRowIndexes(IndexSet(integersIn: 64...65), byExtendingSelection: false)
        XCTAssertFalse(panel.reveal.isEnabled)
        panel.table.selectRowIndexes(IndexSet(integer: 65), byExtendingSelection: false)
        panel.table.scrollRowToVisible(65)
        let origin = panel.scroll.contentView.bounds.origin
        XCTAssertGreaterThan(origin.y, 0)
        XCTAssertTrue(panel.reveal.sendAction(panel.reveal.action, to: panel.reveal.target))
        XCTAssertEqual(panel.table.selectedRow, 131)
        XCTAssertTrue(panel.table.visibleRect.contains(panel.table.rect(ofRow: 131).origin))
        XCTAssertEqual(browser.outputText, "error: duplicate")
        panel.table.deselectAll(nil)
        XCTAssertTrue(panel.reveal.isEnabled)
        browser.cancel()
        XCTAssertEqual(panel.scope.selectedSegment, 1)
        XCTAssertEqual(panel.filter.stringValue, "duplicate")
        XCTAssertEqual(panel.table.selectedRow, 65)
        XCTAssertEqual(panel.scroll.contentView.bounds.origin, origin)
        browser.toggleReveal()
        panel.filter.stringValue = "step 99"
        browser.applyFilter()
        XCTAssertEqual(browser.rows, [198])
        XCTAssertFalse(panel.reveal.isEnabled)
    }

    func testDiagnosticOverviewTracksFilterClicksAndKeyboard() throws {
        var lines = (1...100).map { "[\($0)/100] Compiling App Module\($0).swift" }
        for i in [5, 6, 27, 48, 49, 70, 93] {
            lines[i] = "Sources/Model.swift:\(i + 1): warning: unused variable"
        }
        for i in [18, 50, 87] {
            lines[i] = "Sources/View.swift:\(i + 1): error: missing argument label"
        }
        let browser = makeBrowser(output: lines.joined(separator: "\n"))
        let panel = browser.panel
        let view = try XCTUnwrap(panel.contentView)
        let overview = panel.overview
        XCTAssertFalse(overview.isHidden)
        XCTAssertEqual(overview.diagnostics.count, 10)
        XCTAssertLessThan(panel.scroll.frame.maxX, overview.frame.minX)
        let next = try key("", code: kVK_DownArrow, flags: .option)
        let previous = try key("", code: kVK_UpArrow, flags: .option)
        panel.makeFirstResponder(panel.filter)
        XCTAssertFalse(browser.handleKey(next))
        func click(_ x: CGFloat, _ row: Int) throws {
            let point = NSPoint(x: x, y: (CGFloat(row) + 0.5) * overview.bounds.height / 100)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                                                        location: overview.convert(point, to: nil),
                                                        modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                                                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            overview.mouseDown(with: event)
        }
        try click(18, 50)
        XCTAssertEqual(panel.table.selectedRow, 49)
        try click(5, 50)
        XCTAssertEqual(panel.table.selectedRow, 50)
        XCTAssertTrue(panel.table.visibleRect.intersects(panel.table.rect(ofRow: 50)))
        XCTAssertEqual(browser.outputText, lines[50])
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: view.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Diagnostic overview"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(browser.handleKey(next))
        XCTAssertEqual(panel.table.selectedRow, 70)
        XCTAssertTrue(browser.handleKey(previous))
        XCTAssertEqual(panel.table.selectedRow, 50)
        panel.table.deselectAll(nil)
        XCTAssertTrue(browser.handleKey(next))
        XCTAssertEqual(panel.table.selectedRow, 48)
        panel.table.deselectAll(nil)
        XCTAssertTrue(browser.handleKey(previous))
        XCTAssertEqual(panel.table.selectedRow, 50)
        browser.previewContext()
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(overview.isHidden)
        browser.leavePreview()
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(overview.isHidden)
        panel.scope.selectedSegment = 1
        browser.applyFilter()
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(overview.isHidden)
        XCTAssertEqual(overview.diagnostics, IndexSet(integersIn: 0..<3))
        panel.makeFirstResponder(panel.table)
        XCTAssertTrue(browser.handleKey(previous))
        XCTAssertEqual(browser.outputText, lines[87])
        XCTAssertTrue(browser.handleKey(next))
        XCTAssertEqual(browser.outputText, lines[18])
        panel.scope.selectedSegment = 0
        panel.filter.stringValue = "Compiling"
        browser.applyFilter()
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(overview.isHidden)
        XCTAssertTrue(overview.diagnostics.isEmpty)
        XCTAssertFalse(browser.handleKey(next))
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
            XCTAssertGreaterThanOrEqual(panel.heading.frame.width, 72)
            XCTAssertLessThan(panel.result.frame.maxX, panel.pin.frame.minX)
            XCTAssertLessThan(panel.pin.frame.maxX, panel.compare.frame.minX)
            XCTAssertLessThan(panel.save.frame.maxX, panel.inspect.frame.minX)
            XCTAssertLessThan(panel.inspect.frame.maxX, panel.context.frame.minX)
            XCTAssertGreaterThan(panel.scroll.contentSize.width, 550)
            XCTAssertEqual(panel.inspect.imagePosition, size.width == panel.contentMinSize.width ? .imageOnly : .imageLeading)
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

    func testUnmarkedOutputComparesOnlySelectedRowsAndRestoresSelection() throws {
        let text = "private\nalpha\nbeta\nfirst\nhidden\nalpha\nbeta\nsecond\nprivate"
        let snapshot = CommandOutputSnapshot(command: nil, directory: nil, isRemote: false, exitCode: nil,
                                             duration: nil, text: text, truncated: false, isFallback: true)
        let browser = CommandOutputBrowser(snapshot: snapshot)
        let panel = browser.panel
        let compare = try key("d", code: kVK_ANSI_D, flags: .command)
        XCTAssertFalse(panel.compare.isEnabled)
        panel.table.selectRowIndexes(IndexSet(integersIn: 1...3), byExtendingSelection: false)
        XCTAssertTrue(panel.compare.isEnabled)
        XCTAssertTrue(panel.performKeyEquivalent(with: compare))
        XCTAssertEqual(panel.table.numberOfSelectedRows, 0)
        let selection = IndexSet(integersIn: 5...7)
        panel.table.selectRowIndexes(selection, byExtendingSelection: false)
        XCTAssertTrue(panel.performKeyEquivalent(with: compare))
        XCTAssertFalse(panel.backToOutput.isHidden)
        XCTAssertTrue(panel.context.isHidden)
        XCTAssertNil(browser.selectionMenu(for: 0))
        XCTAssertEqual(panel.table.numberOfSelectedRows, 0)
        var copied = ""
        browser.copy = { copied = $0 }
        browser.copyOutput()
        XCTAssertEqual(copied, "- first\n+ second")
        panel.addedOnly.state = .on
        browser.applyFilter()
        XCTAssertEqual(browser.outputText, "+ second")
        browser.cancel()
        XCTAssertTrue(panel.backToOutput.isHidden)
        XCTAssertEqual(panel.table.selectedRowIndexes, selection)
        XCTAssertEqual(browser.outputText, "alpha\nbeta\nsecond")
        browser.compareOutput()
        browser.cancel()
        XCTAssertFalse(panel.compare.isEnabled)
        XCTAssertEqual(browser.outputText, text)
    }

    func testComparePreviousRunWithFileHintsAndFilterRestoration() throws {
        let harness = TerminalTestHarness()
        harness.sendCurrentDirectory(path: "/project")
        for message in ["old.swift:18: error: old", "new.swift:31: error: new"] {
            harness.sendPromptStart()
            harness.appendText("$ ")
            harness.sendCommandStart()
            harness.appendText("swift build")
            harness.newline()
            harness.sendCommandEnd()
            harness.appendText(message)
            harness.newline()
            harness.sendReturnCode(1)
        }
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let browser = CommandOutputBrowser(snapshot: try XCTUnwrap(history.latest()), history: history)
        let panel = browser.panel
        panel.scope.selectedSegment = 1
        panel.filter.stringValue = "new"
        browser.applyFilter()
        browser.compareOutput()
        XCTAssertEqual(browser.outputText, "- old.swift:18: error: old\n+ new.swift:31: error: new")
        XCTAssertEqual(panel.filter.stringValue, "")
        var opened = [String]()
        browser.openLocation = { location, _ in opened.append(location.path); return true }
        panel.contentView?.layoutSubtreeIfNeeded()
        browser.toggleHints()
        XCTAssertEqual(browser.hints, [1: "a"])
        XCTAssertTrue(browser.handleKey(try key("a", code: kVK_ANSI_A)))
        XCTAssertEqual(opened, ["new.swift"])
        browser.cancel()
        XCTAssertEqual(panel.scope.selectedSegment, 1)
        XCTAssertEqual(panel.filter.stringValue, "new")
        XCTAssertEqual(browser.outputText, "new.swift:31: error: new")
    }

    func testQuickComparisonDuringIndexingAndEscapeDuringFilter() throws {
        let harness = TerminalTestHarness(width: 100, height: 24)
        let longLine = String(repeating: "abcdefgh", count: 650)
        for message in ["old.swift:4: error: removed", longLine] {
            harness.sendPromptStart()
            harness.appendText("$ ")
            harness.sendCommandStart()
            harness.appendText("make")
            harness.newline()
            harness.sendCommandEnd()
            harness.appendText(message)
            harness.newline()
            harness.sendReturnCode(0)
        }
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let browser = CommandOutputBrowser(snapshot: try XCTUnwrap(history.latest()), history: history)
        let panel = browser.panel
        XCTAssertTrue(browser.rows.isEmpty)
        browser.compareOutput()
        let ready = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { !panel.backToOutput.isHidden && browser.rows.count == 2 }
        }, evaluatedWith: nil)
        wait(for: [ready], timeout: 10)
        panel.addedOnly.state = .on
        browser.applyFilter()
        XCTAssertEqual(browser.outputText, "+ " + longLine)
        XCTAssertTrue(panel.scope.label(forSegment: 1)?.hasSuffix("0") == true)
        panel.filter.stringValue = "old"
        browser.applyFilter()
        XCTAssertFalse(panel.copyLines.isEnabled)
        browser.cancel()
        XCTAssertEqual(browser.outputText, longLine)
        XCTAssertTrue(panel.backToOutput.isHidden)
        browser.compareOutput()
        XCTAssertFalse(panel.copyLines.isEnabled)
        browser.cancel()
        XCTAssertEqual(browser.outputText, longLine)
        browser.previousCommand()
        XCTAssertEqual(browser.outputText, "old.swift:4: error: removed")
    }

    func testContextMenuComparesClickedCommandInsteadOfLatest() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let screen = session.screen
        func run(_ message: String) {
            screen.performBlock(joinedThreads: { _, state, _ in
                state.terminalEnabled = true
                state.terminalPromptDidStart(false, kind: .initial, freshLine: true, aid: nil)
                state.appendString(atCursor: "$ ")
                state.terminalCommandDidStart()
                state.appendString(atCursor: "make")
                state.appendCarriageReturnLineFeed()
                state.terminalCommandDidEnd()
                state.appendString(atCursor: message)
                state.appendCarriageReturnLineFeed()
                state.terminalReturnCode(ofLastCommandWas: 0, aid: nil)
            })
            screen.performBlock(joinedThreads: { _, _, _ in })
        }
        run("first")
        run("second")
        let mark = try XCTUnwrap(screen.lastPromptMark())
        run("latest")
        let line = screen.lineNumberRange(of: mark.entry?.interval).location
        let point = NSPoint(x: CGFloat(iTermPreferences.sideMargins()) + 3.5 * view.charWidth,
                            y: (CGFloat(line) + 0.5) * view.lineHeight)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(point, to: nil),
                                                    modifierFlags: [], timestamp: 0, windowNumber: fixture.window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        let item = try XCTUnwrap(menu.items.first { $0.action == NSSelectorFromString("compareCommandOutput:") })
        XCTAssertEqual(item.representedObject as? String, mark.guid)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let browser = try XCTUnwrap(session.swiftState.commandOutputBrowser)
        XCTAssertEqual(browser.outputText, "- first\n+ second")
        browser.cancel()
        XCTAssertEqual(browser.outputText, "second")
        browser.nextCommand()
        XCTAssertEqual(browser.outputText, "latest")
        let closed = expectation(forNotification: NSWindow.didEndSheetNotification, object: fixture.window)
        browser.dismiss()
        await fulfillment(of: [closed], timeout: 5)
    }

    func testCompareFromTerminalAndReturnInBothAppearances() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let before = ["Building for debugging…", "Sources/Parser.swift:72:12: error: missing return",
                      "Sources/Token.swift:17:5: warning: unused variable", "Build failed"]
        let after = ["Building for debugging…", "Sources/Lexer.swift:39:5: warning: unused variable",
                     "Sources/Token.swift:17:5: warning: unused variable", "Build complete! (1.43s)"]
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            for (lines, status) in [(before, 1), (after, 0)] {
                state.terminalPromptDidStart(false, kind: .initial, freshLine: true, aid: nil)
                state.appendString(atCursor: "$ ")
                state.terminalCommandDidStart()
                state.appendString(atCursor: "swift build")
                state.appendCarriageReturnLineFeed()
                state.terminalCommandDidEnd()
                for line in lines {
                    state.appendString(atCursor: line)
                    state.appendCarriageReturnLineFeed()
                }
                state.terminalReturnCode(ofLastCommandWas: NSNumber(value: status), aid: nil)
            }
        })
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("browseCommandOutput:"), to: fixture.terminal, from: nil))
        let browser = try XCTUnwrap(session.swiftState.commandOutputBrowser)
        let panel = browser.panel
        let view = try XCTUnwrap(panel.contentView)
        let compare = try key("d", code: kVK_ANSI_D, flags: .command)
        let escape = try key("\u{1b}", code: kVK_Escape)
        for (appearance, size) in [(NSAppearance.Name.aqua, NSSize(width: 840, height: 510)),
                                   (.darkAqua, panel.contentMinSize)] {
            panel.appearance = NSAppearance(named: appearance)
            panel.setContentSize(size)
            for mode in ["Output", "Changes"] {
                if mode == "Changes" {
                    XCTAssertTrue(panel.performKeyEquivalent(with: compare))
                    XCTAssertFalse(panel.backToOutput.isHidden)
                    XCTAssertTrue(panel.result.stringValue.contains("1"))
                    XCTAssertEqual(browser.rows.count, 4)
                    XCTAssertTrue(browser.outputText.contains("- Build failed"))
                    XCTAssertFalse(browser.outputText.contains("Token.swift"))
                }
                view.layoutSubtreeIfNeeded()
                panel.displayIfNeeded()
                XCTAssertLessThanOrEqual(panel.heading.frame.maxX, panel.result.frame.minX)
                XCTAssertGreaterThan(panel.heading.frame.width, 100)
                XCTAssertLessThanOrEqual(panel.filter.frame.maxX, panel.scope.frame.minX)
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: view.bounds.size)
                let attachment = XCTAttachment(image: image)
                attachment.name = "Command \(mode) \(appearance.rawValue)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            panel.sendEvent(escape)
            XCTAssertIdentical(fixture.window.attachedSheet, panel)
            XCTAssertEqual(browser.outputText, after.joined(separator: "\n"))
        }
        let closed = expectation(forNotification: NSWindow.didEndSheetNotification, object: fixture.window)
        panel.sendEvent(escape)
        await fulfillment(of: [closed], timeout: 5)
        XCTAssertIdentical(fixture.terminal.currentSession(), session)
        XCTAssertNil(session.swiftState.commandOutputBrowser)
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
        panel.scope.selectedSegment = 1
        browser.applyFilter()
        let space = try key(" ", code: kVK_Space)
        panel.makeFirstResponder(panel.filter)
        XCTAssertFalse(browser.handleKey(space))
        panel.makeFirstResponder(panel.table)
        panel.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        panel.sendEvent(space)
        XCTAssertEqual(panel.table.selectedRow, 4)
        XCTAssertEqual(browser.rows.count, 9)
        let view = try XCTUnwrap(panel.contentView)
        view.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        XCTAssertFalse(panel.nextMatch.isHidden)
        XCTAssertLessThan(panel.summary.frame.maxX, panel.previousMatch.frame.minX)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: view.bounds.size)
        let attachment = XCTAttachment(image: image)
        attachment.name = "Reveal output"
        attachment.lifetime = .keepAlways
        add(attachment)
        let next = try key("g", code: kVK_ANSI_G, flags: .command)
        let previous = try key("G", code: kVK_ANSI_G, flags: [.command, .shift])
        XCTAssertTrue(panel.performKeyEquivalent(with: previous))
        XCTAssertEqual(panel.table.selectedRow, 7)
        XCTAssertTrue(panel.performKeyEquivalent(with: next))
        XCTAssertEqual(panel.table.selectedRow, 4)
        XCTAssertTrue(panel.nextMatch.sendAction(panel.nextMatch.action, to: panel.nextMatch.target))
        panel.sendEvent(space)
        XCTAssertEqual(browser.rows, [4, 7])
        XCTAssertEqual(panel.table.selectedRow, 1)
        XCTAssertTrue(panel.nextMatch.isHidden)
        panel.sendEvent(space)
        panel.sendEvent(escape)
        XCTAssertEqual(browser.rows, [4, 7])
        XCTAssertIdentical(parent.attachedSheet, panel)
        browser.previewContext()
        panel.sendEvent(escape)
        XCTAssertTrue(panel.preview.isHidden)
        panel.sendEvent(escape)
        wait(for: [closed], timeout: 5)
        XCTAssertNil(parent.attachedSheet)
    }
}
