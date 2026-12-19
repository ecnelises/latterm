//
//  SSHConfigurationWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/9/22.
//

import Foundation

fileprivate struct Config {
    var sshIntegration: Bool = true
    var environmentVariablesToCopy: [String] = []
    var filesToCopy: [(String, String)] = []
    var pathToSSH: String?

    private enum Keys: String {
        case sshIntegration
        case environmentVariablesToCopy
        case filesToCopy
        case pathToSSH
    }

    var dictionaryValue: [String: AnyObject] {
        let filesArrays = filesToCopy.map { [$0.0, $0.1] }
        var dict: [String : AnyObject] = [
            Keys.sshIntegration.rawValue: NSNumber(value: sshIntegration) as AnyObject,
            Keys.environmentVariablesToCopy.rawValue: environmentVariablesToCopy as AnyObject,
            Keys.filesToCopy.rawValue: filesArrays as AnyObject,
        ]
        if let pathToSSH {
            dict[Keys.pathToSSH.rawValue] = pathToSSH as AnyObject
        }
        return dict.mapValues { $0 as AnyObject }
    }

    init(dictionary: [String: AnyObject]) {
        sshIntegration = dictionary[Keys.sshIntegration.rawValue] as? Bool ?? true
        environmentVariablesToCopy = dictionary[Keys.environmentVariablesToCopy.rawValue] as? [String] ?? []
        filesToCopy = (dictionary[Keys.filesToCopy.rawValue] as? [[String]] ?? []).map { ($0[0], $0[1]) }
        pathToSSH = dictionary[Keys.pathToSSH.rawValue].compactMap { $0 as? String }
    }

    init(sshIntegration: Bool,
         environmentVariablesToCopy: [String],
         filesToCopy: [(String, String)],
         pathToSSH: String?) {
        self.sshIntegration = sshIntegration
        self.environmentVariablesToCopy = environmentVariablesToCopy
        self.filesToCopy = filesToCopy
        self.pathToSSH = pathToSSH
    }

    init() {
        self.init(dictionary: [:])
    }
}


@objc(iTermSSHConfiguration)
class SSHConfiguration: NSObject {
    private let config: Config
    @objc var sshIntegration: Bool { config.sshIntegration }
    @objc var environmentVariablesToCopy: [String] { config.environmentVariablesToCopy }
    @objc var pathToSSH: String? { config.pathToSSH }
    @objc var filesToCopy: [iTermTuple<NSString, NSString>] {
        config.filesToCopy.map { tuple -> iTermTuple<NSString, NSString> in
            return iTermTuple(object: tuple.0 as NSString,
                              andObject: tuple.1 as NSString)
        }
    }
    @objc override init() {
        config = Config(sshIntegration: true, environmentVariablesToCopy: [], filesToCopy: [], pathToSSH: nil)
    }

    @objc init(dictionary: NSDictionary?) {
        config = Config(dictionary: (dictionary as? [String: AnyObject]) ?? [:])
    }
    @objc var dictionaryValue: [String: AnyObject] {
        return config.dictionaryValue
    }
}

@objc(iTermSSHConfigurationWindowController)
class SSHConfigurationWindowController: NSWindowController {
    private(set) var sshIntegrationButton: NSButton!
    private(set) var environmentVariablesToCopy: NSTokenField!
    private(set) var filesToCopyTable: BackspaceDeletingTableView!
    private(set) var sourceColumn: NSTableColumn!
    private(set) var destinationColumn: NSTableColumn!
    private(set) var segmentedControl: NSSegmentedControl!
    private(set) var pathToSSH: NSTextField!

    var ok = false

    private var config = Config()
    @objc var dictionaryValue: [String: AnyObject] {
        return config.dictionaryValue
    }

    @objc convenience init() {
        self.init(window: nil)
        loadWindow()
        windowDidLoad()
    }

