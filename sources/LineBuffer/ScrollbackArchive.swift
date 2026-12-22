import Foundation

// Each row has at least five boxed scalars. NSArray's Swift subscript
// bridges each element to Any, then back to an object to inspect its
// type. Borrow directly for this read-only pass over the property list.
extension NSArray {
    func archiveField(_ index: Int) -> AnyObject? {
        guard let object = CFArrayGetValueAtIndex(self, index) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(object).takeUnretainedValue()
    }

    fileprivate func unsignedField(_ index: Int, upTo maximum: UInt32) -> UInt32? {
        guard let number = archiveField(index) as? NSNumber,
              let value = UInt32(exactly: number.doubleValue), value <= maximum else { return nil }
        return value
    }
}

/// The property-list boundary for a block of terminal history. Validate
/// coordinates against the saved cells before handing any offsets to C.
@objc(ScrollbackArchive)
final class ScrollbackArchive: NSObject {
    private enum Key {
        static let v1 = "Raw Buffer"
        static let v2 = "Raw Buffer v2"
        static let v3 = "Raw Buffer v3"
        static let v4 = "Raw Buffer v4"
        static let offset = "Buffer Start Offset"
        static let legacyOffset = "Start Offset"
        static let first = "First Entry"
        static let size = "Buffer Size"
        static let ends = "Cumulative Line Lengths"
        static let partial = "Is Partial"
        static let rows = "Metadata"
        static let wide = "May Have Double Width Character"
        static let guid = "GUID"
        static let generation = "Generation"
    }

    @objc(encodeBlock:cells:lengths:metadata:)
    static func encode(_ block: LineBlock, cells: NSData, lengths: NSArray, metadata: NSArray) -> NSDictionary {
        let offset = block.bufferStartOffset()
        return [
            Key.v3: cells,
            Key.offset: offset,
            Key.legacyOffset: offset,
            Key.first: block.firstEntry,
            Key.size: block.rawBufferSize,
            Key.ends: lengths,
            Key.partial: block.hasPartial(),
            Key.rows: metadata,
            Key.wide: block.mayHaveDoubleWidthCharacter,
            Key.guid: block.stringUniqueIdentifier(),
            Key.generation: block.generation
        ]
    }

    @objc let cells: Data
    @objc let capacity: Int32
    @objc let first: Int32
    @objc let offset: Int32
    @objc let partial: Bool
    @objc let wide: Bool
    @objc let guid: String?
    @objc let savedGeneration: NSNumber?
    @objc var count: Int32 { Int32(ends.count) }

    private let ends: [Int32]
    private let rows: NSArray
    private let migration: iTermExternalAttributeIndex?

    @objc(initWithDictionary:fallbackGeneration:)
    init?(_ dictionary: NSDictionary, fallbackGeneration: NSNumber?) {
        guard let offset = dictionary[Key.offset] as? Int32, offset >= 0,
              dictionary[Key.legacyOffset] is Int32,
              let first = dictionary[Key.first] as? Int32, first >= 0,
              let size = dictionary[Key.size] as? Int32, size >= 0,
              let lengths = dictionary[Key.ends] as? NSArray, lengths.count < Int32.max,
              first <= lengths.count,
              let rows = dictionary[Key.rows] as? NSArray, rows.count == lengths.count,
              let partial = dictionary[Key.partial] as? Bool, !partial || first < lengths.count,
              let wide = dictionary[Key.wide] as? Bool else { return nil }

        // Empty lines repeat the previous end. A wrapped drop can advance
        // offset into the first surviving raw line without changing its end.
        var ends = [Int32]()
        ends.reserveCapacity(lengths.count)
        var previous: Int32 = 0
        for i in 0..<lengths.count {
            guard let number = lengths.archiveField(i) as? NSNumber,
                  let end = Int32(exactly: number.doubleValue), end >= previous else { return nil }
            ends.append(end)
            previous = end
        }
        let start = first == 0 ? 0 : ends[Int(first) - 1]
        let end = first == ends.count ? previous : ends[Int(first)]
        guard offset >= start, offset <= end else { return nil }

        if let value = dictionary[Key.generation] ?? fallbackGeneration {
            guard let generation = value as? Int, generation >= 0, generation < Int.max - 1 else { return nil }
            savedGeneration = NSNumber(value: generation)
        } else {
            savedGeneration = nil
        }
        if let value = dictionary[Key.guid] {
            guard let identifier = value as? String, !identifier.isEmpty,
                  !identifier.utf8.contains(9) else { return nil }
            guid = identifier
        } else {
            guid = nil
        }

        let used = Int(previous)
        let stride = MemoryLayout<screen_char_t>.stride
        let data: Data
        var attributes: iTermExternalAttributeIndex?
        if let encoded = dictionary[Key.v4] {
            guard let raw = encoded as? Data,
                  let decoded = try? LegacyScrollbackCells.decode(raw, used: used) else { return nil }
            data = decoded
        } else {
            guard let raw = (dictionary[Key.v3] ?? dictionary[Key.v2] ?? dictionary[Key.v1]) as? Data,
                  raw.count % stride == 0, raw.count / stride < Int32.max,
                  raw.count / stride >= used else { return nil }
            if dictionary[Key.v3] != nil {
                data = raw
            } else if dictionary[Key.v2] != nil {
                data = (raw as NSData).migrateV2ToV3() as Data
            } else {
                data = (raw as NSData).migrateV1(toV3: &attributes)
            }
        }
        // Previous writers saved the full allocation. New writers retain
        // only the prefix through the last live cell. Limit spare capacity
        // to the normal growth of one block when it was not serialized.
        let stored = data.count / stride
        guard stored >= used else { return nil }
        capacity = Int32(max(stored, min(Int(size), used + Int(LineBufferDefaultBlockSize))))
        cells = data.prefix(used * stride)
        self.rows = rows
        self.ends = ends
        self.first = first
        self.offset = offset
        self.partial = partial
        self.wide = wide
        migration = attributes
    }

