import Foundation

extension CommandOutputModel {
    /// Keep the source row numbers and diagnostic metadata. Only inserted
    /// lines refer to files in the current output. Never reparse a diff prefix.
    static func changes(from old: [Line], to new: [Line], source: Source) -> CommandOutputModel? {
        // Unicode line separators can produce more logical lines than grid rows.
        guard old.count <= 10_000, new.count <= 10_000 else { return nil }

        // Intern exact UTF-8 bytes once, including whitespace and normalization.
        // Discard impossible matches before the edit-distance search. In particular,
        // two completely unrelated logs take linear time instead of quadratic time.
        var ids = [Data: Int]()
        func identifier(_ line: Line) -> Int {
            let bytes = Data(line.text.utf8)
            if let id = ids[bytes] { return id }
            let id = ids.count
            ids[bytes] = id
            return id
        }
        let before = old.map(identifier)
        let after = new.map(identifier)
        let shared = Set(before).intersection(after)
        let left = before.indices.filter { shared.contains(before[$0]) }
        let right = after.indices.filter { shared.contains(after[$0]) }
        let edits = right.map { after[$0] }.difference(from: left.map { before[$0] })
        var removed = IndexSet()
        var inserted = IndexSet()
        for change in edits {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        // The remaining index pairs are equal lines in order. Each gap
        // between pairs is a replacement, with deletions shown first.
        var lines = [Line]()
        var i = 0
        var j = 0
        func appendGap(until end: Int, and next: Int) {
            while i < end {
                var row = old[i]
                row.change = .removed
                lines.append(row)
                i += 1
            }
            while j < next {
                var row = new[j]
                row.change = .added
                lines.append(row)
                j += 1
            }
        }
        let keptLeft = left.indices.lazy.filter { !removed.contains($0) }
        let keptRight = right.indices.lazy.filter { !inserted.contains($0) }
        for (a, b) in zip(keptLeft, keptRight) {
            appendGap(until: left[a], and: right[b])
            i += 1
            j += 1
        }
        appendGap(until: before.count, and: after.count)
        return CommandOutputModel(lines: lines, source: source)
    }
}
