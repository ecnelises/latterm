import Darwin
import Foundation
import Synchronization

/// Keyboard, paste and coprocess producers share one FIFO. Only the PTY
/// thread drains it. write(2) is nonblocking and never calls back into the
/// task while the queue is locked.
@objc final class PTYWriteBuffer: NSObject {
    private struct Storage {
        var bytes = Data()
        var offset = 0
        var pending: Int { bytes.count - offset }

        mutating func consume(_ count: Int) {
            offset += count
            if pending == 0 {
                bytes = Data()
                offset = 0
            } else if offset >= 64 * 1024 && offset >= pending {
                // Copy at most one byte per byte consumed, releasing a
                // large paste even if new input arrives continuously.
                bytes = bytes.withUnsafeBytes { raw in
                    Data(UnsafeRawBufferPointer(rebasing: raw[offset...]))
                }
                offset = 0
            }
        }
    }

    static let turnSize = 1024
    private let storage = Synchronization.Mutex(Storage())

    var pendingCount: Int { storage.withLock { $0.pending } }
    @objc var hasPendingBytes: Bool { pendingCount > 0 }
    @objc var hasRoom: Bool { pendingCount < 10 * 1024 }

    @objc(appendData:)
    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        storage.withLock { queue in
            if queue.pending == 0 {
                queue.bytes = data
            } else {
                queue.bytes.append(data)
            }
        }
    }

    /// One bounded turn. Zero means empty or temporarily blocked. A
    /// permanent error is reported to the caller after releasing the lock.
    @objc(writeTo:)
    func write(to fd: Int32) -> Int {
        write(to: fd, limit: Self.turnSize)
    }

    func write(to fd: Int32, limit maximum: Int) -> Int {
        storage.withLock { queue in
            guard queue.pending > 0 else { return 0 }
            let limit = min(queue.pending, maximum)
            let n: Int = queue.bytes.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return -1 }
                let result = Darwin.write(fd, base.advanced(by: queue.offset), limit)
                if result > 0 { return result }
                if result < 0, errno == EINTR || errno == EAGAIN { return 0 }
                return -1
            }
            if n > 0 { queue.consume(n) }
            return n
        }
    }
}
