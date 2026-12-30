import Cocoa
import CoreText

// Capture just the cell under the pointer. A menu may outlive the row in
// scrollback, and a context click can smart-select much more than one cell.
@MainActor
struct GlyphCell {
    let text: String
    let scalar: Unicode.Scalar
    let rect: NSRect
    let columns: Int
    let doubleWidthLine: Bool
    let scale: CGFloat
    let colors: (foreground: NSColor, background: NSColor)
    let palette: [NSColor]
    let colorSources: (foreground: ColorSource, background: ColorSource)

    enum ColorSource: Equatable {
        case indexed(UInt32)
        case rgb(UInt32, UInt32, UInt32)
        case semantic(UInt32)
        case dual

        init(_ mode: UInt32, _ red: UInt32, _ green: UInt32, _ blue: UInt32) {
            switch mode {
            case ColorModeNormal.rawValue: self = .indexed(red)
            case ColorMode24bit.rawValue: self = .rgb(red, green, blue)
            case ColorModeExternal.rawValue: self = .dual
            default: self = .semantic(red)
            }
        }

        var title: String {
            switch self {
            case .indexed(let index):
                if index < 16 { return "ANSI \(index)" }
                return String(format: NSLocalizedString("Index %u", comment: "256-color palette"), index)
            case .rgb(let r, let g, let b): return String(format: "RGB #%02X%02X%02X", r, g, b)
            case .dual: return NSLocalizedString("Dual mode", comment: "Cell color")
            case .semantic(let code):
                switch Int32(code) {
                case ALTSEM_REVERSED_DEFAULT: return NSLocalizedString("Reversed", comment: "Cell color")
                case ALTSEM_SELECTED: return NSLocalizedString("Selection", comment: "")
                case ALTSEM_CURSOR: return NSLocalizedString("Cursor", comment: "")
                case ALTSEM_SYSTEM_MESSAGE: return NSLocalizedString("System", comment: "")
                default: return NSLocalizedString("Default", comment: "")
                }
            }
        }
    }

    let table: FontTable
    let bold, italic, useBoldFont, useItalicFont, ligatures, nativePowerline: Bool
    private var symbols: (bytes: [UInt8], index: Int)?

