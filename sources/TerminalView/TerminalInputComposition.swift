import AppKit

/// AppKit supplies a UTF-16 selection. Both renderers need its position in terminal cells.
@objc(TerminalInputComposition)
final class TerminalInputComposition: NSObject {
    @objc let text: NSAttributedString
    private let selectedRange: NSRange
    private var cachedKey: LayoutKey?
    private var cachedLayout: TerminalCompositionLayout?

    private struct LayoutKey: Equatable {
        let column: Int32
        let width: Int32
        let ambiguousIsDouble: Bool
        let normalization: iTermUnicodeNormalization
        let unicodeVersion: Int
        let softAlternateScreen: Bool
    }

    @objc(initWithText:selectedRange:)
    init(text: NSAttributedString, selectedRange: NSRange) {
        self.text = text.copy() as! NSAttributedString
        self.selectedRange = selectedRange
    }

    @objc(layoutAtColumn:width:ambiguousIsDouble:normalization:unicodeVersion:softAlternateScreen:)
    func layout(atColumn column: Int32, width: Int32, ambiguousIsDouble: Bool,
                normalization: iTermUnicodeNormalization, unicodeVersion: Int,
                softAlternateScreen: Bool) -> TerminalCompositionLayout? {
        guard width > 0 else { return nil }
        let key = LayoutKey(column: min(max(0, column), width), width: width, ambiguousIsDouble: ambiguousIsDouble,
                            normalization: normalization, unicodeVersion: unicodeVersion, softAlternateScreen: softAlternateScreen)
        if key == cachedKey { return cachedLayout }
        var count: Int32 = 0
        var cursor = Int32(clamping: min(selectedRange.location, text.length))
        // StringToScreenChars takes a buffer of three cells per UTF-16 code unit.
        var buffer = [screen_char_t](repeating: screen_char_t(), count: max(1, text.length * 3))
        StringToScreenChars(text.string, &buffer, screen_char_t(), screen_char_t(), &count, ambiguousIsDouble,
                            &cursor, nil, normalization, unicodeVersion, softAlternateScreen, nil)
        let cells = ScreenCharArray(copyOfLine: buffer, length: count, continuation: screen_char_t())
        let layout = TerminalCompositionLayout(cells: cells, cursorIndex: cursor, column: key.column, width: width)
        cachedKey = key
        cachedLayout = layout
        return layout
    }
}

@objc(TerminalCompositionRow)
final class TerminalCompositionRow: NSObject {
    @objc let origin: VT100GridCoord
    @objc let cells: NSRange

    init(column: Int32, row: Int32, start: Int32, count: Int32) {
        origin = VT100GridCoordMake(column, row)
        cells = NSRange(location: Int(start), length: Int(count))
    }
}

/// Row coordinates are relative to the row where composition began. The cursor may sit just
/// beyond the last column when the marked text ends exactly at the right edge.
@objc(TerminalCompositionLayout)
final class TerminalCompositionLayout: NSObject {
    @objc let characters: ScreenCharArray
    @objc let rows: [TerminalCompositionRow]
    @objc let cursor: VT100GridCoord
    @objc let end: VT100GridCoord
    @objc let occupiedRows: Int32

    init(cells: ScreenCharArray, cursorIndex: Int32, column: Int32, width: Int32) {
        var runs = [TerminalCompositionRow]()
        var x = column
        var y: Int32 = 0
        var index: Int32 = 0
        var caret: VT100GridCoord?
        while index < cells.length {
            if x == width {
                x = 0
                y += 1
            }
            var count = min(width - x, cells.length - index)
            if width > 1 && index + count < cells.length {
                let next = cells.line[Int(index + count)]
                if ScreenCharIsDWC_RIGHT(next) || ScreenCharIsDWL_SPACER(next) {
                    count -= 1
                }
            }
            if count > 0 {
                runs.append(TerminalCompositionRow(column: x, row: y, start: index, count: count))
                if cursorIndex >= index && cursorIndex < index + count {
                    caret = VT100GridCoordMake(x + (cursorIndex - index), y)
                }
                x += count
                index += count
            }
            if index < cells.length {
                x = 0
                y += 1
            }
        }
        self.characters = cells
        self.rows = runs
        self.cursor = caret ?? VT100GridCoordMake(x, y)
        self.end = x == width ? VT100GridCoordMake(0, y + 1) : VT100GridCoordMake(x, y)
        self.occupiedRows = runs.last.map { $0.origin.y + 1 } ?? 0
    }
}
