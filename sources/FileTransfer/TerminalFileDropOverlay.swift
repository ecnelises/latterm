import AppKit

/// Draws remote upload destinations above the scroll view's clip view. The terminal
/// can continue presenting Metal frames underneath, even when the document is transparent.
final class TerminalFileDropOverlay: NSView {
    struct Target: Equatable {
        let label: String
        var lines: Range<Int>
    }

    private weak var textView: PTYTextView?
    @objc var windowDropPoint: NSPoint = .zero {
        didSet { needsDisplay = true }
    }

    @objc(initWithTextView:)
    init?(textView: PTYTextView) {
        guard let scroll = textView.enclosingScrollView else { return nil }
        self.textView = textView
        let clip = scroll.contentView
        super.init(frame: clip.frame)
        setAccessibilityElement(false)
        scroll.addSubview(self, positioned: .above, relativeTo: clip)
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateViewport),
                                                   name: name, object: clip)
        }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @objc private func updateViewport() {
        guard let clip = textView?.enclosingScrollView?.contentView else { return }
        frame = clip.frame
        needsDisplay = true
    }

    static func targets(in lines: Range<Int>, labelAt: (Int) -> String?) -> [Target] {
        var targets = [Target]()
        for line in lines {
            guard let label = labelAt(line) else { continue }
            if let last = targets.last, last.label == label, last.lines.upperBound == line {
                targets[targets.count - 1].lines = last.lines.lowerBound..<(line + 1)
            } else {
                targets.append(Target(label: label, lines: line..<(line + 1)))
            }
        }
        return targets
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView, let data = textView.dataSource, textView.lineHeight > 0 else { return }
        let height = textView.lineHeight
        let visible = textView.convert(bounds, from: self)
        let first = max(0, Int(floor(visible.minY / height)))
        let end = min(Int(data.numberOfLines()), Int(ceil(visible.maxY / height)))
        guard first < end else { return }

        let selected = Int(floor(textView.convert(windowDropPoint, from: nil).y / height))
        let dark = textView.defaultBackgroundColor.isDark
        let outline: NSColor = dark ? .white : .black
        let border: NSColor = dark ? .lightGray : .darkGray
        let colors: [NSAttributedString.Key: Any] = [
            .foregroundColor: dark ? NSColor.black : NSColor.white,
            .strokeColor: outline, .strokeWidth: -4
        ]
        let targets = Self.targets(in: first..<end) { line in
            data.scpPath(forFile: "", onLine: Int32(line))?.stringValue()
        }
        for target in targets {
            let rect = convert(NSRect(x: visible.minX, y: CGFloat(target.lines.lowerBound) * height,
                                      width: visible.width, height: CGFloat(target.lines.count) * height),
                               from: textView)
            guard rect.intersects(dirtyRect) else { continue }
            let fill = target.lines.contains(selected) ? NSColor.selectedControlColor.withAlphaComponent(0.7)
                                                       : outline.withAlphaComponent(0.6)
            fill.setFill()
            rect.fill(using: .sourceOver)
            border.setStroke()
            NSBezierPath.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            let label = target.label as NSString
            let attributes = label.attributes(using: .boldSystemFont(ofSize: 8),
                                              fitting: rect.size, attributes: colors)
            label.draw(in: rect, withAttributes: attributes as? [NSAttributedString.Key: Any])
        }
    }
}