    init?(at point: NSPoint, in view: PTYTextView, forContextMenu: Bool = false) {
        guard view.visibleRect.contains(point), view.charWidth > 0, view.lineHeight > 0,
              let source = view.dataSource, let table = view.fontTable, let map = view.colorMap,
              view.delegate?.textViewPasswordInput() != true else { return nil }

        // Selection deliberately biases X towards the next column. Inspection
        // must instead hit the whole cell, including its very last pixel.
        let margin = CGFloat(iTermPreferences.sideMargins())
        let offset = view.adjustedDocumentVisibleRect().minY - (view.enclosingScrollView?.documentVisibleRect.minY ?? 0)
        let visualX = Int32(floor((point.x - margin) / view.charWidth))
        let y = Int32(floor((point.y + offset) / view.lineHeight))
        guard visualX >= 0, visualX < source.width(), y >= 0, y < source.numberOfLines() else { return nil }
        let bidi = iTermPreferences.bidiEnabled() ? source.bidiInfo(forLine: y) : nil
        let row = source.screenCharArray(forLine: y)
        var x = Int(BidiDisplayInfoObjc.logicalColumn(forVisualColumn: visualX, info: bidi))
        guard x >= 0, x < row.length else { return nil }
        func continuation(_ i: Int) -> Bool {
            ScreenCharIsDWC_RIGHT(row.line[i]) || ScreenCharIsDWL_SPACER(row.line[i])
        }
        while x > 0 && continuation(x) { x -= 1 }
        var c = row.line[x]
        guard c.image == 0, c.virtualPlaceholder == 0, c.invisible == 0, c.complexChar != 0 || c.code >= 0x20,
              let text = ScreenCharToStr(&c), let scalar = text.unicodeScalars.first else { return nil }
        var end = x + 1
        while end < row.length && continuation(end) { end += 1 }
        let span = BidiDisplayInfoObjc.visualColumnSpan(forLogicalStartX: Int32(x), endX: Int32(end), info: bidi)
        self.text = text
        self.scalar = scalar
        columns = end - x
        doubleWidthLine = x + 1 < end && ScreenCharIsDWL_SPACER(row.line[x + 1])
        rect = NSRect(x: margin + CGFloat(span.location) * view.charWidth, y: CGFloat(y) * view.lineHeight - offset,
                      width: CGFloat(span.length) * view.charWidth, height: view.lineHeight)
        scale = view.window?.backingScaleFactor ?? 1
        let attributes: iTermExternalAttributeIndexReading? = row.eaIndex
        colorSources = (ColorSource(c.foregroundColorMode, c.foregroundColor, c.fgGreen, c.fgBlue),
                        ColorSource(c.backgroundColorMode, c.backgroundColor, c.bgGreen, c.bgBlue))
        colors = map.cellColors(c, externalAttributes: attributes?[x],
                                useCustomBoldColor: view.useCustomBoldColor, brightenBold: view.brightenBold)
        // Freeze the palette with the menu target, even if OSC 4 later changes it.
        palette = forContextMenu ? (0..<16).compactMap { map.color(forKey: kColorMap8bitBase + Int32($0)) } : []
        self.table = table
        bold = c.bold != 0
        italic = c.italic != 0
        useBoldFont = view.useBoldFont
        useItalicFont = view.useItalicFont
        let ascii = c.complexChar == 0 && scalar.isASCII
        ligatures = ascii ? (view.asciiLigatures || table.anyASCIIDefaultLigatures)
                          : (view.nonAsciiLigatures || table.anyNonASCIIDefaultLigatures)
        nativePowerline = view.useNativePowerlineGlyphs

        // Only capture a small, uniformly styled punctuation run for a
        // context click. Never collect surrounding words, even for previews.
        guard forContextMenu, ascii, ligatures, bidi == nil, columns == 1 else { return }
        let cursorRow = source.numberOfScrollbackLines() + source.cursorY() - 1
        let cursor = y == cursorRow && view.drawingHelper.cursorIsSolidRectangle ? Int(source.cursorX() - 1) : -1
        func matches(_ index: Int) -> Bool {
            guard index >= 0, index < row.length, index != cursor else { return false }
            let other = row.line[index]
            return other.complexChar == 0 && other.code < 128 &&
                "!#$%&*+-./:<=>?@^|~".utf8.contains(UInt8(other.code)) &&
                ScreenCharacterAttributesEqual(c, other) && attributes?[index] == attributes?[x] &&
                table.origin(for: UTF32Char(other.code)) == .primary
        }
        guard matches(x) else { return }
        var start = x
        while start > x - 3 && matches(start - 1) { start -= 1 }
        while end < x + 4 && matches(end) { end += 1 }
        if end - start > 1 {
            symbols = ((start..<end).map { UInt8(row.line[$0].code) }, x - start)
        }
    }

    var codePoints: String {
        text.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
    }

    func matchesHover(_ other: GlyphCell) -> Bool {
        rect == other.rect && scale == other.scale && table === other.table &&
            text.utf8.elementsEqual(other.text.utf8) && doubleWidthLine == other.doubleWidthLine &&
            colorSources == other.colorSources && colors == other.colors && bold == other.bold && italic == other.italic &&
            useBoldFont == other.useBoldFont && useItalicFont == other.useItalicFont &&
            nativePowerline == other.nativePowerline
    }

