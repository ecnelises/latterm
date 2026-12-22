import Foundation

/// One component of a query, compiled once and reused across scrollback
/// blocks. All ranges returned to the search cursor are in screen cells.
struct TerminalLineMatcher {
    enum Edge {
        case anywhere, suffix, entire, prefix
    }

    private let edge: Edge

    private enum Kind {
        case empty
        case literal(String, NSString.CompareOptions, DirectLiteral?)
        case regex(NSRegularExpression?)
    }

    private let kind: Kind
    private let backwards: Bool

    init(_ query: String, mode: iTermFindMode, backwards: Bool, edge: Edge = .anywhere) {
        self.edge = edge
        // At row boundaries, select a suffix or prefix before applying
        // the user's result limit, regardless of the cursor direction.
        let backwards = edge == .anywhere ? backwards : edge == .suffix
        self.backwards = backwards
        if query.isEmpty {
            kind = .empty
        } else if mode == .caseSensitiveRegex || mode == .caseInsensitiveRegex {
            let options: NSRegularExpression.Options = mode == .caseInsensitiveRegex ? .caseInsensitive : []
            // Compile the end constraint into the expression. Filtering
            // non-overlapping hits would miss the suffix “aa” in “aaa”.
            let suffix = edge == .suffix || edge == .entire
            let pattern = suffix ? "(?:\(query))\\z" : query
            kind = .regex(try? NSRegularExpression(pattern: pattern, options: options))
        } else {
            let fold = mode == .caseInsensitiveSubstring ||
                (mode == .smartCaseSensitivity && query.rangeOfCharacter(from: .uppercaseLetters) == nil)
            var options: NSString.CompareOptions = backwards ? .backwards : []
            if fold { options.formUnion([.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) }
            kind = .literal(query, options, DirectLiteral(query, folding: fold, backwards: backwards))
        }
    }

    func anchoredMatch(in cells: UnsafeBufferPointer<screen_char_t>) -> Range<Int>? {
        if case .empty = kind {
            guard edge != .entire || cells.isEmpty else { return nil }
            let column = edge == .suffix ? cells.count : 0
            return column..<column
        }
        guard let hit = matches(in: cells, skip: backwards ? cells.count : 0, firstOnly: true).first,
              edge == .suffix || hit.lowerBound == 0 else { return nil }
        if edge == .prefix || hit.upperBound == cells.count { return hit }
        // A double-width glyph occupies an extra column after its text.
        if hit.upperBound + 1 == cells.count, let last = cells.last,
           last.complexChar == 0, last.image == 0, last.code == DWC_RIGHT {
            return hit.lowerBound..<cells.count
        }
        return nil
    }

    func matches(in cells: UnsafeBufferPointer<screen_char_t>, skip: Int, firstOnly: Bool,
                 emptyMatches: Bool = false) -> [Range<Int>] {
        guard !cells.isEmpty else { return [] }
        switch kind {
        case .empty:
            guard emptyMatches, backwards || skip <= 0 else { return [] }
            let text = SearchText(cells)
            guard let span = text.cells(for: NSRange(location: 0, length: text.length)) else { return [] }
            return [span]
        case let .literal(_, _, literal?):
            if let matches = literal.matches(in: cells, skip: skip, firstOnly: firstOnly) {
                return matches
            }
        case .regex(nil):
            return []
        default:
            break
        }

        let text = SearchText(cells)
        guard text.length > 0 else { return [] }
        var found = [Range<Int>]()
        func record(_ range: NSRange) {
            guard let hit = text.cells(for: range) else { return }
            // Adjacent UTF-16 matches can belong to the same composed
            // cell. Preserve the longest visible extent exactly once.
            if let last = found.last, last.lowerBound == hit.lowerBound || last.upperBound == hit.upperBound {
                if hit.count > last.count { found[found.count - 1] = hit }
            } else {
                found.append(hit)
            }
        }

        var remaining = NSRange(location: 0, length: text.length)
        switch kind {
        case let .literal(query, flags, _):
            let line = text.string
            while remaining.length > 0 {
                let range = line.range(of: query, options: flags, range: remaining)
                guard range.location != NSNotFound, range.length > 0 else { break }
                record(range)
                if backwards {
                    remaining.length = range.location
                } else {
                    remaining.location = NSMaxRange(range)
                    remaining.length = text.length - remaining.location
                }
            }
        case let .regex(regex?):
            var flags: NSRegularExpression.MatchingOptions = .withTransparentBounds
            if edge == .prefix || edge == .entire { flags.insert(.anchored) }
            regex.enumerateMatches(in: text.string as String, options: flags, range: remaining) { match, _, _ in
                if let match { record(match.range) }
            }
            if backwards { found.reverse() }
        default:
            break
        }
        if backwards {
            found.removeAll { $0.lowerBound > skip }
        } else if skip > 0 {
            found.removeAll { $0.lowerBound < skip }
        }
        if firstOnly && found.count > 1 { found.removeSubrange(1...) }
        return found
    }
}

/// Scan in query order so backward matches prefer the rightmost
/// occurrence. The prefix table bounds work on repetitive log lines.
private struct DirectLiteral {
    let units: [UInt16]
    let fallback: [Int]
    let folding: Bool
    let backwards: Bool

