import Foundation

/// Pick the same suffix for a bounded snapshot and for both encoders.
/// A generation hit can skip a block's payload, never its contribution
/// to the budget or to absolute positions.
@objc(ScrollbackSlice)
final class ScrollbackSlice: NSObject {
    @objc let firstBlock: UInt
    @objc let omittedCells: Int64
    private let omittedRows: Int64

    @objc(initWithBlocks:minimumLines:width:limitAt80Columns:)
    init(blocks: iTermLineBlockArray, minimumLines: Int, width: Int32, limitAt80Columns: Int) {
        var start: UInt = 0
        if minimumLines != .max, width > 0 {
            start = blocks.count
            var remaining = max(1, minimumLines)
            var budget = max(1, limitAt80Columns)
            while start > 0 && remaining > 0 && budget > 0 {
                start -= 1
                let block = blocks[start]
                let rows = Int(block.getNumLines(withWrapWidth: width))
                remaining -= rows
                if budget != .max {
                    budget -= width == 80 ? rows : Int(block.getNumLines(withWrapWidth: 80))
                }
            }
        }
        firstBlock = start
        let prefix = NSRange(location: 0, length: Int(start))
        omittedCells = start == 0 ? 0 : Int64(blocks.liveCellCount(in: prefix))
        omittedRows = start == 0 ? 0 : Int64(blocks.rawLineCount(in: prefix))
    }

    @objc(adjustedCursorRow:)
    func adjustedCursorRow(_ row: Int32) -> Int32 {
        Int32(clamping: Int64(row) - omittedRows)
    }

    @objc(encodeBlocks:using:blockSize:cursorX:cursorRow:limit:droppedBlocks:droppedCells:wide:truncated:)
    func encode(_ blocks: iTermLineBlockArray, using encoder: iTermEncoderAdapter,
                blockSize: Int32, cursorX: Int32, cursorRow: Int32, limit: Int32,
                droppedBlocks: Int64, droppedCells: Int64, wide: Bool, truncated: Bool) {
        typealias Key = ScrollbackHistoryArchive.Key
        // Keep the existing newest-first traversal and on-disk order.
        let end = blocks.count
        let identifiers = (firstBlock..<end).reversed().map { blocks[$0].stringUniqueIdentifier() }
        encoder.encodeArray(withKey: Key.blocks, identifiers: identifiers,
                            generation: iTermGenerationAlwaysEncode, options: .reverse) { child, i, _, _ in
            let block = blocks[end - 1 - UInt(i)]
            return child.encodeDictionary(withKey: Key.wrapper, generation: block.generation) { payload in
                block.encodeContents(in: payload)
                return true
            }
        }
        encoder.merge([
            Key.version: 1,
            Key.truncated: truncated || firstBlock > 0,
            Key.blockSize: blockSize,
            Key.cursorX: cursorX,
            Key.cursorRow: adjustedCursorRow(cursorRow),
            Key.limit: limit,
            Key.firstBlock: droppedBlocks + Int64(firstBlock),
            Key.dropped: droppedCells + omittedCells,
            Key.wide: wide
        ])
    }
}

/// The outer property list is shared by exported archives and automatic
/// graph checkpoints. Publish a complete, internally consistent history
/// or let the caller create an empty one with the same bidi policy.
@objc(ScrollbackHistoryArchive)
final class ScrollbackHistoryArchive: NSObject {
    fileprivate enum Key {
        static let version = "Version"
        static let blocks = "Blocks"
        static let blockSize = "Block Size"
        static let cursorX = "Cursor X"
        static let cursorRow = "Cursor Rawline"
        static let limit = "Max Lines"
        static let firstBlock = "Num Dropped Blocks"
        static let dropped = "Dropped Chars"
        static let truncated = "Truncated"
        static let wide = "May Have Double Width Character"
        static let wrapper = "Block Wrapper"
        static let generation = wrapper + iTermEncoderGraphRecordGenerationKeySuffix
    }

    @objc let blocks: iTermLineBlockArray
    @objc let blockSize: Int32
    @objc let cursorX: Int32
    @objc let cursorRow: Int32
    @objc let limit: Int32
    @objc let firstBlock: Int64
    @objc let dropped: Int64
    @objc let wide: Bool

    @objc(initWithDictionary:maintainBidiInfo:loadBlock:)
    init?(_ dictionary: NSDictionary, maintainBidiInfo: Bool,
          loadBlock: (NSDictionary, Int64, NSNumber?) -> LineBlock?) {
        // Restored positions are absolute. Leave room for a complete
        // live history and a subsequent append in signed arithmetic.
        let maximumOrigin = Int64.max - Int64(Int32.max) - 1
        guard dictionary[Key.version] as? Int == 1,
              let size = dictionary[Key.blockSize] as? Int32, size > 0,
              let saved = dictionary[Key.blocks] as? NSArray, saved.count < Int32.max,
              let x = (dictionary[Key.cursorX] ?? Int32(0)) as? Int32, x >= 0,
              let row = (dictionary[Key.cursorRow] ?? Int32(0)) as? Int32,
              let limit = (dictionary[Key.limit] ?? Int32(-1)) as? Int32, limit >= -1,
              let first = (dictionary[Key.firstBlock] ?? Int64(0)) as? Int64, (0...maximumOrigin).contains(first),
              let dropped = (dictionary[Key.dropped] ?? Int64(0)) as? Int64, (0...maximumOrigin).contains(dropped),
              let wide = (dictionary[Key.wide] ?? false) as? Bool,
              (dictionary[Key.truncated] ?? false) is Bool else { return nil }

        let blocks = iTermLineBlockArray()
        var identifiers = Set<String>()
        var cells: Int64 = 0
        var rows: Int64 = 0
        var capacity = Int32(LineBufferDefaultBlockSize)
        var containsWide = wide
        for i in 0..<saved.count {
            guard let record = saved.archiveField(i) as? NSDictionary else { return nil }
            let payload: NSDictionary
            let generation: NSNumber?
            if let wrapped = record[Key.wrapper] {
                guard let fields = wrapped as? NSDictionary else { return nil }
                payload = fields
                // Older graph revisions stored the generation on the
                // parent rather than in the block's property list.
                generation = record[Key.generation] as? NSNumber
            } else {
                payload = record
                generation = nil
            }
            guard let block = loadBlock(payload, first + Int64(i), generation),
                  i == 0 || i == saved.count - 1 || !block.isEmpty(),
                  identifiers.insert(block.stringUniqueIdentifier()).inserted else { return nil }
            cells += Int64(block.numberOfCharacters)
            rows += Int64(block.numRawLines())
            guard cells <= Int32.max, rows <= Int32.max else { return nil }
            capacity = max(capacity, block.rawBufferSize)
            containsWide = containsWide || block.mayHaveDoubleWidthCharacter
            if maintainBidiInfo && i == saved.count - 1 { block.eraseRTLStatusInAllCharacters() }
            blocks.addBlock(block)
        }
        // Never reserve an arbitrary amount of empty space just because
        // an archive claims it was available to the previous process.
        blockSize = min(size, capacity)
        if saved.count == 0 {
            _ = blocks.addBlock(ofSize: blockSize, number: first, mayHaveDoubleWidthCharacter: containsWide)
        }
        self.blocks = blocks
        cursorX = x
        cursorRow = row
        self.limit = limit
        firstBlock = first
        self.dropped = dropped
        self.wide = containsWide
    }
}
