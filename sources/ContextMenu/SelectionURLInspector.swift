import AppKit

/// Decode individual fields only. Rebuilding a URL from URLQueryItem can change
/// escaping, duplicate keys, bare flags and the spelling of signed parameters.
struct SelectionURL {
    struct Part {
        let raw: String
        let name: String
        let value: String?
        let fragment: Bool

        var isTracking: Bool {
            guard !fragment else { return false }
            switch name.lowercased() {
            case "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
                 "utm_id", "gclid", "fbclid", "msclkid": return true
            default: return false
            }
        }
    }

    let base: String
    let parts: [Part]

    // Keep control characters escaped in the single-line preview and when
    // copying that field, so the clipboard cannot hide additional lines.
    private static func visibleValue(_ raw: String) -> String {
        guard let decoded = raw.removingPercentEncoding,
              decoded.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return raw }
        return decoded
    }

    init?(_ selection: String) {
        guard selection.utf8.count <= 16384 else { return nil }
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.prefix(4).lowercased() == "http",
              text.contains("?") || text.contains("#"),
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              !text.contains("\\"),
              // Escape literal Unicode for validation only. Preserve existing
              // percent escapes and let the strict parser reject malformed ones.
              let ascii = text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "!"..."~")),
              let components = URLComponents(string: ascii, encodingInvalidCharacters: false),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              components.host?.isEmpty == false, components.user == nil, components.password == nil else { return nil }

        let sections = text.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let request = sections[0].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        base = String(request[0])
        var result = [Part]()
        if request.count == 2 {
            let fields = request[1].split(separator: "&", maxSplits: 128, omittingEmptySubsequences: false)
            guard fields.count <= 128 else { return nil }
            for field in fields {
                let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let name = String(pair[0])
                let value = pair.count == 2 ? String(pair[1]) : nil
                result.append(Part(raw: String(field), name: Self.visibleValue(name),
                                   value: value.map(Self.visibleValue), fragment: false))
            }
        }
        if sections.count == 2 {
            let raw = String(sections[1])
            result.append(Part(raw: raw, name: "#", value: Self.visibleValue(raw), fragment: true))
        }
        guard !result.isEmpty else { return nil }
        parts = result
    }

    func keeping(_ indices: IndexSet) -> String {
        var output = base
        var first = true
        for (index, part) in parts.enumerated() where indices.contains(index) {
            output += part.fragment ? "#" : (first ? "?" : "&")
            output += part.raw
            first = false
        }
        return output
    }
}

@MainActor
final class SelectionURLView: NSView, NSTableViewDelegate, NSTableViewDataSource {
    let table = NSTableView()
    let removeTracking = NSButton()
    let restore = NSButton()
    let copyURL = NSButton()
    var pasteboard: NSPasteboard?
    private let url: SelectionURL
    private let preview = NSTextView.scrollableTextView()
    private let status = NSTextField(labelWithString: "")
    private var included: IndexSet
    private let tracking: IndexSet
    private(set) var output = ""
    override var isFlipped: Bool { true }

