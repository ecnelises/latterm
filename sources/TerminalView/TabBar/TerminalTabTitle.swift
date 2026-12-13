import AppKit

/// Tab, window and split titles share the same small markup vocabulary.
/// Never hand terminal-provided text to a web or document importer.
@objc final class TerminalTitleFormatting: NSObject {
    private static let tags = try! NSRegularExpression(pattern: "</?[biu]>", options: .caseInsensitive)
    static let limit = 256

    @objc(renderTitle:attributes:)
    static func render(_ title: String, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        guard title.contains("<b>") || title.contains("<i>") || title.contains("<u>") else {
            return NSAttributedString(string: title, attributes: attributes)
        }

        let text = title as NSString
        let result = NSMutableAttributedString()
        let font = attributes[.font] as? NSFont ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        var traits: NSFontDescriptor.SymbolicTraits = []
        var underline = false
        var cursor = 0

        func append(until end: Int) {
            guard cursor < end else { return }
            let part = text.substring(with: NSRange(location: cursor, length: end - cursor))
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&amp;", with: "&")
            var style = attributes
            if !traits.isEmpty {
                let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
                style[.font] = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
            }
            if underline { style[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: part, attributes: style))
        }

        tags.enumerateMatches(in: title, range: NSRange(location: 0, length: text.length)) { match, _, _ in
            guard let range = match?.range else { return }
            append(until: range.location)
            cursor = NSMaxRange(range)
            switch text.substring(with: range) {
            case "<b>": traits.insert(.bold)
            case "</b>": traits.remove(.bold)
            case "<i>": traits.insert(.italic)
            case "</i>": traits.remove(.italic)
            case "<u>": underline = true
            case "</u>": underline = false
            default: break
            }
        }
        append(until: text.length)
        return result
    }

    @objc(applyPUAFonts:provider:fontSize:)
    static func applyPUAFonts(_ text: NSAttributedString, provider: PSMPUAFontProvider?,
                              fontSize: CGFloat) -> NSAttributedString {
        guard let provider else { return text }
        var result: NSMutableAttributedString?
        var offset = 0
        for scalar in text.string.unicodeScalars {
            guard offset < limit else { break }
            let length = scalar.utf16.count
            defer { offset += length }
            guard scalar.properties.generalCategory == .privateUse,
                  let font = provider.font(forPUACodePoint: scalar.value),
                  let scaled = NSFont(descriptor: font.fontDescriptor, size: fontSize) else { continue }
            if result == nil { result = NSMutableAttributedString(attributedString: text) }
            result?.addAttribute(.font, value: scaled, range: NSRange(location: offset, length: length))
        }
        return result ?? text
    }
}

@objcMembers final class PSMCachedTitleInputs: NSObject {
    let title: String
    let truncationStyle: NSLineBreakMode
    let color: NSColor
    let graphic: NSImage?
    let orientation: PSMTabBarOrientation
    let fontSize: CGFloat
    let parseHTML: Bool
    private let usesProvider: Bool
    private(set) weak var puaFontProvider: PSMPUAFontProvider?

    init(title: String, truncationStyle: NSLineBreakMode, color: NSColor, graphic: NSImage?,
         orientation: PSMTabBarOrientation, fontSize: CGFloat, parseHTML: Bool,
         puaFontProvider: PSMPUAFontProvider?) {
        // Keep the existing UTF-16 budget, backing up to a whole character before the ellipsis.
        let text = title as NSString
        let limit = TerminalTitleFormatting.limit
        if text.length >= limit {
            let boundary = text.rangeOfComposedCharacterSequence(at: limit - 1).location
            self.title = text.substring(to: boundary) + "…"
        } else {
            self.title = title
        }
        self.truncationStyle = truncationStyle
        self.color = color
        self.graphic = graphic
        self.orientation = orientation
        self.fontSize = fontSize
        self.parseHTML = parseHTML
        usesProvider = puaFontProvider != nil
        self.puaFontProvider = puaFontProvider
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? PSMCachedTitleInputs else { return false }
        return title.utf8.elementsEqual(other.title.utf8) && truncationStyle == other.truncationStyle &&
            color == other.color && graphic == other.graphic && orientation == other.orientation &&
            fontSize == other.fontSize && parseHTML == other.parseHTML &&
            usesProvider == other.usesProvider && puaFontProvider === other.puaFontProvider
    }

    override var hash: Int { title.hashValue }
}