    override func loadWindow() {
        let panel = iTermFocusablePanel(
            contentRect: NSRect(x: 196, y: 240, width: 480, height: 363),
            styleMask: [.closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Window"
        panel.minSize = NSSize(width: 480, height: 296)
        panel.isReleasedWhenClosed = false
        panel.autorecalculatesKeyViewLoop = false
        panel.allowsToolTipsWhenApplicationIsInactive = false

        let contentView = panel.contentView!
        contentView.wantsLayer = true

        sshIntegrationButton = NSButton(checkboxWithTitle: "SSH Integration",
                                        target: self,
                                        action: #selector(sshIntegrationEnabledDidChange(_:)))
        sshIntegrationButton.frame = NSRect(x: 18, y: 326, width: 122, height: 18)
        sshIntegrationButton.autoresizingMask = [.maxXMargin, .minYMargin]
        sshIntegrationButton.state = .on
        contentView.addSubview(sshIntegrationButton)

        let helpButton = NSButton(title: "", target: self, action: #selector(sshIntegrationHelp(_:)))
        helpButton.frame = NSRect(x: 140, y: 323, width: 25, height: 25)
        helpButton.autoresizingMask = [.maxXMargin, .minYMargin]
        helpButton.bezelStyle = .helpButton
        contentView.addSubview(helpButton)

        let envLabel = NSTextField(labelWithString: "Environment Variables to Copy to Remote Host:")
        envLabel.frame = NSRect(x: 18, y: 302, width: 291, height: 16)
        envLabel.autoresizingMask = [.maxXMargin, .minYMargin]
        envLabel.focusRingType = .none
        contentView.addSubview(envLabel)

        environmentVariablesToCopy = NSTokenField(frame: NSRect(x: 20, y: 273, width: 440, height: 21))
        environmentVariablesToCopy.autoresizingMask = [.width, .minYMargin]
        environmentVariablesToCopy.focusRingType = .none
        environmentVariablesToCopy.isEditable = true
        environmentVariablesToCopy.isSelectable = true
        environmentVariablesToCopy.isBezeled = true
        environmentVariablesToCopy.drawsBackground = true
        environmentVariablesToCopy.delegate = self
        contentView.addSubview(environmentVariablesToCopy)

        let pathLabel = NSTextField(labelWithString: "Path to SSH:")
        pathLabel.frame = NSRect(x: 18, y: 244, width: 81, height: 16)
        pathLabel.autoresizingMask = [.maxXMargin, .minYMargin]
        pathLabel.focusRingType = .none
        contentView.addSubview(pathLabel)

        pathToSSH = NSTextField(frame: NSRect(x: 105, y: 241, width: 275, height: 21))
        pathToSSH.autoresizingMask = [.maxXMargin, .minYMargin]
        pathToSSH.focusRingType = .none
        pathToSSH.isEditable = true
        pathToSSH.isSelectable = true
        pathToSSH.isBezeled = true
        pathToSSH.bezelStyle = .squareBezel
        pathToSSH.drawsBackground = true
        pathToSSH.placeholderString = "/usr/bin/ssh"
        contentView.addSubview(pathToSSH)

        let browseButton = NSButton(title: "Browse", target: self, action: #selector(browse(_:)))
        browseButton.frame = NSRect(x: 391, y: 235, width: 69, height: 32)
        browseButton.autoresizingMask = [.maxXMargin, .minYMargin]
        browseButton.bezelStyle = .rounded
        contentView.addSubview(browseButton)

        let filesLabel = NSTextField(labelWithString: "Files to Copy to Remote Host:")
        filesLabel.frame = NSRect(x: 18, y: 217, width: 185, height: 16)
        filesLabel.autoresizingMask = [.maxXMargin, .minYMargin]
        filesLabel.focusRingType = .none
        contentView.addSubview(filesLabel)

        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 60, width: 440, height: 149))
        scrollView.autoresizingMask = [.width, .height]
        scrollView.borderType = .bezelBorder
        scrollView.autohidesScrollers = true
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.usesPredominantAxisScrolling = false
        scrollView.horizontalLineScroll = 24
        scrollView.horizontalPageScroll = 10
        scrollView.verticalLineScroll = 24
        scrollView.verticalPageScroll = 10

        filesToCopyTable = BackspaceDeletingTableView(frame: NSRect(x: 0, y: 0, width: 438, height: 119))
        filesToCopyTable.autoresizingMask = [.width, .height]
        filesToCopyTable.rowHeight = 24
        filesToCopyTable.rowSizeStyle = .default
        filesToCopyTable.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        filesToCopyTable.allowsColumnReordering = false
        filesToCopyTable.autosaveTableColumns = false
        filesToCopyTable.intercellSpacing = NSSize(width: 17, height: 0)
        filesToCopyTable.headerView = NSTableHeaderView(frame: NSRect(x: 0, y: 0, width: 438, height: 28))

        sourceColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SSHConfig.Source"))
        sourceColumn.title = "File or Folder"
        sourceColumn.width = 200
        sourceColumn.minWidth = 40
        sourceColumn.maxWidth = 1000
        sourceColumn.resizingMask = [.autoresizingMask, .userResizingMask]

        destinationColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("SSHConfig.Destination"))
        destinationColumn.title = "Destination"
        destinationColumn.width = 209
        destinationColumn.minWidth = 10
        destinationColumn.maxWidth = CGFloat.greatestFiniteMagnitude
        destinationColumn.resizingMask = [.autoresizingMask, .userResizingMask]

        filesToCopyTable.addTableColumn(sourceColumn)
        filesToCopyTable.addTableColumn(destinationColumn)
        filesToCopyTable.dataSource = self
        filesToCopyTable.delegate = self
        scrollView.documentView = filesToCopyTable
        contentView.addSubview(scrollView)

        segmentedControl = NSSegmentedControl(images: [NSImage(named: NSImage.addTemplateName)!,
                                                       NSImage(named: NSImage.removeTemplateName)!],
                                              trackingMode: .momentary,
                                              target: self,
                                              action: #selector(segmentedControl(_:)))
        segmentedControl.frame = NSRect(x: 17, y: 25, width: 75, height: 26)
        segmentedControl.autoresizingMask = [.maxXMargin, .minYMargin]
        segmentedControl.setWidth(32, forSegment: 0)
        segmentedControl.setWidth(32, forSegment: 1)
        segmentedControl.setTag(0, forSegment: 0)
        segmentedControl.setTag(1, forSegment: 1)
        contentView.addSubview(segmentedControl)

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancelButton.frame = NSRect(x: 326, y: 20, width: 76, height: 32)
        cancelButton.autoresizingMask = [.minYMargin]
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        contentView.addSubview(cancelButton)

        let okButton = NSButton(title: "OK", target: self, action: #selector(ok(_:)))
        okButton.frame = NSRect(x: 414, y: 20, width: 53, height: 32)
        okButton.autoresizingMask = [.minYMargin]
        okButton.bezelStyle = .rounded
        okButton.keyEquivalent = "\r"
        contentView.addSubview(okButton)

        window = panel
    }

    @objc func load(_ dictionary: [String: AnyObject]) {
        _ = window
        config = Config(dictionary: dictionary)
        sshIntegrationButton.state = config.sshIntegration ? .on : .off
        environmentVariablesToCopy.stringValue = config.environmentVariablesToCopy.joined(separator: "\t")
        filesToCopyTable.reloadData()
        pathToSSH.stringValue = config.pathToSSH ?? ""
        updateEnabled()
    }

    override func windowDidLoad() {
        super.windowDidLoad()
        environmentVariablesToCopy.tokenizingCharacterSet = CharacterSet(charactersIn: "\t")
        filesToCopyTable.backspace = { [weak self] in
            self?.removeFile()
        }
    }

    private func updateEnabled() {
        let enabled = config.sshIntegration
        for control in [environmentVariablesToCopy, filesToCopyTable] {
            control?.isEnabled = enabled
        }
        segmentedControl.setEnabled(!filesToCopyTable.selectedRowIndexes.isEmpty, forSegment: 1)
    }

    private func addFile() {
        let (sources, destination) = chooseSourceFiles()
        for source in sources {
            add(source, destination: destination)
        }
    }

    private func add(_ source: String, destination: String) {
        let home = NSHomeDirectory()
        let nonEmptyDestination: String
        if source.hasPrefix(home) {
            let url = URL(fileURLWithPath: "~" + source.dropFirst(home.count))
            if destination.isEmpty {
                nonEmptyDestination = url.deletingLastPathComponent().path
            } else {
                nonEmptyDestination = destination
            }
        } else {
            if destination.isEmpty {
                nonEmptyDestination = "~"
            } else {
                nonEmptyDestination = destination
            }
        }
        let row = config.filesToCopy.count
        config.filesToCopy.append((source, nonEmptyDestination))
        filesToCopyTable.insertRows(at: IndexSet(integer: row))
    }

    private func removeFile() {
        config.filesToCopy.remove(at: filesToCopyTable.selectedRowIndexes)
        filesToCopyTable.removeRows(at: filesToCopyTable.selectedRowIndexes, withAnimation: [])
    }

    private func chooseSourceFiles() -> ([String], String) {
        let destinationView = SSHCopyDestinationView()
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.accessoryView = destinationView
        panel.isAccessoryViewDisclosed = true
        guard panel.runModal() == .OK else {
            return ([], "")
        }
        let paths = panel.urls.map { url -> String in
            let home = NSHomeDirectory()
            if url.path.hasPrefix(home) {
                return "~" + url.path.dropFirst(home.count)
            }
            return url.path
        }
        return (paths, destinationView.stringValue)
    }

    // MARK: - Actions

    class SSHBinaryPanelDelegate: NSObject, NSOpenSavePanelDelegate {
        func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
            var isDir: ObjCBool = false
            // Always enable directories so the user can navigate.
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                return true
            }
            // Enable only files that are executable.
            return FileManager.default.isExecutableFile(atPath: url.path)
        }

        func panel(_ sender: Any, validate url: URL) throws {
            var isDir: ObjCBool = false
            // If the file exists...
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                // ...and it's either a directory or not executable, throw an error.
                if isDir.boolValue || !FileManager.default.isExecutableFile(atPath: url.path) {
                    let errorInfo = [NSLocalizedDescriptionKey: "Selected file must be an executable."]
                    throw NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: errorInfo)
                }
            }
        }
    }

