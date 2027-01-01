import AppKit

/// A snapshot of the selected text, independent of subsequent terminal redraws.
struct SelectionTable {
    let rows: [[String]]
    var width: Int { rows[0].count }

    init?(_ text: String) {
        guard text.utf8.count <= 32768 else { return nil }
        var lines = text.split(maxSplits: 515, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.last?.isEmpty == true { lines.removeLast() }
        guard (2...515).contains(lines.count), !lines.contains(where: { $0.isEmpty }) else { return nil }

        let tabs = text.contains("\t")
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        let bordered = !tabs && trimmed.contains { $0.hasPrefix("|") && $0.hasSuffix("|") }
        let spaces = #/ {2,}/#
        var result = [[String]]()
        var columns: Int?
        for (index, line) in trimmed.enumerated() {
            let cells: [String]
            if tabs {
                // Explicit delimiters can represent empty cells, including at either edge.
                cells = lines[index].components(separatedBy: "\t")
            } else if bordered {
                if line.wholeMatch(of: #/\+(?:-+\+){2,}/#) != nil { continue }
                guard line.first == "|", line.last == "|", !line.contains("\\|") else { return nil }
                cells = line.dropFirst().dropLast().components(separatedBy: "|").map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                if result.count == 1 && cells.count == columns &&
                    cells.allSatisfy({ $0.wholeMatch(of: #/:?-{3,}:?/#) != nil }) { continue }
            } else {
                // Single spaces belong to values such as “Up 2 hours”.
                cells = line.split(separator: spaces).map(String.init)
            }
            guard (2...16).contains(cells.count), cells.count == (columns ?? cells.count) else { return nil }
            columns = cells.count
            result.append(cells)
        }
        guard (2...512).contains(result.count) else { return nil }
        rows = result
    }

    func statistics(forColumn index: Int) -> SelectionStatistics? {
        let fields = rows.map { $0[index].trimmingCharacters(in: .whitespaces)[...] }
        // Include numeric first rows. Never treat a mismatched unit or an
        // empty first cell as a header just to make the rest parse.
        let start = fields[0].first?.isLetter == true ? 1 : 0
        return SelectionStatistics(fields: Array(fields.dropFirst(start)))
    }

    var tsv: String {
        rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
    }

    var csv: String {
        rows.map { row in
            row.map { field in
                guard field.contains(",") || field.contains("\"") else { return field }
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\r\n")
    }

    var markdown: String {
        var lines = rows.map { row in
            let fields = row.map {
                $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|")
            }
            return "| " + fields.joined(separator: " | ") + " |"
        }
        lines.insert("|" + String(repeating: " --- |", count: width), at: 1)
        return lines.joined(separator: "\n")
    }
}

@MainActor
enum SelectionTableMenu {
    static func item(for table: SelectionTable, target: AnyObject, action: Selector) -> NSMenuItem {
        let title = NSLocalizedString("Copy Table", comment: "Terminal selection")
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        root.subtitle = String(format: NSLocalizedString("%ld rows × %ld columns", comment: "Terminal selection"),
                               table.rows.count, table.width)
        let menu = ColumnMenu(title: title)
        menu.delegate = menu
        menu.populate = { [weak target] menu in
            guard let target else { return }
            populate(menu, table: table, target: target, action: action)
        }
        root.submenu = menu
        return root
    }

    // Formatting exports and calculating per-column medians can wait until
    // the table submenu opens. AppKit may ask for updates more than once.
    private final class ColumnMenu: NSMenu, NSMenuDelegate {
        var populate: ((NSMenu) -> Void)?

        override func update() {
            populateIfNeeded()
            super.update()
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            populateIfNeeded()
        }

        private func populateIfNeeded() {
            let build = populate
            populate = nil
            build?(self)
        }
    }

    private static func populate(_ menu: NSMenu, table: SelectionTable, target: AnyObject, action: Selector) {
        let preview = NSMenuItem()
        preview.view = TableSample(table)
        menu.addItem(preview)
        func add(_ title: String, _ text: String, alternate: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.representedObject = text
            item.target = target
            if alternate {
                item.keyEquivalentModifierMask = .option
                item.isAlternate = true
            }
        }
        add(NSLocalizedString("TSV (tab-separated)", comment: "Table format"), table.tsv)
        add("CSV", table.csv)
        add(NSLocalizedString("Markdown (first row as header)", comment: "Table format"), table.markdown)
        menu.addItem(.separator())
        let heading = NSLocalizedString("Copy Column Without First Row (⌥ Includes It)", comment: "Table menu")
        menu.addItem(.sectionHeader(title: heading))
        var statistics = [NSMenuItem]()
        for (index, header) in table.rows[0].enumerated() {
            let name = header.count > 32 ? String(header.prefix(32)) + "…" : header
            let column = "\(index + 1)    \(name)"
            let data = table.rows.dropFirst().map { $0[index] }.joined(separator: "\n")
            add(column, data)
            let all = String(format: NSLocalizedString("%@  ·  All %ld rows", comment: "Table menu"),
                             column, table.rows.count)
            add(all, header + "\n" + data, alternate: true)
            if let stats = table.statistics(forColumn: index) {
                let label = stats.samples.count == table.rows.count
                    ? String(format: NSLocalizedString("Column %ld", comment: "Selection table"), index + 1)
                    : column
                let title = String(format: NSLocalizedString("%@  ·  %ld samples", comment: "Selection table"),
                                   label, stats.samples.count)
                statistics.append(SelectionStatisticsMenu.item(for: stats, title: title, target: target, action: action))
            }
        }
        if !statistics.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: NSLocalizedString("Column Statistics", comment: "Table menu")))
            statistics.forEach { menu.addItem($0) }
        }
    }
}

private final class TableSample: NSView {
    override var isFlipped: Bool { true }

    init(_ table: SelectionTable) {
        let rows = table.rows.prefix(4)
        let columns = min(table.width, 4)
        let width = CGFloat(max(260, columns * 98))
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: CGFloat(rows.count * 21 + 12)))
        let columnWidth = (width - 28) / CGFloat(columns)
        for (i, row) in rows.enumerated() {
            for (j, value) in row.prefix(columns).enumerated() {
                let label = NSTextField(labelWithString: value)
                label.font = .monospacedSystemFont(ofSize: 11, weight: i == 0 ? .semibold : .regular)
                label.lineBreakMode = .byTruncatingTail
                label.frame = NSRect(x: 14 + CGFloat(j) * columnWidth, y: CGFloat(8 + i * 21),
                                     width: columnWidth - 4, height: 17)
                addSubview(label)
            }
        }
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: NSRect(x: 9, y: 4, width: bounds.width - 18, height: 21),
                     xRadius: 4, yRadius: 4).fill()
    }
}
