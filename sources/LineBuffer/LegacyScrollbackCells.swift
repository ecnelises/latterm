import Foundation

/// Version 4 was a native-word encoding of an optional cell buffer.
/// Decode it once at the archive boundary. Live scrollback uses the same
/// storage regardless of which version wrote the cells.
enum LegacyScrollbackCells {
    private static let stride = MemoryLayout<screen_char_t>.stride

    static func decode(_ data: Data, used: Int) throws -> Data {
        var input = EfficientDecoder(data)
        let size: Int = try input.getScalar()
        let kind: UInt8 = try input.getScalar()
        guard used >= 0, size >= used, size < Int32.max else { throw EfficientDecoderError() }

        // Only the live prefix was required to be serialized. Preserve
        // ordinary growth room without allocating an arbitrary amount of
        // empty space based on a legacy header.
        let capacity = min(size, used + Int(LineBufferDefaultBlockSize))
        var result = Data()
        switch kind {
        case 0: // No buffer had been allocated.
            guard used == 0 else { throw EfficientDecoderError() }
        case 1: // An allocation that may have shrunk since the last resize.
            let allocation: Int = try input.getScalar()
            let count: Int32 = try input.getScalar()
            guard allocation >= size, Int(count) >= used, count <= allocation else {
                throw EfficientDecoderError()
            }
            let prefix = try input.getBytes(count: Int(count) * stride)
            result = Data(prefix.prefix(used * stride))
        case 2: // Style followed by an array of UTF-16 codes, repeated.
            let count: Int = try input.getScalar()
            let runs: Int = try input.getScalar()
            guard count >= used, count <= input.bytesRemaining / MemoryLayout<UInt16>.size,
                  runs >= 0, runs <= count else { throw EfficientDecoderError() }
            result = Data(count: used * stride)
            try result.withUnsafeMutableBytes { raw in
                let cells = raw.bindMemory(to: screen_char_t.self)
                var offset = 0
                for _ in 0..<runs {
                    var style: screen_char_t = try input.getScalar()
                    let length: Int32 = try input.getScalar()
                    guard length > 0, length <= count - offset else { throw EfficientDecoderError() }
                    for _ in 0..<length {
                        style.code = try input.getScalar()
                        if offset < used { cells[offset] = style }
                        offset += 1
                    }
                }
                guard offset == count else { throw EfficientDecoderError() }
            }
        default:
            throw EfficientDecoderError()
        }
        guard input.finished else { throw EfficientDecoderError() }
        result.count = capacity * stride
        return result
    }
}

extension LineBlock {
    @objc(decodeLegacyCells:lengths:)
    static func decodeLegacyCells(_ encoded: Any, lengths: Any) -> Data? {
        guard let data = encoded as? Data, let ends = lengths as? [Int32] else { return nil }
        return try? LegacyScrollbackCells.decode(data, used: Int(ends.last ?? 0))
    }
}