    init(_ url: SelectionURL) {
        self.url = url
        included = IndexSet(integersIn: url.parts.indices)
        tracking = IndexSet(url.parts.indices.filter { url.parts[$0].isTracking })
        let height = CGFloat(min(9, url.parts.count) * 30)
        super.init(frame: NSRect(x: 0, y: 0, width: 580, height: height + 191))
        let heading = NSTextField(labelWithString: url.base)
        heading.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        heading.lineBreakMode = .byTruncatingMiddle
        heading.frame = NSRect(x: 16, y: 16, width: 548, height: 20)
        heading.toolTip = url.base
        addSubview(heading)
        let scroll = NSScrollView(frame: NSRect(x: 16, y: 44, width: 548, height: height))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 30
        table.intercellSpacing = .zero
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel(NSLocalizedString("URL components", comment: "URL inspector"))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("parameter"))
        column.width = 526
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        addSubview(scroll)
        preview.frame = NSRect(x: 16, y: height + 54, width: 548, height: 82)
        preview.borderType = .bezelBorder
        if let text = preview.documentView as? NSTextView {
            text.isEditable = false
            text.isRichText = false
            text.isAutomaticLinkDetectionEnabled = false
            text.isAutomaticDataDetectionEnabled = false
            text.textContainerInset = NSSize(width: 6, height: 6)
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        }
        addSubview(preview)
        let y = height + 146
        func button(_ button: NSButton, _ title: String, x: CGFloat, width: CGFloat) {
            button.title = title
            button.bezelStyle = .rounded
            button.target = self
            button.action = #selector(performAction(_:))
            button.frame = NSRect(x: x, y: y, width: width, height: 32)
            addSubview(button)
        }
        button(removeTracking, NSLocalizedString("Remove Tracking Tags", comment: "URL inspector"), x: 12, width: 195)
        removeTracking.toolTip = tracking.map { url.parts[$0].name }.joined(separator: ", ")
        button(restore, NSLocalizedString("Restore URL", comment: ""), x: 210, width: 123)
        button(copyURL, NSLocalizedString("Copy URL", comment: ""), x: 435, width: 133)
        status.frame = NSRect(x: 335, y: y + 7, width: 98, height: 20)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.alignment = .center
        addSubview(status)
        refresh()
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { url.parts.count }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let part = url.parts[row]
        let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 526, height: 30))
        let toggle = NSButton(checkboxWithTitle: "", target: self, action: #selector(togglePart(_:)))
        let key = part.fragment ? NSLocalizedString("Fragment", comment: "URL inspector") : part.name
        toggle.setAccessibilityLabel(key)
        toggle.frame = NSRect(x: 6, y: 4, width: 22, height: 22)
        toggle.tag = row
        toggle.state = included.contains(row) ? .on : .off
        cell.addSubview(toggle)
        func label(_ value: String, x: CGFloat, width: CGFloat, bold: Bool) {
            let field = NSTextField(labelWithString: value)
            field.frame = NSRect(x: x, y: 6, width: width, height: 18)
            field.font = .monospacedSystemFont(ofSize: 12, weight: bold ? .medium : .regular)
            field.textColor = included.contains(row) ? .labelColor : .secondaryLabelColor
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = value
            cell.addSubview(field)
        }
        label(key, x: 34, width: 144, bold: true)
        label(part.value ?? "—", x: 186, width: 300, bold: false)
        let copy = NSButton(title: "", target: self, action: #selector(copyValue(_:)))
        let title = NSLocalizedString("Copy Value", comment: "")
        copy.image = NSImage(systemSymbolName: SFSymbol.docOnDoc.rawValue, accessibilityDescription: title)
        copy.imagePosition = .imageOnly
        copy.isBordered = false
        copy.toolTip = title
        copy.setAccessibilityLabel(title + " " + key)
        copy.tag = row
        copy.isEnabled = part.value != nil
        copy.frame = NSRect(x: 491, y: 3, width: 30, height: 24)
        cell.addSubview(copy)
        return cell
    }

    private func refresh() {
        output = url.keeping(included)
        restore.isEnabled = included.count != url.parts.count
        removeTracking.isEnabled = !tracking.isDisjoint(with: included)
        status.stringValue = "\(included.count) / \(url.parts.count)"
        if let text = preview.documentView as? NSTextView {
            text.string = output
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        table.reloadData()
    }

    @objc private func togglePart(_ sender: NSButton) {
        if sender.state == .on { included.insert(sender.tag) } else { included.remove(sender.tag) }
        refresh()
    }

    @objc private func performAction(_ sender: NSButton) {
        if sender === copyURL {
            copy(output)
            return
        }
        if sender === restore { included = IndexSet(integersIn: url.parts.indices) }
        if sender === removeTracking { included.subtract(tracking) }
        refresh()
    }

    @objc private func copyValue(_ sender: NSButton) {
        if let value = url.parts[sender.tag].value { copy(value) }
    }

    private func copy(_ value: String) {
        let board = pasteboard ?? .general
        board.clearContents()
        if board.setString(value, forType: .string) {
            status.stringValue = NSLocalizedString("Copied", comment: "")
        }
    }
}
