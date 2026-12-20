import Foundation

/// The receiver reads 76-column Base64 followed by an empty line. Encode
/// whole groups of 57 bytes, so padding occurs only at the end of the file.
actor TerminalUploadStream {
    nonisolated let wireSize: Int
    private let archive: TerminalUploadArchive
    private var handle: FileHandle?
    private var unread: Int
    private var encoded = Data()
    private static let blockSize = 57 * 512

    init(archive: TerminalUploadArchive) throws {
        self.archive = archive
        unread = archive.size
        wireSize = try Self.wireSize(for: archive.size)
    }

    nonisolated static func wireSize(for bytes: Int) throws -> Int {
        guard bytes > 0, bytes < Int.max / 2 else { throw CocoaError(.fileReadCorruptFile) }
        let characters = (bytes + 2) / 3 * 4
        return characters + (characters - 1) / 76 + 2
    }

    /// Read at most one block ahead even if the configured paste size is huge.
    func next(limit: Int) throws -> Data {
        try Task.checkCancellation()
        let count = min(max(1, limit), 40_960)
        var output = Data()
        while output.count < count {
            if encoded.isEmpty {
                guard unread > 0 else { break }
                if handle == nil {
                    handle = try FileHandle(forReadingFrom: archive.url)
                }
                let length = min(unread, Self.blockSize)
                guard let bytes = try handle?.read(upToCount: length), bytes.count == length else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                unread -= length
                encoded = bytes.base64EncodedData(options: [.lineLength76Characters, .endLineWithCarriageReturn])
                encoded.append(13)
                if unread == 0 {
                    encoded.append(13)
                    try handle?.close()
                    handle = nil
                }
            }
            let n = min(encoded.count, count - output.count)
            output.append(encoded.prefix(n))
            encoded.removeFirst(n)
        }
        return output
    }
}