    @inline(__always)
    private static func fold(_ unit: UInt16) -> UInt16 {
        (65...90).contains(unit) ? unit + 32 : unit
    }

    // Both sides must consist entirely of scalars that cannot require
    // case, diacritic, width or normalization work beyond ASCII folding.
    // Combining marks, compatibility ideographs and Hangul Jamo all go
    // through Foundation, even when only one side contains them.
    @inline(__always)
    private static func simple(_ unit: UInt16) -> Bool {
        (32...126).contains(unit) || (0x3400...0x4dbf).contains(unit) ||
        (0x4e00...0x9fff).contains(unit) || (0xac00...0xd7a3).contains(unit)
    }

    init?(_ text: String, folding: Bool, backwards: Bool) {
        guard text.utf16.allSatisfy(Self.simple) else { return nil }
        self.folding = folding
        self.backwards = backwards
        var units = text.utf16.map { folding ? Self.fold($0) : $0 }
        if backwards { units.reverse() }
        self.units = units
        var table = [Int](repeating: 0, count: units.count)
        var matched = 0
        for i in 1..<units.count {
            while matched > 0 && units[matched] != units[i] { matched = table[matched - 1] }
            if units[matched] == units[i] { matched += 1 }
            table[i] = matched
        }
        fallback = table
    }

    func matches(in cells: UnsafeBufferPointer<screen_char_t>, skip: Int, firstOnly: Bool) -> [Range<Int>]? {
        var hasWide = false
        for cell in cells {
            guard cell.complexChar == 0, cell.image == 0 else { return nil }
            if Self.simple(cell.code) { continue }
            guard cell.code == DWC_RIGHT else { return nil }
            hasWide = true
        }
        guard cells.count >= units.count else { return [] }
        var found = [Range<Int>]()
        var matched = 0
        for i in cells.indices {
            let position = backwards ? cells.count - 1 - i : i
            let code = cells[position].code
            if code == DWC_RIGHT { continue }
            let unit = folding ? Self.fold(code) : code
            while matched > 0 && unit != units[matched] { matched = fallback[matched - 1] }
            if unit == units[matched] { matched += 1 }
            guard matched == units.count else { continue }
            matched = 0
            // Only revisit matched cells when column widths differ.
            // Matches never overlap, so this work stays linear.
            let step = backwards ? 1 : -1
            var other = position
            if hasWide {
                for _ in 1..<units.count {
                    repeat { other += step } while cells[other].code == DWC_RIGHT
                }
            } else {
                other += step * (units.count - 1)
            }
            let start = backwards ? position : other
            if backwards ? start <= skip : start >= skip {
                found.append(start..<((backwards ? other : position) + 1))
                if firstOnly { break }
            }
        }
        return found
    }
}

/// The common path has a one-to-one UTF-16 mapping. Materialize column
/// numbers only for rows with combined characters, images or filler cells.
private struct SearchText {
    let string: NSString
    let length: Int
    private let columns: [Int32]

    init(_ cells: UnsafeBufferPointer<screen_char_t>) {
        var interiorEnd = cells.count
        while interiorEnd > 0 {
            let cell = cells[interiorEnd - 1]
            if cell.code != 0 || cell.complexChar != 0 || cell.image != 0 { break }
            interiorEnd -= 1
        }

        let plain: NSString? = withUnsafeTemporaryAllocation(of: UInt16.self, capacity: cells.count) { units in
            for i in cells.indices {
                let cell = cells[i]
                guard cell.image == 0, cell.complexChar == 0, !Self.filler(cell.code) else { return nil }
                units[i] = i < interiorEnd && cell.code == 0 ? 32 : cell.code
            }
            return NSString(characters: units.baseAddress!, length: units.count)
        }
        if let plain {
            string = plain
            length = cells.count
            columns = []
            return
        }

        var units = [UInt16]()
        units.reserveCapacity(cells.count)
        var columns = [Int32]()
        columns.reserveCapacity(cells.count)
        withUnsafeTemporaryAllocation(of: UInt16.self, capacity: Int(kMaxParts)) { expansion in
            for i in cells.indices {
                let cell = cells[i]
                if cell.image != 0 { continue }
                if cell.complexChar == 0 {
                    if Self.filler(cell.code) { continue }
                    units.append(i < interiorEnd && cell.code == 0 ? 32 : cell.code)
                    columns.append(Int32(i))
                } else {
                    let count = ExpandScreenChar(cells.baseAddress!.advanced(by: i), expansion.baseAddress!)
                    for part in 0..<Int(count) {
                        units.append(expansion[part])
                        columns.append(Int32(i))
                    }
                }
            }
        }
        string = NSString(characters: units, length: units.count)
        length = units.count
        self.columns = columns
    }

    private static func filler(_ code: UInt16) -> Bool {
        code >= ITERM2_PRIVATE_BEGIN && code <= ITERM2_PRIVATE_END
    }

    func cells(for range: NSRange) -> Range<Int>? {
        guard range.length > 0, range.location < length, range.length <= length - range.location else { return nil }
        let end = NSMaxRange(range)
        if columns.isEmpty { return range.location..<end }
        return Int(columns[range.location])..<(Int(columns[end - 1]) + 1)
    }
}
