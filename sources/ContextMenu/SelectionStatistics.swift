import AppKit

struct SelectionStatistics {
    let samples: [Decimal]
    let unit: String
    let sum: Decimal
    let median: Decimal
    let minimum: Decimal
    let maximum: Decimal

    // Keep enough decimal digits for exact sums and midpoint calculations.
    // Reject the whole selection if even one field is ambiguous.
    init?(_ text: String) {
        guard text.utf8.count <= 32768 else { return nil }
        self.init(fields: text.split(maxSplits: 2048, whereSeparator: \.isWhitespace))
    }

    // A table cell must contain exactly one value. Splitting on whitespace
    // here would silently drop empty cells or turn one row into two samples.
    init?(fields: [Substring]) {
        guard (2...2048).contains(fields.count) else { return nil }
        let locale = Locale(identifier: "en_US_POSIX")
        var values = [Decimal]()
        var suffix: String?
        let pattern = #/([+-]?(?:[0-9]{1,20}(?:\.[0-9]{1,12})?|\.[0-9]{1,12}))(%|ns|us|µs|μs|ms|s|B|KB|MB|GB|KiB|MiB|GiB)?/#
        for field in fields {
            guard let match = field.wholeMatch(of: pattern),
                  let value = Decimal(string: String(match.1), locale: locale) else { return nil }
            let current = String(match.2 ?? "")
            if let suffix, current != suffix { return nil }
            suffix = current
            values.append(value)
        }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        samples = values
        unit = suffix ?? ""
        sum = values.reduce(0, +)
        minimum = sorted[0]
        maximum = sorted[sorted.count - 1]
        median = (sorted[(sorted.count - 1) / 2] + sorted[middle]) / 2
    }

    var average: Decimal {
        var value = sum / Decimal(samples.count)
        var result = Decimal()
        // Retain four extra places for small fractional samples (up to 2048 values).
        let places = max(6, 4 - sum.exponent)
        NSDecimalRound(&result, &value, places, .plain)
        return result
    }

    func formatted(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue + unit
    }
}

@MainActor
@objc(LattermSelectionStatisticsMenu)
final class SelectionStatisticsMenu: NSObject {
    @objc(itemForText:inView:target:action:)
    static func item(for text: String, in view: NSView, target: AnyObject, action: Selector) -> NSMenuItem? {
        guard let terminal = view as? PTYTextView, terminal.delegate?.textViewPasswordInput() != true,
              let stats = SelectionStatistics(text) else { return nil }
        let title = String(format: NSLocalizedString("Statistics for %ld values", comment: "Selection menu"),
                           stats.samples.count)
        return item(for: stats, title: title, target: target, action: action)
    }

    static func item(for stats: SelectionStatistics, title: String, target: AnyObject, action: Selector) -> NSMenuItem {
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        root.submenu = menu
        let chart = NSMenuItem()
        chart.view = SelectionTrend(stats)
        menu.addItem(chart)
        let sum = stats.formatted(stats.sum)
        let mean = stats.average
        let average = stats.formatted(mean)
        let displayedAverage = mean * Decimal(stats.samples.count) == stats.sum ? average : "≈" + average
        root.subtitle = String(format: NSLocalizedString("Sum %@  ·  Average %@", comment: "Selection menu"),
                               sum, displayedAverage)
        func add(_ name: String, _ value: String, display: String? = nil) {
            let item = menu.addItem(withTitle: "\(name)    \(display ?? value)", action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = value
            item.toolTip = NSLocalizedString("Copy value", comment: "Selection statistics")
        }
        add(NSLocalizedString("Sum", comment: "Selection statistics"), sum)
        add(NSLocalizedString("Average", comment: "Selection statistics"), average, display: displayedAverage)
        add(NSLocalizedString("Median", comment: "Selection statistics"), stats.formatted(stats.median))
        add(NSLocalizedString("Minimum", comment: "Selection statistics"), stats.formatted(stats.minimum))
        add(NSLocalizedString("Maximum", comment: "Selection statistics"), stats.formatted(stats.maximum))
        add(NSLocalizedString("Count", comment: "Selection statistics"), String(stats.samples.count))
        return root
    }
}

private final class SelectionTrend: NSView {
    private let heights: [CGFloat]
    private let peak: Int?

    init(_ stats: SelectionStatistics) {
        let span = stats.maximum - stats.minimum
        heights = stats.samples.map {
            span == 0 ? 0.5 : CGFloat(NSDecimalNumber(decimal: ($0 - stats.minimum) / span).doubleValue)
        }
        peak = span == 0 ? nil : stats.samples.firstIndex(of: stats.maximum)
        super.init(frame: NSRect(x: 0, y: 0, width: 244, height: 88))
        let caption: String
        if let peak {
            caption = String(format: NSLocalizedString("Peak %@  ·  Sample %ld", comment: "Selection chart"),
                             stats.formatted(stats.maximum), peak + 1)
        } else {
            caption = String(format: NSLocalizedString("All values equal %@", comment: "Selection chart"),
                             stats.formatted(stats.maximum))
        }
        let label = NSTextField(labelWithString: caption)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 16, y: 64, width: bounds.width - 32, height: 18)
        label.autoresizingMask = [.width]
        addSubview(label)
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        let area = NSRect(x: 18, y: 12, width: bounds.width - 36, height: 44)
        let line = NSBezierPath()
        for (i, height) in heights.enumerated() {
            let point = NSPoint(x: area.minX + area.width * CGFloat(i) / CGFloat(heights.count - 1),
                                y: area.minY + height * area.height)
            if i == 0 { line.move(to: point) } else { line.line(to: point) }
            if i == peak {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)).fill()
            }
        }
        line.lineWidth = 1.5
        line.lineJoinStyle = .round
        NSColor.controlAccentColor.setStroke()
        line.stroke()
        line.line(to: NSPoint(x: area.maxX, y: area.minY - 4))
        line.line(to: NSPoint(x: area.minX, y: area.minY - 4))
        line.close()
        NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
        line.fill()
    }
}