    class SSHBinaryPicker {
        // Keep a strong reference to the delegate during the panel's lifecycle.
        private var panelDelegate: SSHBinaryPanelDelegate?
        var completion: ((String?) -> ())?

        func pickSSHBinary() {
            let openPanel = NSOpenPanel()
            panelDelegate = SSHBinaryPanelDelegate()
            openPanel.delegate = panelDelegate

            openPanel.title = "Select SSH Binary"
            openPanel.canChooseFiles = true
            openPanel.canChooseDirectories = false
            openPanel.allowsMultipleSelection = false

            // Use the last directory if available; default to /usr/bin.
            let key = "NoSyncLastSSHDirectory"
            let lastDirectory = iTermUserDefaults.userDefaults().string(forKey: key) ?? "/usr/bin"
            openPanel.directoryURL = URL(fileURLWithPath: lastDirectory)
            openPanel.nameFieldStringValue = "ssh"

            openPanel.begin { [weak self] result in
                guard result == .OK,
                      let selectedURL = openPanel.url else {
                    return
                }

                // Save the directory for subsequent openings.
                let directory = selectedURL.deletingLastPathComponent()
                iTermUserDefaults.userDefaults().set(directory.path, forKey: key)

                // Since the delegate validated the selection, the file is a valid executable.
                self?.completion?(selectedURL.path)
            }
        }
    }