    private struct Row {
        var continuation = screen_char_t()
        var timestamp: TimeInterval = 0
        var attributes: iTermExternalAttributeIndex?
        var rtl = false
        var line: iTermLineAttribute = .singleWidth
        var bidi: BidiDisplayInfoObjc?

        init?(_ fields: NSArray, length: Int32, migrated: iTermExternalAttributeIndex?) {
            let count = fields.count
            guard count >= 5,
                  let code = fields.unsignedField(0, upTo: 65535),
                  let red = fields.unsignedField(1, upTo: 255),
                  let green = fields.unsignedField(2, upTo: 255),
                  let blue = fields.unsignedField(3, upTo: 255),
                  let mode = fields.unsignedField(4, upTo: 3) else { return nil }
            continuation.code = UInt16(code)
            continuation.backgroundColor = red
            continuation.bgGreen = green
            continuation.bgBlue = blue
            continuation.backgroundColorMode = mode
            attributes = migrated

            // Older versions ended after any metadata scalar. An empty
            // array introduces the optional bidi dictionary, even when
            // rtlFound or lineAttribute has not been written yet.
            for i in 5..<count {
                let item = fields.archiveField(i)
                if i == 6, let dictionary = item as? NSDictionary {
                    if attributes == nil && dictionary.count > 0 {
                        guard let values = dictionary as? [AnyHashable: Any],
                              let index = iTermExternalAttributeIndex(dictionary: values) else { return nil }
                        attributes = index
                    }
                } else if let number = item as? NSNumber {
                    let value = number.doubleValue
                    switch i {
                    case 5:
                        guard value.isFinite else { return nil }
                        timestamp = value
                    case 6:
                        return nil
                    case 7:
                        guard value == 0 || value == 1 else { return nil }
                        rtl = value == 1
                    case 8:
                        // Imported NS_ENUM initializers also accept unknown raw values.
                        guard let raw = Int32(exactly: value), (0...3).contains(raw),
                              let attr = iTermLineAttribute(rawValue: raw) else { return nil }
                        line = attr
                    default:
                        continue
                    }
                } else if let delimiter = item as? NSArray {
                    guard delimiter.count == 0, i + 1 < count,
                          let dictionary = fields.archiveField(i + 1) as? NSDictionary else { return nil }
                    bidi = BidiDisplayInfoObjc(dictionary, maximumCells: length)
                    break
                } else if i <= 8 {
                    return nil
                }
            }
        }
    }

    // The Objective-C owner manages the two strong references and the
    // retained metadata pointer in each row. Never copy those as raw bytes.
    @objc(populateLengths:usingBlock:)
    func populate(_ lengths: UnsafeMutablePointer<Int32>,
                  using body: (Int32, screen_char_t, TimeInterval, Bool, iTermExternalAttributeIndex?,
                               iTermLineAttribute, BidiDisplayInfoObjc?) -> Void) -> Bool {
        var start = offset
        for (index, end) in ends.enumerated() {
            lengths[index] = end
            if index < first { continue }
            let migrated = migration?.subAttributes(from: start, maximumLength: end - start)
            guard let fields = rows.archiveField(index) as? NSArray,
                  let row = Row(fields, length: end - start, migrated: migrated?.isEmpty == false ? migrated : nil) else { return false }
            body(Int32(index), row.continuation, row.timestamp, row.rtl, row.attributes, row.line, row.bidi)
            start = end
        }
        return true
    }
}
