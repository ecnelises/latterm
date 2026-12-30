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

@MainActor
final class GlyphInspectorView: NSView {
    private let cell: GlyphCell
    private let face: GlyphFace?
    private let sample: GlyphFace?
    private let interactive: Bool
    private var report: [String] = []
    private var colorY: CGFloat = 0
    private var comparison: GlyphComparisonView?
    private var bodyViews = [NSView]()
    private var copyButton: NSButton?
    private let copyTitle = NSLocalizedString("Copy Details", comment: "Glyph inspector")
    private let compareTitle = NSLocalizedString("Compare Fonts", comment: "Glyph inspector")
    var details: String { (report + (comparison?.report ?? [])).joined(separator: "\n") }
    override var isFlipped: Bool { true }

    init(cell: GlyphCell, interactive: Bool) {
        self.cell = cell
        self.face = GlyphFace(cell)
        self.sample = interactive ? cell.operatorSample() : nil
        self.interactive = interactive
        let size = interactive ? NSSize(width: 364, height: 300) : NSSize(width: 272, height: 86)
        super.init(frame: NSRect(origin: .zero, size: size))
        autoresizesSubviews = false
        report = [cell.text, cell.codePoints]
        if interactive {
            addDetails()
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
        colorY = y
        let title = NSLocalizedString("Text / fill", comment: "Glyph inspector")
        let fg = cell.colors.foreground.srgbHexString().uppercased()
        let bg = cell.colors.background.srgbHexString().uppercased()
        label(title, x: 15, y: y, width: 106, secondary: true)
        label(fg, x: 142, y: y, width: 80, font: mono)
        label(bg, x: 241, y: y, width: 80, font: mono)
        report.append("\(title) (sRGB)  \(fg) / \(bg)")
        bodyViews = subviews
        y += 32
        let hint = NSLocalizedString("Hold ⌃⌥⌘ to inspect", comment: "Glyph inspector")
        if face != nil {
            let compare = NSButton(title: compareTitle, target: self, action: #selector(toggleComparison(_:)))
            compare.sizeToFit()
            compare.setFrameOrigin(NSPoint(x: 9, y: y - 3))
            addSubview(compare)
        }
        let button = NSButton(title: copyTitle, target: self, action: #selector(copyDetails(_:)))
        button.sizeToFit()
        button.setFrameOrigin(NSPoint(x: bounds.width - button.frame.width - 9, y: y - 3))
        addSubview(button)
        copyButton = button
        let hintLabel = NSTextField(labelWithString: hint)
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.sizeToFit()
        hintLabel.setFrameOrigin(NSPoint(x: bounds.midX - hintLabel.frame.width / 2, y: y + 5))
        addSubview(hintLabel)
        setFrameSize(NSSize(width: bounds.width, height: y + 37))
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
        copyButton?.title = copyTitle
        bodyViews.forEach { $0.isHidden = comparison != nil }
        needsDisplay = true
    }

    @objc private func copyDetails(_ sender: NSButton) {
        writeDetails(to: .general)
        sender.title = NSLocalizedString("Copied", comment: "Glyph inspector")
    }

    func writeDetails(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(details, forType: .string)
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
        guard interactive, comparison == nil else { return }
        NSColor.separatorColor.setFill()
        NSRect(x: 15, y: 102, width: bounds.width - 30, height: 1).fill()
        for (x, color) in [(125, cell.colors.foreground), (224, cell.colors.background)] {
            let rect = NSRect(x: CGFloat(x), y: colorY + 2, width: 12, height: 12)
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
