import AppKit

/// Preserve source order, number spelling and escapes when copying a subtree.
/// Foundation validates the document. The cursor only indexes its UTF-8 spans.
struct SelectionJSON {
    struct Field {
        let pointer: String
        let json: String
        let value: String
        let childCount: Int?

        var summary: String {
            if let childCount {
                let format = json.first == "[" ? NSLocalizedString("[%ld items]", comment: "JSON array")
                                               : NSLocalizedString("{%ld keys}", comment: "JSON object")
                return String(format: format, childCount)
            }
            guard json.first == "\"", value.rangeOfCharacter(from: .controlCharacters) == nil else { return json }
            return "“\(value)”"
        }
    }

    let fields: [Field]

    init?(_ text: String) {
        guard text.utf8.count <= 32768,
              let first = text.utf8.first(where: { $0 > 32 }), first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else { return nil }
        let data = Data(text.utf8)
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { return nil }
        var cursor = Cursor(bytes: Array(data))
        guard (try? cursor.read(path: "", depth: 0)) != nil, !cursor.fields.isEmpty else { return nil }
        cursor.skipSpaces()
        guard cursor.index == data.count else { return nil }
        fields = cursor.fields
    }

    private struct Cursor {
        enum Failure: Error { case unsupported }
        let bytes: [UInt8]
        var fields = [Field]()
        var index = 0
        var budget = 512 * 1024

        var current: UInt8? { index < bytes.count ? bytes[index] : nil }

        mutating func skipSpaces() {
            while let byte = current, byte <= 32 { index += 1 }
        }

        mutating func string() throws -> String {
            guard current == UInt8(ascii: "\"") else { throw Failure.unsupported }
            let start = index
            index += 1
            while let byte = current {
                index += 1
                if byte == UInt8(ascii: "\"") {
                    return try JSONDecoder().decode(String.self, from: Data(bytes[start..<index]))
                }
                if byte == UInt8(ascii: "\\") { index += 1 }
            }
            throw Failure.unsupported
        }

        mutating func read(path: String, depth: Int) throws {
            guard depth <= 32, fields.count < 2048, path.utf8.count <= budget else { throw Failure.unsupported }
            budget -= path.utf8.count
            skipSpaces()
            guard let opening = current else { throw Failure.unsupported }
            let start = index
            let slot = fields.count
            if depth > 0 {
                fields.append(Field(pointer: path, json: "", value: "", childCount: nil))
            }
            var decoded: String?
            var children: Int?
            switch opening {
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                let object = opening == UInt8(ascii: "{")
                let end = object ? UInt8(ascii: "}") : UInt8(ascii: "]")
                index += 1
                skipSpaces()
                var keys = Set<[UInt8]>()
                var count = 0
                while current != end {
                    let token: String
                    if object {
                        let key = try string()
                        guard keys.insert(Array(key.utf8)).inserted else { throw Failure.unsupported }
                        token = key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
                        skipSpaces()
                        guard current == UInt8(ascii: ":") else { throw Failure.unsupported }
                        index += 1
                    } else {
                        token = String(count)
                    }
                    try read(path: path + "/" + token, depth: depth + 1)
                    count += 1
                    skipSpaces()
                    if current == end { break }
                    guard current == UInt8(ascii: ",") else { throw Failure.unsupported }
                    index += 1
                    skipSpaces()
                    guard current != end else { throw Failure.unsupported }
                }
                index += 1
                children = count
            case UInt8(ascii: "\""):
                decoded = try string()
            default:
                while let byte = current, byte > 32, byte != UInt8(ascii: ","),
                      byte != UInt8(ascii: "]"), byte != UInt8(ascii: "}") {
                    index += 1
                }
                guard index > start else { throw Failure.unsupported }
            }
            guard depth > 0 else { return }
            budget -= index - start
            guard budget >= 0 else { throw Failure.unsupported }
            let json = String(decoding: bytes[start..<index], as: UTF8.self)
            fields[slot] = Field(pointer: path, json: json, value: decoded ?? json, childCount: children)
        }
    }
}

@MainActor
@objc(LattermSelectionJSONInspector)
final class SelectionJSONInspector: NSObject {
    @objc static let shared = SelectionJSONInspector()
    private(set) weak var popover: NSPopover?

    private final class Target {
        weak var view: PTYTextView?
        let point: NSPoint
        let document: SelectionJSON

        init(view: PTYTextView, point: NSPoint, document: SelectionJSON) {
            self.view = view
            self.point = point
            self.document = document
        }
    }

    @objc(itemForText:event:inView:)
    func item(for text: String, event: NSEvent, in view: NSView) -> NSMenuItem? {
        guard let view = view as? PTYTextView, view.delegate?.textViewPasswordInput() != true,
              let document = SelectionJSON(text) else { return nil }
        let item = NSMenuItem(title: NSLocalizedString("Inspect JSON", comment: "Terminal selection"),
                              action: #selector(inspectJSON(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = Target(view: view, point: view.convert(event.locationInWindow, from: nil),
                                        document: document)
        return item
    }

    @objc private func inspectJSON(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? Target, let view = target.view,
              view.window != nil, view.delegate?.textViewPasswordInput() != true else { return }
        popover?.close()
        let controller = NSViewController()
        let content = SelectionJSONView(target.document)
        controller.view = content
        let panel = NSPopover()
        panel.behavior = .transient
        panel.contentViewController = controller
        panel.show(relativeTo: NSRect(origin: target.point, size: NSSize(width: 1, height: 1)),
                   of: view, preferredEdge: .maxY)
        popover = panel
        content.window?.makeFirstResponder(content.search)
    }
}

