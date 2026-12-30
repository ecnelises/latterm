import Cocoa
import CoreText

@MainActor
final class GlyphPreview: NSView {
    private let cell: GlyphCell
    var face: GlyphFace? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(frame: NSRect, cell: GlyphCell, face: GlyphFace?) {
        self.cell = cell
        self.face = face
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityLabel(cell.text)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        defer { context.restoreGState() }
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).addClip()
        cell.colors.background.setFill()
        bounds.fill()
        let columns = face?.sample?.utf8.count ?? cell.columns
        let width = cell.rect.width * CGFloat(columns) / CGFloat(cell.columns)
        let zoom = min((bounds.width - 8) / width, (bounds.height - 8) / cell.rect.height)
        let size = NSSize(width: width * zoom, height: cell.rect.height * zoom)
        let box = NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                         width: size.width, height: size.height)
        if let face, face.sample != nil {
            let step = box.width / CGFloat(columns)
            NSColor.systemTeal.withAlphaComponent(0.22).setFill()
            NSRect(x: box.minX + CGFloat(face.sampleIndex) * step, y: box.minY,
                   width: step, height: box.height).fill()
        }
        context.setStrokeColor(cell.colors.foreground.withAlphaComponent(0.35).cgColor)
        context.setLineWidth(0.75)
        context.stroke(box)
        for i in 1..<columns {
            let x = box.minX + box.width * CGFloat(i) / CGFloat(columns)
            context.move(to: NSPoint(x: x, y: box.minY))
            context.addLine(to: NSPoint(x: x, y: box.maxY))
            context.strokePath()
        }
        if let face {
            let baseline = box.maxY + (cell.table.baselineOffset - face.info.customBaselineOffset) * zoom
            context.setStrokeColor(NSColor.systemTeal.cgColor)
            context.move(to: NSPoint(x: bounds.minX, y: baseline))
            context.addLine(to: NSPoint(x: bounds.maxX, y: baseline))
            context.strokePath()
            context.translateBy(x: box.minX, y: baseline)
            context.scaleBy(x: cell.doubleWidthLine ? 2 * zoom : zoom, y: -zoom)
            if face.syntheticItalic {
                context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0))
            }
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(face.line, context)
            if face.syntheticBold {
                context.textPosition = CGPoint(x: 1 / cell.scale, y: 0)
                CTLineDraw(face.line, context)
            }
        } else {
            context.translateBy(x: box.minX, y: box.minY)
            context.scaleBy(x: zoom, y: zoom)
            iTermBoxDrawingBezierCurveFactory.drawCode(inCurrentContext: cell.scalar.value,
                                                        cellSize: cell.rect.size, scale: cell.scale, isPoints: true,
                                                        offset: .zero, color: cell.colors.foreground.cgColor,
                                                        useNativePowerlineGlyphs: cell.nativePowerline)
        }
    }
}

private extension GlyphFace {
    var ruleTitle: String {
        switch origin {
        case .primary:
            return NSLocalizedString("Primary font", comment: "Glyph font rule")
        case .nonASCII:
            return NSLocalizedString("Non-ASCII font", comment: "Glyph font rule")
        case .exception(let entry):
            let start = String(format: "U+%04X", entry.range.lowerBound)
            let range = entry.count == 1 ? start : start + String(format: "–U+%04X", entry.range.upperBound - 1)
            return range + (remapped == 0 ? "" : String(format: " → U+%04X", remapped))
        case .language(let rule):
            return "\(rule.script.localizedTitle) · \(rule.scalePercent)%"
        }
    }

    var fallback: String {
        fonts.filter { $0 != info.font.fontName }.joined(separator: ", ")
    }

    var displayName: String {
        fonts.isEmpty ? info.font.fontName : fonts.joined(separator: ", ")
    }

    var identifiers: String {
        glyphs.map { String($0) }.joined(separator: ", ")
    }
}

