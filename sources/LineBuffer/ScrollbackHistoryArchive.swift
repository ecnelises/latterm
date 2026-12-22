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

    @objc(encodeBlocks:using:)
    func encode(_ blocks: iTermLineBlockArray, using encoder: iTermEncoderAdapter) {
        // Keep the existing newest-first traversal and on-disk order.
        let end = blocks.count
        let identifiers = (firstBlock..<end).reversed().map { blocks[$0].stringUniqueIdentifier() }
        encoder.encodeArray(withKey: "Blocks", identifiers: identifiers,
                            generation: iTermGenerationAlwaysEncode, options: .reverse) { child, i, _, _ in
            let block = blocks[end - 1 - UInt(i)]
            return child.encodeDictionary(withKey: "Block Wrapper", generation: block.generation) { payload in
                block.encodeContents(in: payload)
                return true
            }
        }
    }
}
