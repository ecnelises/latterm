import AppKit

@MainActor
protocol TerminalCoprocessSheetHost: AnyObject {
    var window: NSWindow? { get }
    func launchCoprocess(command: String)
}

extension PseudoTerminal: TerminalCoprocessSheetHost {
    func launchCoprocess(command: String) {
        currentSession()?.launchCoprocess(withCommand: command)
    }
}

@MainActor
@objc(TerminalCoprocessSheet)
final class TerminalCoprocessSheet: NSObject, NSComboBoxDelegate {
    private static let helpURL = URL(string: "http://www.iterm2.com/coprocesses.html")!

    private weak var host: TerminalCoprocessSheetHost?
    private var isPresenting = false

    var mostRecentlyUsedCommands: () -> [String] = {
        (Coprocess.mostRecentlyUsedCommands() as? [String]) ?? []
    }
    var shouldIgnoreErrors: (String) -> Bool = { command in
        Coprocess.shouldIgnoreErrors(fromCommand: command)
    }
    var setSilentlyIgnoreErrors: (Bool, String) -> Void = { shouldIgnore, command in
        Coprocess.setSilentlyIgnoreErrors(shouldIgnore, fromCommand: command)
    }
    var runModal: (NSWindow, NSWindow) -> NSApplication.ModalResponse = { panel, parent in
        iTermRunModalForWindowAbortingIfParentCloses(panel, parent)
    }
    var stopModal: () -> Void = {
        NSApp.stopModal()
    }
    var beep: () -> Void = {
        NSSound.beep()
    }
    var openHelpURL: (URL) -> Void = { url in
        NSWorkspace.shared.it_open(url)
    }

    private(set) lazy var panel: NSPanel = buildPanel()
    private(set) lazy var commandField: NSComboBox = {
        let comboBox = NSComboBox(frame: NSRect(x: 20, y: 67, width: 463, height: 26))
        comboBox.isEditable = true
        comboBox.isSelectable = true
        comboBox.usesSingleLineMode = true
        comboBox.numberOfVisibleItems = 10
        comboBox.placeholderString = NSLocalizedString("Enter Command", comment: "Coprocess sheet")
        comboBox.autoresizingMask = [.width, .minYMargin]
        comboBox.delegate = self
        if let cell = comboBox.cell as? NSComboBoxCell {
            cell.isScrollable = true
            cell.lineBreakMode = .byClipping
            cell.isBordered = true
            cell.isBezeled = true
            cell.bezelStyle = .squareBezel
            cell.drawsBackground = true
            cell.sendsActionOnEndEditing = true
        }
        return comboBox
    }()

    private(set) lazy var ignoreErrorsCheckbox: NSButton = {
        let button = NSButton(
            checkboxWithTitle: NSLocalizedString(
                "Silently ignore errors from this command",
                comment: "Coprocess sheet"),
            target: nil,
            action: nil)
        button.frame = NSRect(x: 18, y: 47, width: 465, height: 18)
        button.autoresizingMask = [.width, .minYMargin]
        return button
    }()

    private(set) lazy var helpButton: NSButton = {
        let button = NSButton(title: "", target: self, action: #selector(openHelp(_:)))
        button.bezelStyle = .helpButton
        button.frame = NSRect(x: 17, y: 17, width: 25, height: 25)
        button.autoresizingMask = [.maxXMargin, .minYMargin]
        return button
    }()

    private(set) lazy var cancelButton: NSButton = {
        let button = NSButton(
            title: NSLocalizedString("Cancel", comment: "Cancel button"),
            target: self,
            action: #selector(cancel(_:)))
        button.bezelStyle = .rounded
        button.keyEquivalent = "\u{1b}"
        button.frame = NSRect(x: 297, y: 13, width: 96, height: 32)
        button.autoresizingMask = [.minXMargin, .maxYMargin]
        return button
    }()

    private(set) lazy var okButton: NSButton = {
        let button = NSButton(
            title: NSLocalizedString("OK", comment: "OK button"),
            target: self,
            action: #selector(confirm(_:)))
        button.bezelStyle = .rounded
        button.keyEquivalent = "\r"
        button.frame = NSRect(x: 393, y: 13, width: 96, height: 32)
        button.autoresizingMask = [.minXMargin, .maxYMargin]
        return button
    }()

    init(host: TerminalCoprocessSheetHost) {
        self.host = host
        super.init()
    }

    @objc(initWithTerminal:)
    convenience init(terminal: PseudoTerminal) {
        self.init(host: terminal)
    }

    private func buildPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 503, height: 136),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .utilityWindow, .docModalWindow],
            backing: .buffered,
            defer: false)
        panel.title = "Window"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.autorecalculatesKeyViewLoop = false

        let contentView = NSView(frame: NSRect(x: 0, y: 0, width: 503, height: 136))
        contentView.autoresizingMask = [.width, .height]

        let promptLabel = NSTextField(
            labelWithString: NSLocalizedString("Coprocess command to run:", comment: "Coprocess sheet"))
        promptLabel.frame = NSRect(x: 17, y: 99, width: 466, height: 17)
        promptLabel.autoresizingMask = [.width, .minYMargin]
        contentView.addSubview(promptLabel)

        contentView.addSubview(commandField)
        contentView.addSubview(ignoreErrorsCheckbox)
        contentView.addSubview(helpButton)
        contentView.addSubview(cancelButton)
        contentView.addSubview(okButton)

        panel.contentView = contentView
        panel.initialFirstResponder = commandField
        return panel
    }

    @objc func present() {
        guard !isPresenting, let parentWindow = host?.window else {
            return
        }
        isPresenting = true
        defer { isPresenting = false }

        let sheet = panel
        parentWindow.beginSheet(sheet, completionHandler: nil)

        let mru = mostRecentlyUsedCommands()
        commandField.removeAllItems()
        if !mru.isEmpty {
            commandField.addItems(withObjectValues: mru)
        }
        syncIgnoreErrorsState(for: commandField.stringValue)

        _ = runModal(sheet, parentWindow)

        parentWindow.endSheet(sheet)
        sheet.orderOut(self)
    }

    @objc func confirm(_ sender: Any?) {
        let command = commandField.stringValue
        if command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            beep()
            return
        }
        host?.launchCoprocess(command: command)
        setSilentlyIgnoreErrors(ignoreErrorsCheckbox.state == .on, command)
        stopModal()
    }

    @objc func cancel(_ sender: Any?) {
        stopModal()
    }

    @objc func openHelp(_ sender: Any?) {
        openHelpURL(Self.helpURL)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let sender = notification.object as? NSObject, sender === commandField else {
            return
        }
        syncIgnoreErrorsState(for: commandField.stringValue)
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let sender = notification.object as? NSObject, sender === commandField else {
            return
        }
        let selectedIndex = commandField.indexOfSelectedItem
        if selectedIndex >= 0, let selected = commandField.itemObjectValue(at: selectedIndex) as? String {
            syncIgnoreErrorsState(for: selected)
        } else {
            syncIgnoreErrorsState(for: commandField.stringValue)
        }
    }

    private func syncIgnoreErrorsState(for command: String) {
        ignoreErrorsCheckbox.state = shouldIgnoreErrors(command) ? .on : .off
    }
}
