import AppKit

/// Render only the explicitly included rows. Never read pixels from the window
/// or attach a text representation that could include hidden terminal output.
@MainActor
struct CommandOutputImage {
    let png: Data
    let preview: NSImage

    private struct Row {
        let number: Int
        let body: NSAttributedString
        let accent: NSColor?
        let gap: Bool
    }

    init?(model: CommandOutputModel, indices: [Int], command: String?, exitCode: Int?, truncated: Bool) {
        // Bound both shaping work and bitmap allocation. Ask for a smaller
        // selection rather than silently omitting part of the requested text.
        guard (1...40).contains(indices.count), (command?.utf8.count ?? 0) <= 1024 else { return nil }
        var budget = 16 * 1024
        let ink = NSColor(srgbRed: 0.89, green: 0.92, blue: 0.96, alpha: 1)
        let muted = NSColor(srgbRed: 0.57, green: 0.65, blue: 0.75, alpha: 1)
        let red = NSColor(srgbRed: 1, green: 0.54, blue: 0.52, alpha: 1)
        let gold = NSColor(srgbRed: 1, green: 0.80, blue: 0.44, alpha: 1)
        let mint = NSColor(srgbRed: 0.42, green: 0.89, blue: 0.78, alpha: 1)
        func text(_ value: String, _ color: NSColor, size: CGFloat = 14, bold: Bool = false) -> NSAttributedString {
            let font = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular)
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byCharWrapping
            style.defaultTabInterval = font.maximumAdvancement.width * 8
            style.tabStops = []
            return NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color,
                                                                  .paragraphStyle: style])
        }

        var rows = [Row]()
        for index in indices {
            guard model.lines.indices.contains(index) else { return nil }
            let line = model.lines[index]
            budget -= line.text.utf8.count
            guard budget >= 0 else { return nil }
            let accent: NSColor?
            switch line.severity {
            case .errors: accent = red
            case .warnings: accent = gold
            case .all: accent = nil
            }
            let gap = rows.last.map { line.number != $0.number + 1 } ?? false
            rows.append(Row(number: line.number, body: text(line.text, accent ?? ink), accent: accent, gap: gap))
        }

        let fallback = model.source == .scrollback
            ? NSLocalizedString("Scrollback · No command marks", comment: "")
            : NSLocalizedString("Command Output", comment: "")
        let heading = text(command.map { "$ " + $0 } ?? fallback, mint, bold: true)
        let badge = exitCode.map {
            text(String(format: NSLocalizedString("Exit %ld", comment: ""), $0), $0 == 0 ? mint : red,
                 size: 12, bold: true)
        }
        let badgeWidth = (badge?.size().width ?? 0) + 42
        let gutter = max(60, CGFloat(String(rows.map(\.number).max() ?? 0).count) * 9 + 36)
        let longest = rows.map { $0.body.size().width }.max() ?? 0
        let width = ceil(min(1024, max(520, longest + gutter + 28, heading.size().width + badgeWidth + 56)))
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        func height(_ string: NSAttributedString, width: CGFloat) -> CGFloat {
            let bounds = NSSize(width: width, height: .greatestFiniteMagnitude)
            return max(18, ceil(string.boundingRect(with: bounds, options: options).height))
        }
        let headingWidth = width - badgeWidth - 48
        let header = height(heading, width: headingWidth) + 34
        let bodyWidth = width - gutter - 24
        let heights = rows.map { height($0.body, width: bodyWidth) + 8 }
        let total = header + 28 + heights.reduce(0, +) + CGFloat(rows.filter(\.gap).count * 18) + (truncated ? 24 : 0)
        guard total <= 1280,
              let context = CGContext(data: nil, width: Int(width * 2), height: Int(total * 2), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: total * 2)
        context.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor(srgbRed: 0.065, green: 0.09, blue: 0.135, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: total).fill()
        NSColor.white.withAlphaComponent(0.05).setFill()
        NSRect(x: 0, y: 0, width: width, height: header).fill()
        heading.draw(with: NSRect(x: 24, y: 17, width: headingWidth, height: header - 30), options: options)
        if let badge {
            let rect = NSRect(x: width - badgeWidth, y: 14, width: badgeWidth - 22, height: 24)
            (exitCode == 0 ? mint : red).withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            badge.draw(at: NSPoint(x: rect.minX + 10, y: rect.midY - badge.size().height / 2))
        }
        var y = header + 14
        if truncated {
            text(NSLocalizedString("Earlier output omitted", comment: ""), muted, size: 12)
                .draw(at: NSPoint(x: gutter, y: y))
            y += 24
        }
        for (row, h) in zip(rows, heights) {
            if row.gap {
                text("⋯", muted).draw(at: NSPoint(x: gutter, y: y - 2))
                y += 18
            }
            if let accent = row.accent {
                accent.withAlphaComponent(0.08).setFill()
                NSRect(x: 0, y: y, width: width, height: h).fill()
                accent.setFill()
                NSRect(x: 0, y: y, width: 3, height: h).fill()
            }
            let number = text(String(row.number), muted, size: 12)
            number.draw(at: NSPoint(x: gutter - 18 - number.size().width, y: y + 5))
            row.body.draw(with: NSRect(x: gutter, y: y + 4, width: bodyWidth, height: h - 4), options: options)
            y += h
        }
        guard let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
              let preview = NSImage(data: data) else { return nil }
        preview.size = NSSize(width: width, height: total)
        self.preview = preview
        png = data
    }
}
