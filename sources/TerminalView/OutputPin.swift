import AppKit

/// A single app-wide reference. Never retain the source browser, session,
/// command, directory or file locations after the source sheet closes.
@MainActor
final class OutputPin: NSPanel, NSTableViewDelegate, NSTableViewDataSource {
    static let changed = Notification.Name("LattermOutputPinChanged")
    private(set) static var current: OutputPin?
    private(set) var lines = [CommandOutputModel.Line]()
    private let scroll = NSScrollView()
    let table = NSTableView()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pin"))
    var text: String { lines.map(\.text).joined(separator: "\n") }

    private init(rowCount: Int) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 430, height: 210),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = true
        contentMinSize = NSSize(width: 240, height: 90)
        contentView = scroll
        CommandOutputPanel.configure(table, column: column, scroll: scroll,
                                     title: NSLocalizedString("Pinned Output", comment: ""))
        table.delegate = self
        table.dataSource = self
        let height = max(contentMinSize.height, min(210, CGFloat(rowCount) * table.rowHeight + 6))
        setContentSize(NSSize(width: 430, height: height))
        initialFirstResponder = table
    }

    static func show(_ selection: [CommandOutputModel.Line], label: String, near window: NSWindow) {
        let pin = current ?? OutputPin(rowCount: selection.count)
        pin.lines = selection.map {
            CommandOutputModel.Line(number: $0.number, text: $0.text, severity: $0.severity, location: nil)
        }
        pin.title = NSLocalizedString("Pinned Output", comment: "") + "  ·  " + label
        let width = selection.reduce(0) { max($0, $1.text.utf8.count) }
        pin.column.width = max(pin.scroll.contentSize.width,
                               88 + CGFloat(width) * CommandOutputPanel.outputFont.maximumAdvancement.width)
        pin.table.deselectAll(nil)
        pin.table.reloadData()
        pin.table.scroll(.zero)
        if current == nil {
            pin.place(near: window)
            current = pin
            NotificationCenter.default.post(name: changed, object: nil)
        }
        pin.orderFront(nil)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard lines.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: OutputLineCell.id, owner: nil) as? OutputLineCell
            ?? OutputLineCell()
        cell.display(lines[row], hint: nil, canOpen: false)
        return cell
    }

    var selectedText: String {
        let rows = table.selectedRowIndexes
        return rows.isEmpty ? text : rows.map { lines[$0].text }.joined(separator: "\n")
    }

    @objc func copy(_ sender: Any?) {
        guard !lines.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(selectedText, forType: .string)
    }

    func place(near window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let right = window.frame.maxX + 8
        let left = window.frame.minX - frame.width - 8
        let x = right + frame.width <= area.maxX ? right : (left >= area.minX ? left : area.maxX - frame.width)
        let top = min(area.maxY, max(area.minY + frame.height, window.frame.maxY))
        setFrameTopLeftPoint(NSPoint(x: x, y: top))
    }

    override func close() {
        if Self.current === self {
            Self.current = nil
            lines.removeAll()
            table.reloadData()
            NotificationCenter.default.post(name: Self.changed, object: nil)
        }
        super.close()
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }
}
