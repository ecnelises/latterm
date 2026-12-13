import Foundation
import zlib

/// One zlib stream spans all PNG scanlines. Storage is independent of image height.
/// The encoder owns this writer exclusively until it hands a finished file to the UI.
final class iTermStreamingPNGWriter {
    enum Failure: Error {
        case invalidDimensions, invalidRows, invalidState, compression
    }

    private let destination: URL
    private let temporary: URL
    private let height: Int
    private let stride: Int
    private var rowsWritten = 0
    private var file: FileHandle?
    private var ready = false
    private var ownsTemporary = false
    private var initialized = false
    // zlib keeps a pointer back to the stream between calls.
    private let stream: UnsafeMutablePointer<z_stream>
    private var output = [UInt8](repeating: 0, count: 64 * 1024)

    init(destinationURL: URL, width: Int, height: Int, scaleFactor: CGFloat) throws {
        let pixelsPerMeter = (72 * scaleFactor / 0.0254).rounded()
        guard destinationURL.isFileURL, width > 0, width <= Int(Int32.max),
              height > 0, height <= Int(Int32.max),
              let resolution = UInt32(exactly: pixelsPerMeter), resolution > 0 else {
            throw Failure.invalidDimensions
        }
        self.destination = destinationURL
        self.height = height
        stride = width * 4
        temporary = destinationURL.deletingLastPathComponent().appendingPathComponent(".latterm-\(UUID()).png")
        stream = .allocate(capacity: 1)
        stream.initialize(to: z_stream())
        guard deflateInit_(stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Failure.compression
        }
        initialized = true

        // Create a private sibling so the last rename is atomic, even on another volume.
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        ownsTemporary = true
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        file = handle
        try handle.write(contentsOf: Data([137, 80, 78, 71, 13, 10, 26, 10]))
        var header = Data()
        header.appendUInt32(UInt32(width))
        header.appendUInt32(UInt32(height))
        header.append(contentsOf: [8, 6, 0, 0, 0]) // 8-bit RGBA, no interlacing
        try chunk("IHDR", header)
        try chunk("sRGB", Data([0]))
        var density = Data()
        density.appendUInt32(resolution)
        density.appendUInt32(resolution)
        density.append(1)
        try chunk("pHYs", density)
    }

    deinit {
        if initialized { deflateEnd(stream) }
        stream.deinitialize(count: 1)
        stream.deallocate()
        try? file?.close()
        if ownsTemporary { unlink(temporary.path) }
    }

    /// Input contains complete, tightly packed RGBA rows in top-to-bottom order.
    func writeRows(_ data: Data, count: Int) throws {
        guard file != nil else { throw Failure.invalidState }
        guard count > 0, count <= height - rowsWritten,
              data.count / stride == count, data.count % stride == 0 else { throw Failure.invalidRows }
        try data.withUnsafeBytes { bytes in
            var filter: UInt8 = 0 // PNG filter None
            for row in 0..<count {
                try withUnsafeBytes(of: &filter) { try compress($0) }
                let start = row * stride
                try compress(UnsafeRawBufferPointer(rebasing: bytes[start..<(start + stride)]))
            }
        }
        rowsWritten += count
    }

    func finish() throws {
        guard let file else { throw Failure.invalidState }
        guard rowsWritten == height else { throw Failure.invalidRows }
        try compress(UnsafeRawBufferPointer(start: nil, count: 0), finish: true)
        try chunk("IEND", Data())
        try file.close()
        self.file = nil
        ready = true
    }

    /// Called only after the final cancellation check. Dropping an unfinished
    /// or cancelled writer never removes the user's existing destination.
    func publish() throws {
        guard ready else { throw Failure.invalidState }
        guard rename(temporary.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        ownsTemporary = false
        ready = false
    }

    private func compress(_ input: UnsafeRawBufferPointer, finish: Bool = false) throws {
        let stream = self.stream
        stream.pointee.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
        defer { stream.pointee.next_in = nil }
        var remaining = input.count
        repeat {
            let length = min(remaining, Int(uInt.max))
            stream.pointee.avail_in = uInt(length)
            let status = output.withUnsafeMutableBufferPointer { buffer -> Int32 in
                stream.pointee.next_out = buffer.baseAddress
                stream.pointee.avail_out = uInt(buffer.count)
                defer { stream.pointee.next_out = nil }
                return deflate(stream, finish ? Z_FINISH : Z_NO_FLUSH)
            }
            guard status == Z_OK || status == Z_STREAM_END else { throw Failure.compression }
            let produced = output.count - Int(stream.pointee.avail_out)
            if produced > 0 { try chunk("IDAT", Data(output.prefix(produced))) }
            if status == Z_STREAM_END { return }
            remaining -= length - Int(stream.pointee.avail_in)
        } while finish || remaining > 0
    }

    private func chunk(_ type: String, _ payload: Data) throws {
        guard let file else { throw Failure.invalidState }
        var bytes = Data(capacity: 12 + payload.count)
        bytes.appendUInt32(UInt32(payload.count))
        bytes.append(contentsOf: type.utf8)
        bytes.append(payload)
        let checksum = bytes.withUnsafeBytes { raw in
            crc32(0, raw.bindMemory(to: Bytef.self).baseAddress?.advanced(by: 4), uInt(raw.count - 4))
        }
        bytes.appendUInt32(UInt32(checksum))
        try file.write(contentsOf: bytes)
    }
}

private extension Data {
    mutating func appendUInt32(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