    private var picker: SSHBinaryPicker?

    @IBAction func browse(_ sender: Any) {
        picker = SSHBinaryPicker()
        picker?.completion = { [weak self] path in
            if let path {
                self?.pathToSSH.stringValue = path
            }
        }
        picker?.pickSSHBinary()
    }

    @IBAction func ok(_ sender: Any) {
        guard let window = window else {
            return
        }
        if pathToSSH.stringValue.isEmpty {
            config.pathToSSH = nil
        } else {
            config.pathToSSH = pathToSSH.stringValue
        }
        window.sheetParent?.endSheet(window, returnCode: .OK)
    }

    @IBAction func cancel(_ sender: Any) {
        guard let window = window else {
            return
        }
        window.sheetParent?.endSheet(window, returnCode: .cancel)
    }

    @IBAction func sshIntegrationEnabledDidChange(_ sender: Any) {
        config.sshIntegration = sshIntegrationButton.state == .on
        updateEnabled()
    }

    @IBAction func segmentedControl(_ sender: Any) {
        if segmentedControl.selectedSegment == 0 {
            addFile()
        } else {
            removeFile()
        }
    }

    @IBAction func sshIntegrationHelp(_ sender: Any) {
        NSWorkspace.shared.open(URL(string: "https://gitlab.com/gnachman/iterm2/-/wikis/SSH-Integration")!)
    }
}

