import AppKit

struct SelectionLogTimeline {
    struct Entry {
        let line: String
        let time: String
        let message: String
        let gap: Int64
    }

    let entries: [Entry]
    let longest: Int
    let elapsed: Int64

    // Use integer nanoseconds so close events survive even with modern epoch
    // dates. Unzoned logs describe wall-clock time, independent of the Mac’s zone.
    init?(_ text: String) {
        guard text.utf8.count <= 32768 else { return nil }
        let lines = text.split(maxSplits: 512, whereSeparator: \.isNewline)
        guard (2...512).contains(lines.count) else { return nil }
        let pattern = #/^(?:([0-9]{4}-[0-9]{2}-[0-9]{2})[T ])?([0-9]{2}:[0-9]{2}:[0-9]{2})(?:[.,]([0-9]{1,9}))?(Z|[+-][0-9]{2}:?[0-9]{2})?/#
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        var dates = [Substring: Int64]()
        var result = [Entry]()
        var previous: Int64?
        var shape: (dated: Bool, zoned: Bool)?
        var peak = 1
        var total: Int64 = 0
        for line in lines {
            var input = line.drop(while: \.isWhitespace)
            let bracketed = input.first == "["
            if bracketed { input = input.dropFirst() }
            guard let match = input.prefixMatch(of: pattern) else { return nil }
            var tail = input[match.range.upperBound...]
            if bracketed {
                guard tail.first == "]" else { return nil }
                tail = tail.dropFirst()
            }
            guard tail.isEmpty || tail.first?.isWhitespace == true else { return nil }
            let kind = (match.1 != nil, match.4 != nil)
            if let shape, shape != kind { return nil }
            shape = kind

            var seconds: Int64 = 0
            if let date = match.1 {
                if let cached = dates[date] {
                    seconds = cached
                } else {
                    let parts = date.split(separator: "-").compactMap { Int($0) }
                    guard parts.count == 3, (1970...2200).contains(parts[0]) else { return nil }
                    let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
                    guard components.isValidDate(in: calendar), let midnight = calendar.date(from: components) else { return nil }
                    seconds = Int64(midnight.timeIntervalSince1970)
                    dates[date] = seconds
                }
            }
            let clock = match.2.split(separator: ":").compactMap { Int64($0) }
            guard clock.count == 3, clock[0] < 24, clock[1] < 60, clock[2] < 60 else { return nil }
            seconds += clock[0] * 3600 + clock[1] * 60 + clock[2]
            if let zone = match.4, zone != "Z" {
                guard let hours = Int64(zone.dropFirst().prefix(2)), hours < 24,
                      let minutes = Int64(zone.suffix(2)), minutes < 60 else { return nil }
                let offset = hours * 3600 + minutes * 60
                seconds += zone.first == "-" ? offset : -offset
            }
            let fraction = match.3 ?? ""
            guard let nanos = Int64(fraction + String(repeating: "0", count: 9 - fraction.count)) else { return nil }
            let timestamp = seconds * 1_000_000_000 + nanos
            // Never guess that an out-of-order clock crossed midnight.
            let gap = timestamp - (previous ?? timestamp)
            guard gap >= 0 else { return nil }
            if result.count > 1, gap > result[peak].gap { peak = result.count }
            let timeEnd = match.3?.endIndex ?? match.2.endIndex
            let time = String(input[match.2.startIndex..<timeEnd])
            result.append(Entry(line: String(line), time: time,
                                message: String(tail.drop(while: \.isWhitespace)), gap: gap))
            previous = timestamp
            total += gap
        }
        entries = result
        longest = peak
        elapsed = total
    }

    static func duration(_ nanos: Int64) -> String {
        let unit: (Int, String)
        switch nanos {
        case 0: return "0 ms"
        case ..<1000: unit = (1, "ns")
        case ..<1_000_000: unit = (1000, "µs")
        case ..<1_000_000_000: unit = (1_000_000, "ms")
        default: unit = (1_000_000_000, "s")
        }
        return NSDecimalNumber(decimal: Decimal(nanos) / Decimal(unit.0)).stringValue + " " + unit.1
    }
}

@MainActor
@objc(LattermLogTimeline)
final class LogTimeline: NSObject {
    @objc static let shared = LogTimeline()
    private(set) weak var popover: NSPopover?

    @MainActor private final class Target {
        weak var view: PTYTextView?
        let point: NSPoint
        let timeline: SelectionLogTimeline

        init(_ view: PTYTextView, _ event: NSEvent, _ timeline: SelectionLogTimeline) {
            self.view = view
            self.point = view.convert(event.locationInWindow, from: nil)
            self.timeline = timeline
        }
    }

    @objc(itemForText:event:inView:)
    func item(for text: String, event: NSEvent, in view: NSView) -> NSMenuItem? {
        guard let view = view as? PTYTextView, view.delegate?.textViewPasswordInput() != true,
              let timeline = SelectionLogTimeline(text) else { return nil }
        let item = NSMenuItem(title: NSLocalizedString("Log Timeline", comment: "Terminal selection"),
                              action: #selector(showLogTimeline(_:)), keyEquivalent: "")
        item.subtitle = String(format: NSLocalizedString("Elapsed %@  ·  Longest gap %@", comment: "Log timeline"),
                               SelectionLogTimeline.duration(timeline.elapsed),
                               SelectionLogTimeline.duration(timeline.entries[timeline.longest].gap))
        item.target = self
        item.representedObject = Target(view, event, timeline)
        return item
    }

    @objc private func showLogTimeline(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? Target, let view = target.view,
              view.window != nil, view.delegate?.textViewPasswordInput() != true else { return }
        popover?.close()
        let controller = NSViewController()
        let content = LogTimelineView(target.timeline)
        controller.view = content
        let panel = NSPopover()
        panel.behavior = .transient
        panel.contentViewController = controller
        panel.show(relativeTo: NSRect(origin: target.point, size: NSSize(width: 1, height: 1)),
                   of: view, preferredEdge: .maxY)
        popover = panel
        content.window?.makeFirstResponder(content.table)
    }
}

@MainActor
final class LogTimelineView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let copyGap = NSButton()
    let copyPair = NSButton()
    let peak = NSButton()
    var pasteboard: NSPasteboard?
    private let timeline: SelectionLogTimeline
    private let barX: CGFloat
    private let detail = NSTextView.scrollableTextView()
    private let status = NSTextField(labelWithString: "")
    override var isFlipped: Bool { true }