@MainActor
final class SelectionJSONView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private static let valueColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemTeal : NSColor(srgbRed: 0.02, green: 0.40, blue: 0.42, alpha: 1)
    }
    let search = NSSearchField()
    let table = NSTableView()
    let copyPointer = NSButton()
    let copyJSON = NSButton()
    let copyValue = NSButton()
    var pasteboard: NSPasteboard?
    private let feedback = NSTextField(labelWithString: "")
    private let preview = NSTextView.scrollableTextView()
    private let document: SelectionJSON
    private var fields: [SelectionJSON.Field]
    override var isFlipped: Bool { true }

    init(_ document: SelectionJSON) {
        self.document = document
        fields = document.fields
        super.init(frame: NSRect(x: 0, y: 0, width: 544, height: 398))
        search.frame = NSRect(x: 14, y: 12, width: 516, height: 26)
        search.placeholderString = NSLocalizedString("Filter JSON paths and values…", comment: "")
        search.setAccessibilityLabel(search.placeholderString)
        search.sendsSearchStringImmediately = true
        search.delegate = self
        addSubview(search)

        let scroll = NSScrollView(frame: NSRect(x: 14, y: 46, width: 516, height: 218))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.headerView = nil
        table.rowHeight = 25
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = true
        for (name, width) in [("JSON Pointer", 285.0), ("JSON", 205.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
            column.title = name
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(copyField(_:))
        scroll.documentView = table
        addSubview(scroll)

        preview.frame = NSRect(x: 14, y: 272, width: 516, height: 72)
        preview.borderType = .bezelBorder
        if let text = preview.documentView as? NSTextView {
            text.isEditable = false
            text.isRichText = false
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.textContainerInset = NSSize(width: 6, height: 6)
        }
        addSubview(preview)
        feedback.frame = NSRect(x: 16, y: 362, width: 120, height: 20)
        feedback.textColor = .secondaryLabelColor
        feedback.font = .systemFont(ofSize: 12)
        addSubview(feedback)
        let buttons = [(copyPointer, NSLocalizedString("Copy Pointer", comment: "JSON Pointer")),
                       (copyJSON, NSLocalizedString("Copy JSON", comment: "")),
                       (copyValue, NSLocalizedString("Copy Value", comment: ""))]
        for (i, pair) in buttons.enumerated() {
            let (button, title) = pair
            button.title = title
            button.bezelStyle = .rounded
            button.target = self
            button.action = #selector(copyField(_:))
            button.frame = NSRect(x: 135 + CGFloat(i) * 134, y: 354, width: 130, height: 32)
            addSubview(button)
        }
        reload()
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { fields.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column, fields.indices.contains(row) else { return nil }
        let label = tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTextField
            ?? NSTextField(labelWithString: "")
        label.identifier = column.identifier
        let field = fields[row]
        let pointer = column === tableView.tableColumns.first
        label.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        label.stringValue = pointer ? field.pointer : field.summary
        label.lineBreakMode = pointer ? .byTruncatingHead : .byTruncatingTail
        label.textColor = pointer ? .labelColor : (field.childCount == nil ? Self.valueColor : .secondaryLabelColor)
        label.toolTip = label.stringValue
        return label
    }

    func controlTextDidChange(_ notification: Notification) { reload() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === search, !textView.hasMarkedText() else { return false }
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !fields.isEmpty else { return true }
            let delta = commandSelector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let row = min(fields.count - 1, max(0, table.selectedRow + delta))
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            table.scrollRowToVisible(row)
        case #selector(NSResponder.insertNewline(_:)):
            copyField(copyValue)
        default:
            return false
        }
        return true
    }

    private func reload() {
        let query = search.stringValue
        fields = query.isEmpty ? document.fields : document.fields.filter {
            $0.pointer.localizedCaseInsensitiveContains(query) ||
            ($0.childCount == nil && $0.value.localizedCaseInsensitiveContains(query))
        }
        table.reloadData()
        table.scroll(.zero)
        table.selectRowIndexes(fields.isEmpty ? [] : IndexSet(integer: 0), byExtendingSelection: false)
        updateSelection()
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }

    private var selected: SelectionJSON.Field? {
        fields.indices.contains(table.selectedRow) ? fields[table.selectedRow] : nil
    }

    private func updateSelection() {
        let field = selected
        feedback.stringValue = "\(fields.count) / \(document.fields.count)"
        copyPointer.isEnabled = field != nil
        copyValue.isEnabled = field != nil
        copyJSON.isEnabled = field != nil
        if let text = preview.documentView as? NSTextView {
            text.string = field?.json ?? ""
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }

    @objc private func copyField(_ sender: AnyObject) {
        guard let selected else { return }
        if sender === table, table.clickedRow < 0 { return }
        let value = sender === copyPointer ? selected.pointer : (sender === copyJSON ? selected.json : selected.value)
        let board = pasteboard ?? .general
        board.clearContents()
        if board.setString(value, forType: .string) {
            feedback.stringValue = NSLocalizedString("Copied", comment: "")
        }
    }
}