    // A programming font can emit a spacer glyph for each extra cell, so
    // glyph count alone cannot identify a ligature. A boundary belongs to
    // the sample when splitting there changes the shaped glyph sequence.
    func operatorSample() -> GlyphFace? {
        guard let (bytes, index) = symbols else { return nil }
        func shape(_ range: Range<Int>) -> GlyphFace? {
            GlyphFace(self, sample: String(decoding: bytes[range], as: UTF8.self), sampleIndex: index - range.lowerBound)
        }
        guard let whole = shape(bytes.indices), whole.info.ligatureLevel > 0,
              whole.fonts == [whole.info.font.fontName] else { return nil }
        func joined(at boundary: Int) -> Bool {
            guard let left = shape(0..<boundary), let right = shape(boundary..<bytes.count) else { return false }
            return left.glyphs + right.glyphs != whole.glyphs
        }
        var start = index
        var end = index + 1
        while start > 0 && joined(at: start) { start -= 1 }
        while end < bytes.count && joined(at: end) { end += 1 }
        guard end - start > 1 else { return nil }
        return start == 0 && end == bytes.count ? whole : shape(start..<end)
    }
}

// Shape only when the inspector opens. Use Core Text for the isolated
// cluster and, separately, for any short operator sample.
@MainActor
struct GlyphFace {
    let info: PTYFontInfo
    let remapped: UTF32Char
    let origin: FontTable.Origin
    let line: CTLine
    let fonts: [String]
    let glyphs: [CGGlyph]
    let syntheticBold, syntheticItalic: Bool
    let sample: String?
    let sampleIndex: Int

    init?(_ cell: GlyphCell, table override: FontTable? = nil, sample: String? = nil, sampleIndex: Int = 0) {
        let table = override ?? cell.table
        let paths = iTermBoxDrawingBezierCurveFactory.boxDrawingCharactersWithBezierPaths(includingPowerline: cell.nativePowerline)
        guard paths?.contains(cell.scalar) != true else { return nil }
        var bold = ObjCBool(cell.bold)
        var italic = ObjCBool(cell.italic)
        var replacement: UTF32Char = 0
        info = table.fontForCharacter(cell.scalar.value, useBoldFont: cell.useBoldFont,
                                      useItalicFont: cell.useItalicFont, renderBold: &bold,
                                      renderItalic: &italic, remapped: &replacement)
        syntheticBold = bold.boolValue
        syntheticItalic = italic.boolValue
        origin = table.origin(for: cell.scalar.value)
        remapped = replacement
        self.sample = sample
        self.sampleIndex = sampleIndex
        var text = sample ?? cell.text
        if replacement != 0, let scalar = Unicode.Scalar(replacement) {
            text = String(scalar) + String(text.unicodeScalars.dropFirst())
        }
        let level = sample == nil ? 0 : info.ligatureLevel
        var attributes: [NSAttributedString.Key: Any] = [.font: info.font, .ligature: level,
                                                         .foregroundColor: cell.colors.foreground]
        if let language = info.languageCode {
            attributes[NSAttributedString.Key(kCTLanguageAttributeName as String)] = language
        }
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var names = [String]()
        var ids = [CGGlyph]()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            if let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as? NSFont,
               !names.contains(font.fontName) {
                names.append(font.fontName)
            }
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var buffer = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &buffer)
            ids += buffer
        }
        fonts = names
        glyphs = ids
    }
}

// The hover panel never becomes key or consumes events. Only an explicit
// context menu action opens an interactive popover.
@MainActor
@objc(LattermGlyphInspector)
final class GlyphInspector: NSObject {
    @objc static let shared = GlyphInspector()
    private static let modifiers: NSEvent.ModifierFlags = [.control, .option, .command]
    private weak var owner: PTYTextView?
    private var hoverCell: GlyphCell?
    private var showingColors = false
    private var panel: NSPanel?
    private var monitor: Any?
    private(set) weak var popover: NSPopover?

    private final class Target {
        weak var view: PTYTextView?
        let cell: GlyphCell

        init(view: PTYTextView, cell: GlyphCell) {
            self.view = view
            self.cell = cell
        }
    }

