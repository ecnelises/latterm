import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalCoprocessSheetTests: XCTestCase {
    private final class Host: TerminalCoprocessSheetHost {
        var window: NSWindow?
        var launchedCommands = [String]()

        func launchCoprocess(command: String) {
            launchedCommands.append(command)
        }
    }

    private func makeParentWindow() -> NSWindow {
        NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false)
    }

    func testPresentPopulatesMRUAndSyncsInitialIgnoreErrors() {
        let host = Host()
        host.window = makeParentWindow()
        let sheet = TerminalCoprocessSheet(host: host)
        sheet.mostRecentlyUsedCommands = { ["cat", "tr a-z A-Z"] }
        sheet.shouldIgnoreErrors = { $0 == "cat" }
        sheet.commandField.stringValue = "cat"

        var modalCalls = 0
        sheet.runModal = { panel, parent in
            modalCalls += 1
            XCTAssertTrue(panel === sheet.panel)
            XCTAssertTrue(parent === host.window)
            XCTAssertEqual(sheet.commandField.objectValues as? [String], ["cat", "tr a-z A-Z"])
            XCTAssertEqual(sheet.ignoreErrorsCheckbox.state, .on)
            return .OK
        }

        sheet.present()

        XCTAssertEqual(modalCalls, 1)
        XCTAssertFalse(sheet.panel.isVisible)
        XCTAssertEqual(host.window?.sheets.count, 0)
    }

    func testEditingAndSelectionSyncIgnoreErrorsCheckbox() {
        let host = Host()
        let sheet = TerminalCoprocessSheet(host: host)
        let silentCommands: Set<String> = ["silent-cmd", "picked-silent"]
        sheet.shouldIgnoreErrors = { silentCommands.contains($0) }
        sheet.commandField.addItems(withObjectValues: ["noisy-cmd", "picked-silent"])

        sheet.commandField.stringValue = "silent-cmd"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: sheet.commandField))
        XCTAssertEqual(sheet.ignoreErrorsCheckbox.state, .on)

        sheet.commandField.stringValue = "noisy-cmd"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: sheet.commandField))
        XCTAssertEqual(sheet.ignoreErrorsCheckbox.state, .off)

        sheet.commandField.selectItem(at: 1)
        sheet.comboBoxSelectionDidChange(Notification(name: NSComboBox.selectionDidChangeNotification, object: sheet.commandField))
        XCTAssertEqual(sheet.ignoreErrorsCheckbox.state, .on)

        // Notifications from unrelated controls must not overwrite the checkbox.
        let other = NSComboBox()
        other.stringValue = "noisy-cmd"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: other))
        XCTAssertEqual(sheet.ignoreErrorsCheckbox.state, .on)
    }

    func testConfirmRejectsEmptyOrWhitespaceCommand() {
        let host = Host()
        let sheet = TerminalCoprocessSheet(host: host)
        var beeps = 0
        var stops = 0
        var persisted = [(Bool, String)]()
        sheet.beep = { beeps += 1 }
        sheet.stopModal = { stops += 1 }
        sheet.setSilentlyIgnoreErrors = { persisted.append(($0, $1)) }

        for value in ["", "   \n\t  "] {
            sheet.commandField.stringValue = value
            sheet.confirm(sheet.okButton)
        }

        XCTAssertEqual(beeps, 2)
        XCTAssertEqual(stops, 0)
        XCTAssertTrue(host.launchedCommands.isEmpty)
        XCTAssertTrue(persisted.isEmpty)
    }

    func testConfirmLaunchesCommandPersistsFlagAndStopsModal() {
        let host = Host()
        host.window = makeParentWindow()
        let sheet = TerminalCoprocessSheet(host: host)
        var stops = 0
        var persisted = [(Bool, String)]()
        sheet.mostRecentlyUsedCommands = { [] }
        sheet.shouldIgnoreErrors = { _ in false }
        sheet.setSilentlyIgnoreErrors = { persisted.append(($0, $1)) }
        sheet.stopModal = { stops += 1 }

        sheet.runModal = { _, _ in
            sheet.commandField.stringValue = "awk '{print}'"
            sheet.ignoreErrorsCheckbox.state = .on
            sheet.confirm(sheet.okButton)
            return .OK
        }

        sheet.present()

        XCTAssertEqual(host.launchedCommands, ["awk '{print}'"])
        XCTAssertEqual(persisted.count, 1)
        XCTAssertEqual(persisted.first?.0, true)
        XCTAssertEqual(persisted.first?.1, "awk '{print}'")
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(host.window?.sheets.count, 0)
    }

    func testCancelStopsModalWithoutLaunchingOrPersisting() {
        let host = Host()
        host.window = makeParentWindow()
        let sheet = TerminalCoprocessSheet(host: host)
        var stops = 0
        var persisted = 0
        sheet.mostRecentlyUsedCommands = { [] }
        sheet.shouldIgnoreErrors = { _ in true }
        sheet.setSilentlyIgnoreErrors = { _, _ in persisted += 1 }
        sheet.stopModal = { stops += 1 }

        sheet.runModal = { _, _ in
            sheet.commandField.stringValue = "cat"
            sheet.cancel(sheet.cancelButton)
            return .cancel
        }

        sheet.present()

        XCTAssertTrue(host.launchedCommands.isEmpty)
        XCTAssertEqual(persisted, 0)
        XCTAssertEqual(stops, 1)
    }

    func testHelpButtonOpensCoprocessDocumentationURL() {
        let host = Host()
        let sheet = TerminalCoprocessSheet(host: host)
        var opened = [URL]()
        sheet.openHelpURL = { opened.append($0) }

        sheet.openHelp(sheet.helpButton)

        XCTAssertEqual(opened, [URL(string: "http://www.iterm2.com/coprocesses.html")!])
    }

    func testPresentGuardsNilWindowAndReentrancy() {
        let host = Host()
        let sheet = TerminalCoprocessSheet(host: host)
        var modalCalls = 0
        sheet.mostRecentlyUsedCommands = { [] }
        sheet.shouldIgnoreErrors = { _ in false }
        sheet.runModal = { _, _ in
            modalCalls += 1
            // A nested present call while already presenting must be ignored.
            sheet.present()
            return .OK
        }

        sheet.present()
        XCTAssertEqual(modalCalls, 0)

        host.window = makeParentWindow()
        sheet.present()
        XCTAssertEqual(modalCalls, 1)
    }
}