    init(_ timeline: SelectionLogTimeline) {
        self.timeline = timeline
        let longestClock = timeline.entries.map { $0.time.utf8.count }.max() ?? 8
        barX = 88 + CGFloat(longestClock - 8) * 8
        let height = CGFloat(min(10, timeline.entries.count) * 28)
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: height + 184))
        let title = String(format: NSLocalizedString("%ld events  ·  %@ elapsed", comment: "Log timeline"),
                           timeline.entries.count, SelectionLogTimeline.duration(timeline.elapsed))
        let heading = NSTextField(labelWithString: title)
        heading.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        heading.frame = NSRect(x: 16, y: 16, width: 350, height: 21)
        addSubview(heading)
        let scroll = NSScrollView(frame: NSRect(x: 16, y: 48, width: 568, height: height))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.style = .plain
        table.headerView = nil
        table.rowHeight = 28
        table.intercellSpacing = .zero
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel(NSLocalizedString("Log Timeline", comment: ""))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("event"))
        column.width = 548
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        addSubview(scroll)
        detail.frame = NSRect(x: 16, y: height + 56, width: 568, height: 72)
        detail.borderType = .bezelBorder
        if let text = detail.documentView as? NSTextView {
            text.isEditable = false
            text.isRichText = false
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.textContainerInset = NSSize(width: 6, height: 6)
        }
        addSubview(detail)
        let y = height + 138
        status.frame = NSRect(x: 16, y: y + 7, width: 265, height: 20)
        status.textColor = .secondaryLabelColor
        addSubview(status)
        func button(_ control: NSButton, title: String, frame: NSRect) {
            control.title = title
            control.target = self
            control.action = #selector(performAction(_:))
            control.bezelStyle = .rounded
            control.frame = frame
            addSubview(control)
        }
        let longest = SelectionLogTimeline.duration(timeline.entries[timeline.longest].gap)
        button(peak, title: String(format: NSLocalizedString("Longest gap  %@", comment: ""), longest),
               frame: NSRect(x: 366, y: 9, width: 222, height: 32))
        button(copyGap, title: NSLocalizedString("Copy Interval", comment: ""), frame: NSRect(x: 288, y: y, width: 145, height: 32))
        button(copyPair, title: NSLocalizedString("Copy Both Lines", comment: ""), frame: NSRect(x: 438, y: y, width: 150, height: 32))
        table.reloadData()
        performAction(peak)
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { timeline.entries.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let entry = timeline.entries[row]
        let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 548, height: 28))
        func label(_ value: String, x: CGFloat, width: CGFloat) {
            let field = NSTextField(labelWithString: value)
            field.frame = NSRect(x: x, y: 5, width: width, height: 18)
            field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            field.lineBreakMode = .byTruncatingTail
            field.toolTip = value
            cell.addSubview(field)
        }
        label(entry.time, x: 5, width: barX - 11)
        let maxGap = timeline.entries[timeline.longest].gap
        if entry.gap > 0 {
            let width = max(2, 92 * CGFloat(entry.gap) / CGFloat(maxGap))
            let bar = NSBox(frame: NSRect(x: barX, y: 10, width: width, height: 8))
            bar.boxType = .custom
            bar.borderWidth = 0
            bar.cornerRadius = min(3, width / 2)
            bar.fillColor = entry.gap == maxGap ? .systemOrange : .controlAccentColor
            cell.addSubview(bar)
        }
        label(row == 0 ? "—" : SelectionLogTimeline.duration(entry.gap), x: barX + 101, width: 102)
        let messageX = barX + 210
        label(entry.message, x: messageX, width: 546 - messageX)
        return cell
    }

    private var selectedLines: String {
        let row = table.selectedRow
        guard row >= 0 else { return "" }
        return timeline.entries[max(0, row - 1)...row].map(\.line).joined(separator: "\n")
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        copyGap.isEnabled = row > 0
        copyPair.isEnabled = row > 0
        status.stringValue = row > 0 ? String(format: NSLocalizedString("Events %ld → %ld", comment: ""), row, row + 1) : ""
        if let text = detail.documentView as? NSTextView {
            text.string = selectedLines
            text.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }

    @objc private func performAction(_ sender: NSButton) {
        if sender === peak {
            table.selectRowIndexes(IndexSet(integer: timeline.longest), byExtendingSelection: false)
            table.scrollRowToVisible(timeline.longest)
            return
        }
        guard table.selectedRow > 0 else { return }
        let value = sender === copyGap ? SelectionLogTimeline.duration(timeline.entries[table.selectedRow].gap) : selectedLines
        let board = pasteboard ?? .general
        board.clearContents()
        if board.setString(value, forType: .string) {
            status.stringValue = NSLocalizedString("Copied", comment: "")
        }
    }
}