extension SSHConfigurationWindowController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        return config.filesToCopy.count
    }
}

extension SSHConfigurationWindowController: NSTableViewDelegate {
    func tableViewSelectionDidChange(_ notification: Notification) {
        updateEnabled()
    }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?,
                   row: Int) -> NSView? {
        guard let tableColumn = tableColumn else {
            return nil
        }

        let string: String
        if tableColumn == sourceColumn {
            string = config.filesToCopy[row].0
        } else {
            string = config.filesToCopy[row].1
        }

        let identifier = tableColumn.identifier
        let view: NSTableCellView
        view = NSTableCellView()
        let textField = NSTextField.it_textFieldForTableView(withIdentifier: identifier.rawValue + "TextField")
        textField.usesSingleLineMode = false
        textField.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        textField.lineBreakMode = .byTruncatingHead
        textField.stringValue = string
        textField.toolTip = textField.stringValue
        textField.maximumNumberOfLines = 1
        textField.delegate = self
        textField.identifier = identifier
        view.textField = textField
        view.addSubview(textField)
        textField.autoresizingMask = [.width, .height]
        view.textField?.isEditable = true
        view.textField?.stringValue = string

        return view;
    }
}

extension SSHConfigurationWindowController: NSTextDelegate, NSTextFieldDelegate, NSTokenFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTokenField === environmentVariablesToCopy {
            config.environmentVariablesToCopy = environmentVariablesToCopy.stringValue.components(separatedBy: environmentVariablesToCopy.tokenizingCharacterSet)
        } else if let textField = obj.object as? NSTextField {
            if textField.identifier == sourceColumn.identifier {
                config.filesToCopy[filesToCopyTable.selectedRow].0 = textField.stringValue
            } else if textField.identifier == destinationColumn.identifier {
                config.filesToCopy[filesToCopyTable.selectedRow].1 = textField.stringValue
            }
        }
    }
}

fileprivate class SSHCopyDestinationView: NSView {
    private let textField: NSTextField
    private let label: NSTextField
    var stringValue: String {
        return textField.stringValue
    }

    init() {
        let fieldWidth = 350.0
        let margin = 10.0
        let vmargin = 8.0

        textField = NSTextField()
        textField.stringValue = "~"
        label = NSTextField(labelWithString: "Destination folder on remote host:")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.sizeToFit()

        super.init(frame: NSRect(x: 0,
                                 y: 0,
                                 width: label.frame.width + margin * 3 + fieldWidth,
                                 height: textField.frame.height + vmargin * 2))

        addSubview(label)

        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.isEditable = true
        textField.isSelectable = true
        textField.isBezeled = true
        textField.drawsBackground = true
        textField.usesSingleLineMode = true
        var frame = textField.frame
        frame.size.width = fieldWidth
        textField.frame = frame
        addSubview(textField)

        let views = ["label": label,
                     "field": textField]
        addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-10-[label]-10-[field]-10-|",
                                                      metrics: [:],
                                                      views: views))
        addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "V:|-8-[field]-8-|",
                                                      metrics: [:],
                                                      views: views))
        addConstraint(NSLayoutConstraint(item: textField,
                                         attribute: .width,
                                         relatedBy: .greaterThanOrEqual,
                                         toItem: nil,
                                         attribute: .notAnAttribute,
                                         multiplier: 1,
                                         constant: fieldWidth))
        addConstraint(NSLayoutConstraint(item: label,
                                         attribute: .firstBaseline,
                                         relatedBy: .equal,
                                         toItem: textField,
                                         attribute: .firstBaseline,
                                         multiplier: 1,
                                         constant: 0))
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }
}