@objcMembers final class PSMCachedTitle: NSObject {
    let inputs: PSMCachedTitleInputs
    private lazy var text = render(alignment: inputs.orientation == .horizontalOrientation ? .center : .left)
    private lazy var leftAligned: NSAttributedString = {
        guard inputs.orientation == .horizontalOrientation, text.length > 0 else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        result.addAttribute(.paragraphStyle, value: paragraph(.left), range: NSRange(location: 0, length: text.length))
        return result
    }()
    // Markup has already been removed and fallback fonts assigned. A pinned
    // tab must keep all of the first character’s runs, even for joined emoji.
    private(set) lazy var pinnedTitle: NSAttributedString = {
        guard leftAligned.length > 0 else { return leftAligned }
        let first = (leftAligned.string as NSString).rangeOfComposedCharacterSequence(at: 0)
        return leftAligned.attributedSubstring(from: first)
    }()

    private(set) lazy var size = text.size()
    var isEmpty: Bool { text.length == 0 }

    @objc(initWith:)
    init(_ inputs: PSMCachedTitleInputs) {
        self.inputs = inputs
    }

    private func paragraph(_ alignment: NSTextAlignment) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = inputs.truncationStyle
        style.alignment = alignment
        return style
    }

    private func render(alignment: NSTextAlignment) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: inputs.fontSize),
            .foregroundColor: inputs.color,
            .paragraphStyle: paragraph(alignment)
        ]
        let result = inputs.parseHTML
            ? TerminalTitleFormatting.render(inputs.title, attributes: attributes)
            : NSAttributedString(string: inputs.title, attributes: attributes)
        return TerminalTitleFormatting.applyPUAFonts(result, provider: inputs.puaFontProvider, fontSize: inputs.fontSize)
    }

    @objc(boundingRectWithSize:)
    func boundingRect(with size: NSSize) -> NSRect {
        text.boundingRect(with: size, options: [])
    }

    func attributedStringForcingLeftAlignment(_ forceLeft: Bool, truncatedForWidth width: CGFloat) -> NSAttributedString {
        let value = forceLeft ? leftAligned : text
        // AppKit can overlap text with a leading attachment in a narrow cell.
        if value.length > 0, let attachment = value.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment,
           let image = attachment.image, image.size.width * 2 > width {
            return value.attributedSubstring(from: NSRange(location: 0, length: 1))
        }
        return value
    }
}

/// Keep the last two renderings per label so selection changes can reuse both.
@objc final class TerminalTabTitleCache: NSObject {
    private var current: PSMCachedTitle?
    private var previous: PSMCachedTitle?

    @objc(titleForInputs:)
    func title(for inputs: PSMCachedTitleInputs?) -> PSMCachedTitle? {
        guard let inputs else { return nil }
        if current?.inputs == inputs { return current }
        let next = previous?.inputs == inputs ? previous : PSMCachedTitle(inputs)
        previous = current
        current = next
        return next
    }
}

extension TerminalTitleFormatting {
    @objc(truncationForCells:ignoringTrailingParentheses:)
    static func truncation(for cells: [PSMTabBarCell], ignoringTrailingParentheses: Bool) -> NSLineBreakMode {
        guard cells.count > 1 else { return .byTruncatingTail }
        return truncation(forTitles: cells.lazy.map { $0.title }, ignoringTrailingParentheses: ignoringTrailingParentheses)
    }

    /// Keep the end that distinguishes more tabs. Sample five UTF-16 units as
    /// before, extending each range to avoid comparing partial graphemes.
    static func truncation(forTitles titles: some Sequence<String>, ignoringTrailingParentheses: Bool) -> NSLineBreakMode {
        let span = 5
        var prefixes = Set<String>()
        var suffixes = Set<String>()
        var plainSuffixes = Set<String>()
        for title in titles {
            let text = title as NSString
            guard text.length >= span else { continue }

            func sample(at offset: Int) -> String {
                let range = NSRange(location: offset, length: min(span, text.length - offset))
                return text.substring(with: text.rangeOfComposedCharacterSequences(for: range))
            }

            // Ignore independently animated status glyphs. If the whole title
            // is decoration, its original prefix is still useful.
            let start = title.firstIndex { !$0.isWhitespace && !$0.isSymbol && !$0.isPunctuation }
            prefixes.insert(sample(at: start?.utf16Offset(in: title) ?? 0))
            suffixes.insert(sample(at: text.length - span))
            if ignoringTrailingParentheses, title.hasSuffix(")") {
                let open = text.range(of: " (", options: .backwards).location
                if open != NSNotFound, open > span {
                    plainSuffixes.insert(sample(at: open - span))
                }
            }
        }
        return prefixes.count < max(suffixes.count, plainSuffixes.count) ? .byTruncatingHead : .byTruncatingTail
    }
}