    @objc(menuItemForEvent:inView:)
    func menuItem(for event: NSEvent, in view: NSView) -> NSMenuItem? {
        guard let view = view as? PTYTextView,
              let cell = GlyphCell(at: view.convert(event.locationInWindow, from: nil), in: view,
                                   forContextMenu: true) else { return nil }
        let item = NSMenuItem(title: NSLocalizedString("Inspect Glyph", comment: "Terminal context menu"),
                              action: #selector(inspectGlyph(_:)), keyEquivalent: "")
        item.target = self
        item.toolTip = NSLocalizedString("Hold ⌃⌥⌘ to inspect", comment: "Glyph inspector")
        item.representedObject = Target(view: view, cell: cell)
        return item
    }

    @objc private func inspectGlyph(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? Target, let view = target.view, view.window != nil,
              view.delegate?.textViewPasswordInput() != true else { return }
        dismiss()
        popover?.close()
        let controller = NSViewController()
        controller.view = GlyphInspectorView(cell: target.cell, interactive: true)
        let inspector = NSPopover()
        inspector.behavior = .transient
        inspector.contentViewController = controller
        inspector.show(relativeTo: target.cell.rect, of: view, preferredEdge: .maxY)
        popover = inspector
    }

    private static func wantsHover(_ event: NSEvent) -> Bool {
        event.modifierFlags.contains(modifiers)
    }

    @objc(updateWithEvent:inView:)
    func update(with event: NSEvent, in view: PTYTextView) {
        guard Self.wantsHover(event), let window = view.window,
              !view.isHiddenOrHasHiddenAncestor, NSEvent.pressedMouseButtons == 0,
              popover?.isShown != true, view.delegate?.textViewPasswordInput() != true else {
            hide(in: view)
            return
        }
        let location = event.type == .flagsChanged ? window.mouseLocationOutsideOfEventStream : event.locationInWindow
        let point = view.convert(location, from: nil)
        let colors = event.modifierFlags.contains(.shift)
        if showingColors != colors {
            showingColors = colors
            hoverCell = nil
        }
        if view === owner, hoverCell?.rect.contains(point) == true { return }
        show(at: point, in: view)
    }

    private func show(at point: NSPoint, in view: PTYTextView) {
        guard let window = view.window, let screen = window.screen, !view.isHiddenOrHasHiddenAncestor,
              let cell = GlyphCell(at: point, in: view) else {
            hide(in: view)
            return
        }
        if owner === view, hoverCell?.matchesHover(cell) == true { return }
        if owner !== view {
            dismiss()
            owner = view
            view.glyphHoverRefresh = { [weak self] in
                guard let self, let view = self.owner, let window = view.window else { return }
                self.show(at: view.convert(window.mouseLocationOutsideOfEventStream, from: nil), in: view)
            }
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.ignoresMouseEvents = true
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.appearance = view.effectiveAppearance
            self.panel = panel
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
                                                   name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown,
                                                                  .rightMouseDown, .otherMouseDown, .scrollWheel]) { [weak self] event in
                if event.type != .flagsChanged || !Self.wantsHover(event) { self?.dismiss() }
                return event
            }
        }
        guard let panel else { return }
        hoverCell = cell
        let content = GlyphInspectorView(cell: cell, interactive: false, showColors: showingColors)
        let anchor = window.convertToScreen(view.convert(cell.rect, to: nil))
        let bounds = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let size = content.frame.size
        var x = anchor.maxX + 10
        var y = anchor.minY - 10 - size.height
        if x + size.width > bounds.maxX { x = anchor.minX - 10 - size.width }
        if y < bounds.minY { y = anchor.maxY + 10 }
        let origin = NSPoint(x: max(bounds.minX, min(x, bounds.maxX - size.width)),
                             y: max(bounds.minY, min(y, bounds.maxY - size.height)))
        panel.setFrame(NSRect(origin: origin, size: size), display: false)
        panel.contentView = content
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    @objc(hideInView:)
    func hide(in view: PTYTextView) {
        if owner === view { dismiss() }
    }

    @objc private func windowResignedKey(_ notification: Notification) {
        dismiss()
    }

    private func dismiss() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let panel {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: panel.parent)
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.panel = nil
        }
        owner?.glyphHoverRefresh = nil
        owner = nil
        hoverCell = nil
    }
}
