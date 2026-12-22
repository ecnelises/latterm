import Foundation

/// The parser can preconvert text ahead of execution. It owns a separate
/// stack with the same selective restore rules as the live terminal.
@objc final class TerminalRenditionStack: NSObject {
    private static let limit = 10
    private static let all: [Int32] = [1, 2, 3, 4, 5, 7, 8, 9, 21, 30, 31]

    private struct Entry {
        let saved: VT100GraphicRendition
        let elements: [Int32]

        func restore(into r: inout VT100GraphicRendition) {
            for element in elements {
                switch element {
                case 1: r.bold = saved.bold
                case 2: r.faint = saved.faint
                case 3: r.italic = saved.italic
                case 4, 21:
                    // A request for double underline alone does not restore
                    // other underline styles.
                    if element == 21 && saved.underline.boolValue && saved.underlineStyle != .double {
                        continue
                    }
                    r.underline = saved.underline
                    r.underlineStyle = saved.underlineStyle
                    r.hasUnderlineColor = saved.hasUnderlineColor
                    r.underlineColor = saved.underlineColor
                case 5: r.blink = saved.blink
                case 7: r.reversed = saved.reversed
                case 8: r.invisible = saved.invisible
                case 9: r.strikethrough = saved.strikethrough
                // These are XTPUSHSGR selectors, distinct from SGR palette indices.
                case 30:
                    r.foreground = saved.foreground
                    r.fgDarkColorMode = saved.fgDarkColorMode
                case 31:
                    r.background = saved.background
                    r.bgDarkColorMode = saved.bgDarkColorMode
                default: break
                }
            }
        }
    }

    private var entries: [Entry] = []

    @objc func reset() {
        entries.removeAll(keepingCapacity: true)
    }

    @objc func replace(with other: TerminalRenditionStack) {
        entries = other.entries
    }

    @objc(push:parameters:)
    @discardableResult
    func push(_ rendition: VT100GraphicRendition, parameters: UnsafePointer<CSIParam>) -> Bool {
        let count = parameters.pointee.count
        guard entries.count < Self.limit, (0...VT100CSIPARAM_MAX).contains(count) else { return false }
        let elements = count == 0 ? Self.all : (0..<count).map { iTermParserCSIParameterAtIndex(parameters, $0) }
        entries.append(Entry(saved: rendition, elements: elements))
        return true
    }

    @objc(popInto:)
    @discardableResult
    func pop(into rendition: UnsafeMutablePointer<VT100GraphicRendition>) -> Bool {
        guard let entry = entries.popLast() else { return false }
        entry.restore(into: &rendition.pointee)
        return true
    }

    @objc var archive: [[String: Any]] {
        entries.map { ["state": $0.saved.savedAttributes, "elements": $0.elements] }
    }

    @objc(restoreFromArchive:)
    func restore(from archive: Any?) {
        reset()
        guard let array = archive as? NSArray else { return }
        for index in 0..<min(array.count, Self.limit) {
            guard let frame = array[index] as? NSDictionary,
                  let state = frame["state"] as? NSDictionary,
                  let raw = frame["elements"] as? NSArray, raw.count <= Int(VT100CSIPARAM_MAX),
                  let elements = raw as? [NSNumber] else { break }
            entries.append(Entry(saved: VT100GraphicRendition(savedAttributes: state),
                                 elements: elements.map(\.int32Value)))
        }
    }
}
