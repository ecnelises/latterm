import Foundation
import Synchronization

/// The task notifier is the sole consumer. Quit can inspect the committed
/// offset on the main thread while token delivery is applying backpressure.
@objc final class MultiServerReplay: NSObject {
    private var storage: Data
    private let delivered = Synchronization.Mutex(0)
    @objc var onCompletion: (() -> Void)?
    @objc let length: Int

    init(data: Data) {
        storage = data
        length = data.count
    }

    @objc var consumed: Int { delivered.withLock { $0 } }

    /// Acknowledge only after the same delegate that receives live PTY reads
    /// has returned. Never hold the cursor lock while calling the delegate.
    @objc(deliverInto:capacity:handler:)
    func deliver(into buffer: UnsafeMutableRawPointer, capacity: Int, handler: (Int32) -> Void) -> Bool {
        let start = consumed
        let count = min(length - start, capacity, Int(Int32.max))
        guard count > 0 else { return start == length }
        storage.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), from: start..<(start + count))
        handler(Int32(count))
        let end = start + count
        delivered.withLock { $0 = end }
        guard end == length else { return false }
        storage = Data()
        let completion = onCompletion
        onCompletion = nil
        completion?()
        return true
    }
}