private extension GlyphCell {
    var widthTitle: String {
        columns == 1 ? NSLocalizedString("1 cell", comment: "Glyph width")
            : String(format: NSLocalizedString("%d cells", comment: "Glyph width"), columns)
    }
}

// Cell colors precede selection, pane dimming and renderer contrast adjustments.
private struct InspectorRGB {
    let hex: String
    let luminance: Double

    func contrast(with other: InspectorRGB) -> String {
        let light = max(luminance, other.luminance)
        let dark = min(luminance, other.luminance)
        return String(format: "%.2f:1", (light + 0.05) / (dark + 0.05))
    }

    init?(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func linear(_ component: CGFloat) -> Double {
            component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        func byte(_ component: CGFloat) -> Int { Int((component * 255).rounded()) }
        let (r, g, b) = (rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        hex = String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
        luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}

@MainActor
final class GlyphInspectorView: NSView {
    private let cell: GlyphCell
    private let face: GlyphFace?
    private let sample: GlyphFace?
    private let interactive: Bool
    private var report: [String] = []
    private var colorY: CGFloat?
    private lazy var foreground = InspectorRGB(cell.colors.foreground)
    private lazy var background = InspectorRGB(cell.colors.background)
    private let hoverHint = NSLocalizedString("⌃⌥⌘ + ⇧ Colors", comment: "Glyph inspector")
    private var comparison: GlyphComparisonView?
    private final class PaletteButton: NSButton {
        var hex = ""
    }
    private var paletteView: NSView?
    private var paletteReport = [String]()
    private weak var fontButton: NSButton?
    private var bodyViews = [NSView]()
    private var copyFeedback: NSTextField?
    var copyPasteboard: NSPasteboard?
    private let copyTitle = NSLocalizedString("Copy Details", comment: "Glyph inspector")
    private let compareTitle = NSLocalizedString("Compare Fonts", comment: "Glyph inspector")
    var details: String { (report + (comparison?.report ?? paletteReport)).joined(separator: "\n") }
    override var isFlipped: Bool { true }

    init(cell: GlyphCell, interactive: Bool, showColors: Bool = false) {
        self.cell = cell
        self.face = showColors && !interactive ? nil : GlyphFace(cell)
        self.sample = interactive ? cell.operatorSample() : nil
        self.interactive = interactive
        let size = interactive ? NSSize(width: 364, height: 300) : NSSize(width: showColors ? 340 : 272, height: 86)
        super.init(frame: NSRect(origin: .zero, size: size))
        autoresizesSubviews = false
        report = [cell.text, cell.codePoints]
        if interactive {
            addDetails()
        } else if showColors {
            addColors(at: 12)
        } else {
            addSummary()
        }
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    private func addSummary() {
        addSubview(GlyphPreview(frame: NSRect(x: 10, y: 10, width: 66, height: 66), cell: cell, face: face))
        label("\(cell.codePoints)  ·  \(cell.widthTitle)", x: 88, y: 12,
              font: .monospacedSystemFont(ofSize: 13, weight: .semibold))
        if let face {
            label(face.displayName, x: 88, y: 34, font: .systemFont(ofSize: 12, weight: .medium))
            let source = face.fallback.isEmpty ? "\(face.info.font.pointSize.formatted()) pt · \(face.ruleTitle)"
                : String(format: NSLocalizedString("From %@", comment: "Glyph fallback"), face.info.font.fontName)
            label(source, x: 88, y: 55, secondary: true)
        } else {
            label(NSLocalizedString("Terminal drawing", comment: "Glyph inspector"), x: 88, y: 34)
            let name = cell.scalar.properties.name?.replacingOccurrences(of: "BOX DRAWINGS ", with: "") ?? ""
            label(name, x: 88, y: 55, font: .systemFont(ofSize: 11), secondary: true)
        }
    }

    private func addColors(at y: CGFloat) {
        guard let foreground, let background else { return }
        colorY = y
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        func channel(_ name: String, _ source: GlyphCell.ColorSource, _ hex: String, at top: CGFloat) {
            label(name, x: 15, y: top, width: 106, secondary: true)
            label(source.title, x: 124, y: top, width: 102, font: mono)
            label(hex, x: bounds.width - 87, y: top, font: mono)
            report.append("\(name) (sRGB)  \(source.title)  →  \(hex)")
        }
        channel(NSLocalizedString("Foreground", comment: ""), cell.colorSources.foreground, foreground.hex, at: y)
        channel(NSLocalizedString("Background", comment: ""), cell.colorSources.background, background.hex, at: y + 22)
        let ratio = foreground.contrast(with: background)
        let contrast = NSLocalizedString("Contrast", comment: "Cell color")
        label(contrast, x: 15, y: y + 44, width: 106, secondary: true)
        label(ratio, x: 124, y: y + 44, width: 62, font: mono)
        if interactive, cell.palette.count == 16 {
            let button = NSButton(title: "ANSI…", target: self, action: #selector(showPalette))
            button.controlSize = .small
            button.toolTip = NSLocalizedString("Compare ANSI colors", comment: "Glyph inspector")
            button.setAccessibilityLabel(button.toolTip)
            button.frame = NSRect(x: 188, y: y + 40, width: 64, height: 24)
            addSubview(button)
        }
        report.append("\(contrast)  \(ratio)")
        let sample = NSTextField(labelWithString: "Aa 012")
        sample.frame = NSRect(x: bounds.width - 104, y: y + 42, width: 80, height: 19)
        sample.alignment = .center
        sample.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        sample.drawsBackground = true
        sample.backgroundColor = cell.colors.background
        sample.textColor = cell.colors.foreground
        addSubview(sample)
    }

    private func addDetails() {
        addSubview(GlyphPreview(frame: NSRect(x: 14, y: 14, width: 82, height: 76), cell: cell, face: sample ?? face))
        let name = cell.text.unicodeScalars.compactMap { $0.properties.name }.joined(separator: " + ")
        let size: String
        if let sample, let sequence = sample.sample {
            size = String(format: NSLocalizedString("Cell %d of %d  ·  %.1f pt wide", comment: "Glyph within operator"),
                          sample.sampleIndex + 1, sequence.utf8.count, cell.rect.width * CGFloat(sequence.utf8.count))
        } else {
            size = String(format: "%@  ·  %.1f pt  ·  %.0f px", cell.widthTitle, cell.rect.width, cell.rect.width * cell.scale)
        }
        report += [name, size]
        label(cell.codePoints, x: 110, y: 18, font: .monospacedSystemFont(ofSize: 15, weight: .semibold))
        label(name, x: 110, y: 43, font: .systemFont(ofSize: 11), secondary: true)
        label(size, x: 110, y: 66, font: .monospacedDigitSystemFont(ofSize: 12, weight: .medium))
        var y: CGFloat = 114
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        func row(_ title: String, _ value: String, numeric: Bool = false) {
            label(title, x: 15, y: y, width: 106, secondary: true)
            label(value, x: 124, y: y, font: numeric ? mono : .systemFont(ofSize: 12))
            report.append("\(title)  \(value)")
            y += 22
        }
        if let face {
            row(NSLocalizedString("Font rule", comment: "Glyph inspector"), face.ruleTitle)
            let font = face.info.font
            row(NSLocalizedString("Selected font", comment: "Glyph inspector"), "\(font.fontName) · \(font.pointSize.formatted()) pt")
            if !face.fallback.isEmpty {
                row(NSLocalizedString("Fallback font", comment: "Glyph inspector"), face.fallback)
            }
            let idTitle = sample == nil ? NSLocalizedString("Glyph ID", comment: "Glyph inspector")
                : NSLocalizedString("Isolated glyph ID", comment: "Glyph inspector")
            row(idTitle, face.identifiers, numeric: true)
            let shift = String(format: "%+.1f pt", face.info.customBaselineOffset)
            row(NSLocalizedString("Baseline shift", comment: "Glyph inspector"), shift, numeric: true)
            let enabled = cell.ligatures && face.info.ligatureLevel > 0
            if let sample, let sequence = sample.sample {
                row(NSLocalizedString("Ligature preview", comment: "Glyph inspector"),
                    "\(sequence)  ·  #\(sample.identifiers)", numeric: true)
            } else {
                row(NSLocalizedString("Ligatures", comment: "Glyph inspector"),
                    enabled ? NSLocalizedString("Enabled", comment: "") : NSLocalizedString("Disabled", comment: ""))
            }
            var styles = [String]()
            if face.syntheticBold { styles.append(NSLocalizedString("Synthetic bold", comment: "Glyph inspector")) }
            if face.syntheticItalic { styles.append(NSLocalizedString("Synthetic italic", comment: "Glyph inspector")) }
            if !styles.isEmpty {
                row(NSLocalizedString("Style", comment: "Glyph inspector"), styles.joined(separator: ", "))
            }
        } else {
            row(NSLocalizedString("Renderer", comment: "Glyph inspector"),
                NSLocalizedString("Terminal drawing", comment: "Glyph inspector"))
        }
        addColors(at: y)
        bodyViews = subviews
        y += 76
        let hint = hoverHint
        var hintStart: CGFloat = 12
        if face != nil {
            let compare = NSButton(title: compareTitle, target: self, action: #selector(toggleComparison(_:)))
            compare.sizeToFit()
            compare.setFrameOrigin(NSPoint(x: 9, y: y - 3))
            fontButton = compare
            addSubview(compare)
            hintStart = compare.frame.maxX
        }
        let button = NSComboButton(title: copyTitle, menu: copyMenu(), target: self, action: #selector(copyDetails))
        button.sizeToFit()
        button.setFrameOrigin(NSPoint(x: bounds.width - button.frame.width - 9, y: y - 3))
        addSubview(button)
        let hintLabel = NSTextField(labelWithString: hint)
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.sizeToFit()
        let available = button.frame.minX - hintStart
        hintLabel.frame.size.width = max(0, available)
        hintLabel.alignment = .center
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.toolTip = hint
        hintLabel.setFrameOrigin(NSPoint(x: hintStart, y: y + 5))
        addSubview(hintLabel)
        copyFeedback = hintLabel
        setFrameSize(NSSize(width: bounds.width, height: y + 37))
    }

    @objc private func showPalette() {
        let panel = NSView(frame: NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - 43))
        let mode = NSSegmentedControl(labels: [NSLocalizedString("Foreground", comment: ""),
                                               NSLocalizedString("Background", comment: "")],
                                      trackingMode: .selectOne, target: self, action: #selector(updatePalette(_:)))
        mode.selectedSegment = 0
        mode.frame = NSRect(x: 12, y: panel.bounds.height - 37, width: 206, height: 28)
        panel.addSubview(mode)
        let back = NSButton(title: NSLocalizedString("Back", comment: ""), target: self, action: #selector(closePalette))
        back.frame = NSRect(x: 264, y: panel.bounds.height - 37, width: 88, height: 28)
        panel.addSubview(back)
        let rowHeight = floor((panel.bounds.height - 42) / 8)
        for index in cell.palette.indices {
            let button = PaletteButton(title: "", target: self, action: #selector(copyPaletteColor(_:)))
            button.isBordered = false
            let top = 41 + CGFloat(index % 8) * rowHeight
            button.frame = NSRect(x: index < 8 ? 10 : 184, y: panel.bounds.height - top - rowHeight,
                                  width: 170, height: rowHeight)
            panel.addSubview(button)
        }
        bodyViews.forEach { $0.isHidden = true }
        fontButton?.isHidden = true
        addSubview(panel)
        paletteView = panel
        updatePalette(mode)
        needsDisplay = true
    }

    @objc private func updatePalette(_ mode: NSSegmentedControl) {
        guard let panel = paletteView, let foreground, let background else { return }
        let varyText = mode.selectedSegment == 0
        let fixed = varyText ? background : foreground
        paletteReport = ["ANSI · " + (mode.label(forSegment: mode.selectedSegment) ?? "")]
        copyFeedback?.stringValue = NSLocalizedString("Click a color to copy its hex value", comment: "Glyph inspector")
        let buttons = panel.subviews.compactMap { $0 as? PaletteButton }
        for (index, button) in buttons.enumerated() {
            let color = cell.palette[index]
            guard let rgb = InspectorRGB(color) else { continue }
            let ratio = rgb.contrast(with: fixed)
            let description = "ANSI \(index)  \(rgb.hex)  \(ratio)"
            paletteReport.append(description)
            button.hex = rgb.hex
            let title = NSMutableAttributedString(string: String(format: "%2d ", index),
                                                  attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            title.append(NSAttributedString(string: " Aa ", attributes: [
                .foregroundColor: varyText ? color : cell.colors.foreground,
                .backgroundColor: varyText ? cell.colors.background : color
            ]))
            title.append(NSAttributedString(string: " \(rgb.hex) " + (ratio.count < 7 ? " " : "") + ratio,
                                            attributes: [.foregroundColor: NSColor.labelColor]))
            title.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
                               range: NSRange(location: 0, length: title.length))
            button.attributedTitle = title
            button.toolTip = description
            button.setAccessibilityLabel(description)
        }
    }

    @objc private func copyPaletteColor(_ sender: PaletteButton) {
        copyText(sender.hex)
    }

    @objc private func closePalette() {
        paletteView?.removeFromSuperview()
        paletteView = nil
        paletteReport.removeAll()
        bodyViews.forEach { $0.isHidden = false }
        fontButton?.isHidden = false
        copyFeedback?.stringValue = hoverHint
        needsDisplay = true
    }

    @objc func toggleComparison(_ sender: NSButton) {
        guard let face else { return }
        if let comparison {
            comparison.removeFromSuperview()
            self.comparison = nil
            sender.title = compareTitle
        } else {
            let frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - 43)
            let comparison = GlyphComparisonView(frame: frame, cell: cell, current: sample ?? face)
            addSubview(comparison)
            self.comparison = comparison
            sender.title = NSLocalizedString("Back", comment: "Glyph inspector")
        }
        copyFeedback?.stringValue = hoverHint
        bodyViews.forEach { $0.isHidden = comparison != nil }
        needsDisplay = true
    }

    private func copyMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ text: String) {
            let item = menu.addItem(withTitle: title, action: #selector(copyValue(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = text
            item.subtitle = text.count > 48 ? String(text.prefix(47)) + "…" : text
        }
        // Use the original cluster even when the font remaps its first scalar.
        add(NSLocalizedString("Copy Character", comment: "Glyph inspector"), cell.text)
        if let sequence = sample?.sample {
            add(NSLocalizedString("Copy Operator", comment: "Glyph inspector"), sequence)
        }
        add(NSLocalizedString("Copy Code Points", comment: "Glyph inspector"), cell.codePoints)
        add(NSLocalizedString("Copy UTF-8 Bytes", comment: "Glyph inspector"),
            cell.text.utf8.map { String(format: "%02X", $0) }.joined(separator: " "))
        add(NSLocalizedString("Copy Swift Escapes", comment: "Glyph inspector"),
            cell.text.unicodeScalars.map { String(format: "\\u{%04X}", $0.value) }.joined())
        if let foreground, let background {
            menu.addItem(.separator())
            add(NSLocalizedString("Copy Foreground Color", comment: "Glyph inspector"), foreground.hex)
            add(NSLocalizedString("Copy Background Color", comment: "Glyph inspector"), background.hex)
        }
        return menu
    }

    @objc private func copyDetails() {
        copyText(details)
    }

    @objc private func copyValue(_ item: NSMenuItem) {
        if let text = item.representedObject as? String { copyText(text) }
    }

    private func copyText(_ text: String) {
        let pasteboard = copyPasteboard ?? .general
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) {
            copyFeedback?.stringValue = NSLocalizedString("Copied", comment: "Glyph inspector")
        }
    }

    private func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat? = nil,
                       font: NSFont = .systemFont(ofSize: 12), secondary: Bool = false) {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.frame = NSRect(x: x, y: y, width: width ?? bounds.width - x - 12, height: 19)
        label.lineBreakMode = .byTruncatingTail
        if interactive { label.toolTip = text }
        addSubview(label)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        guard let colorY, comparison == nil, paletteView == nil else { return }
        if interactive {
            NSColor.separatorColor.setFill()
            NSRect(x: 15, y: 102, width: bounds.width - 30, height: 1).fill()
        }
        for (y, color) in [(colorY, cell.colors.foreground), (colorY + 22, cell.colors.background)] {
            let rect = NSRect(x: bounds.width - 104, y: y + 2, width: 12, height: 12)
            let dot = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
            color.setFill()
            dot.fill()
            NSColor.separatorColor.setStroke()
            dot.stroke()
        }
    }
}

// The trial uses the same cell geometry and baseline as the terminal. All
// font objects are private to this popover, including synthetic variants.
@MainActor
final class GlyphComparisonView: NSView {
    private let cell: GlyphCell
    private let current: GlyphFace
    private let trial: GlyphPreview
    private let family = NSPopUpButton(frame: .zero, pullsDown: false)
    private let name = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private let shift = NSStepper()
    private let size = NSStepper()
    private let sizeLabel = NSTextField(labelWithString: "")
    private let shiftLabel = NSTextField(labelWithString: "")
    private(set) var report = [String]()
    override var isFlipped: Bool { true }

    init(frame: NSRect, cell: GlyphCell, current: GlyphFace) {
        self.cell = cell
        self.current = current
        let well = NSRect(x: 14, y: 35, width: 162, height: frame.height - 162)
        trial = GlyphPreview(frame: well.offsetBy(dx: 174, dy: 0), cell: cell, face: current)
        super.init(frame: frame)
        addSubview(GlyphPreview(frame: well, cell: cell, face: current))
        addSubview(trial)
        let source = NSLocalizedString("Current", comment: "Glyph comparison")
        let preview = NSLocalizedString("Preview", comment: "Glyph comparison")
        let original = NSTextField(labelWithString: current.displayName)
        let metrics = NSTextField(labelWithString: Self.metrics(current))
        for (index, header) in [source, preview].enumerated() {
            let x = well.minX + CGFloat(index) * 174
            let title = NSTextField(labelWithString: header)
            let labels = [title, index == 0 ? original : name, index == 0 ? metrics : caption]
            for (i, label) in labels.enumerated() {
                let y = [CGFloat(11), well.maxY + 5, well.maxY + 23][i]
                label.frame = NSRect(x: x, y: y, width: well.width, height: 18)
                label.alignment = .center
                label.lineBreakMode = .byTruncatingMiddle
                label.font = .systemFont(ofSize: i == 2 ? 11 : 12, weight: i == 0 ? .semibold : .regular)
                label.textColor = i == 2 ? .secondaryLabelColor : .labelColor
                addSubview(label)
            }
        }
        original.toolTip = current.displayName
        family.frame = NSRect(x: 11, y: well.maxY + 46, width: frame.width - 22, height: 26)
        family.setAccessibilityLabel(NSLocalizedString("Preview font", comment: "Glyph comparison"))
        family.target = self
        family.action = #selector(updatePreview)
        configureFamilies()
        addSubview(family)
        for (i, control) in [size, shift].enumerated() {
            let x = well.minX + CGFloat(i) * 174
            let label = i == 0 ? sizeLabel : shiftLabel
            let y = well.maxY + 79
            label.frame = NSRect(x: x + 3, y: y + 3, width: well.width - 28, height: 18)
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            addSubview(label)
            control.frame = NSRect(x: x + well.width - 22, y: y, width: 16, height: 22)
            control.controlSize = .small
            control.increment = 0.5
            control.minValue = i == 0 ? 2 : -20
            control.maxValue = i == 0 ? 200 : 20
            control.doubleValue = i == 0 ? current.info.font.pointSize : current.info.customBaselineOffset
            control.valueWraps = false
            control.target = self
            control.action = #selector(updatePreview)
            addSubview(control)
        }
        updatePreview()
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    private func configureFamilies() {
        let families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // Put relevant language variants above the ordinary type-to-select
        // family list. This passes the same language hint as a profile rule.
        let scripts: [FontLanguageScript] = [.chineseSimplified, .japanese, .chineseTraditional, .korean]
        var preferred: Int?
        for script in scripts where script.codePointSet.contains(Int(cell.scalar.value)) {
            let font = script.preferredDefaultFontFamily(availableFamilies: families)
            if preferred == nil, font != current.info.font.familyName { preferred = family.numberOfItems }
            family.addItem(withTitle: "\(script.localizedTitle) · \(font)")
            family.lastItem?.representedObject = FontTable.LanguageRule(script: script, fontName: font)
        }
        if family.numberOfItems > 0 { family.menu?.addItem(.separator()) }
        family.addItems(withTitles: families)
        if let preferred {
            family.selectItem(at: preferred)
        } else {
            let options = [cell.table.asciiFont.font.familyName, "Menlo", "Monaco", "Helvetica"]
            if let font = options.compactMap({ $0 }).first(where: { $0 != current.info.font.familyName && families.contains($0) }) {
                family.selectItem(withTitle: font)
            }
        }
    }

    private static func metrics(_ face: GlyphFace) -> String {
        String(format: "%.1f pt  ·  %+.1f pt  ·  #%@", face.info.font.pointSize,
               face.info.customBaselineOffset, face.identifiers)
    }

    @objc private func updatePreview() {
        guard let item = family.selectedItem else { return }
        let rule = item.representedObject as? FontTable.LanguageRule
        // Ask for a regular family member. NSFont(name:) may choose the
        // lightest face (e.g. Hiragino Sans W0) for a family name.
        guard let font = NSFontManager.shared.font(withFamily: rule?.fontName ?? item.title, traits: [],
                                                  weight: 5, size: size.doubleValue) else { return }
        let info = PTYFontInfo(font: font)
        info.languageCode = rule?.script.coreTextLanguage
        info.customBaselineOffset = shift.doubleValue
        let table = FontTable(defaultFont: info, nonAsciiFont: nil, configString: nil)
        guard let face = GlyphFace(cell, table: table, sample: current.sample, sampleIndex: current.sampleIndex) else { return }
        trial.face = face
        let prefix = face.fallback.isEmpty ? "" : "→ "
        name.stringValue = prefix + face.displayName
        name.toolTip = "\(info.font.fontName) → \(face.displayName)"
        caption.stringValue = Self.metrics(face)
        sizeLabel.stringValue = String(format: NSLocalizedString("Size %.1f pt", comment: "Glyph comparison"), size.doubleValue)
        shiftLabel.stringValue = String(format: NSLocalizedString("Shift %+.1f pt", comment: "Glyph comparison"), shift.doubleValue)
        size.setAccessibilityLabel(sizeLabel.stringValue)
        shift.setAccessibilityLabel(shiftLabel.stringValue)
        report = [NSLocalizedString("Preview font", comment: "Glyph comparison") + "  " + item.title,
                  name.stringValue + "  " + caption.stringValue]
    }
}
