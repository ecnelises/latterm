import Darwin
import Foundation

/// Receives one OSC 1337 download. The confirmation threshold counts encoded
/// characters, while the declared file size and progress count decoded bytes.
@objc final class TerminalDownloadWriter: NSObject {
    enum Failure: LocalizedError {
        case malformed, tooLarge, truncated, quarantine, closed

        var errorDescription: String? {
            switch self {
            case .malformed: return "The downloaded file contains invalid Base64 data."
            case .tooLarge: return "The download exceeded its declared size."
            case .truncated: return "The download ended before its declared size was reached."
            case .quarantine: return "Failed to set quarantine on the download."
            case .closed: return "The download is no longer active."
            }
        }
    }

    private static let blockSize = 64 * 1024
    private let destinationPath: String
    private let expectedSize: Int
    private let original: stat?
    private var file: FileHandle?
    private var buffer = Data()
    private var padding = 0

    @objc private(set) var stagingPath: String?
    @objc private(set) var encodedLength = 0
    @objc private(set) var decodedLength = 0
    @objc private(set) var exceededDeclaredSize = false

    @objc(initWithDestinationPath:expectedSize:allowReplacement:error:)
    init(destinationPath: String, expectedSize: Int, allowReplacement: Bool) throws {
        guard expectedSize >= -1 else { throw Failure.malformed }
        // POSIX would silently truncate the path at an embedded NUL.
        guard !destinationPath.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
        self.destinationPath = destinationPath
        self.expectedSize = expectedSize
        if allowReplacement {
            var info = stat()
            guard lstat(destinationPath, &info) == 0 else { throw Self.posixError() }
            guard (info.st_mode & S_IFMT) == S_IFREG else { throw CocoaError(.fileWriteFileExists) }
            original = info
        } else {
            original = nil
        }
        // A private sibling keeps the final rename on the same volume. Never
        // open the destination for writing, even after replacement approval.
        let directory = (destinationPath as NSString).deletingLastPathComponent
        let path = (directory as NSString).appendingPathComponent(".latterm-\(UUID().uuidString).part")
        let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.posixError() }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        stagingPath = path
        super.init()
    }

    deinit {
        cancel()
    }

    @objc func cancel() {
        try? file?.close()
        file = nil
        buffer = Data()
        if let path = stagingPath, unlink(path) == 0 || errno == ENOENT {
            stagingPath = nil
        }
    }

    @objc(appendEncodedString:error:)
    func append(_ encoded: String) throws {
        guard let file else { throw Failure.closed }
        do {
            for byte in encoded.utf8 {
                switch byte {
                case 10, 13:
                    continue
                case 61: // "=" can occupy only the last one or two slots of a quartet.
                    guard encodedLength % 4 >= 2 else { throw Failure.malformed }
                    padding += 1
                case 65...90, 97...122, 48...57, 43, 47:
                    guard padding == 0 else { throw Failure.malformed }
                default:
                    throw Failure.malformed
                }
                buffer.append(byte)
                encodedLength += 1
                if encodedLength % 4 == 0 {
                    decodedLength += 3 - padding
                    if expectedSize >= 0 && decodedLength > expectedSize {
                        exceededDeclaredSize = true
                        throw Failure.tooLarge
                    }
                    if buffer.count == Self.blockSize { try flush(to: file) }
                }
            }
        } catch {
            cancel()
            throw error
        }
    }

    private func flush(to file: FileHandle) throws {
        guard !buffer.isEmpty else { return }
        try autoreleasepool {
            guard let data = Data(base64Encoded: buffer) else { throw Failure.malformed }
            if padding > 0 {
                // Foundation accepts non-zero unused bits in the final quartet.
                let tail = data.suffix(3 - padding).base64EncodedData()
                guard buffer.suffix(4) == tail else { throw Failure.malformed }
            }
            try file.write(contentsOf: data)
        }
        buffer.removeAll(keepingCapacity: true)
    }

    @objc(finishWithQuarantine:error:)
    func finish(quarantine: (String) -> Bool) throws {
        guard let file, let path = stagingPath else { throw Failure.closed }
        defer { cancel() }
        guard encodedLength % 4 == 0 else { throw Failure.malformed }
        guard expectedSize == -1 || decodedLength == expectedSize else { throw Failure.truncated }
        try flush(to: file)
        try file.close()
        self.file = nil
        guard quarantine(path) else { throw Failure.quarantine }
        guard stagingPath == path else { throw Failure.closed }

        if let original {
            // A different file might now occupy the name chosen in the panel.
            var current = stat()
            guard lstat(destinationPath, &current) == 0 else { throw Self.posixError() }
            guard current.st_dev == original.st_dev,
                  current.st_ino == original.st_ino,
                  current.st_size == original.st_size,
                  current.st_mtimespec.tv_sec == original.st_mtimespec.tv_sec,
                  current.st_mtimespec.tv_nsec == original.st_mtimespec.tv_nsec else {
                throw CocoaError(.fileWriteFileExists)
            }
            guard rename(path, destinationPath) == 0 else { throw Self.posixError() }
        } else {
            guard renamex_np(path, destinationPath, UInt32(RENAME_EXCL)) == 0 else {
                throw Self.posixError()
            }
        }
        stagingPath = nil
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
