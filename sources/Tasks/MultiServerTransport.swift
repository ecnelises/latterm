import Darwin
import Foundation

/// Serialize all control messages on the owning client's queue. A frame may
/// span many readiness events, but never shares a turn with another reader.
@objc final class MultiServerTransport: NSObject {
    /// A source must be resumed before its last reference is released, and
    /// the kernel may still have events for its fd until cancellation runs.
    private final class Watch {
        let fd: Int32
        private let source: any DispatchSourceProtocol
        var enabled = false {
            didSet {
                guard enabled != oldValue else { return }
                if enabled { source.resume() } else { source.suspend() }
            }
        }

        init?(taking fd: Int32, queue: DispatchQueue, reading: Bool, event: @escaping () -> Void) {
            guard fd >= 0 else { return nil }
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0,
                  fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else {
                Darwin.close(fd)
                return nil
            }
            self.fd = fd
            if reading {
                source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            } else {
                source = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
            }
            source.setEventHandler(handler: event)
            source.setCancelHandler { Darwin.close(fd) }
            source.activate()
            source.suspend()
        }

        deinit {
            source.cancel()
            if !enabled { source.resume() }
        }
    }

    private struct Read {
        let frame: MultiServerFrame
        let callback: (MultiServerReadStatus) -> Void
    }

    private struct Write {
        let data: Data
        let ticket: SessionHandoffWrites.Ticket?
        let callback: (Bool) -> Void

        func finish(_ success: Bool) {
            ticket?.finish()
            callback(success)
        }
    }

    private let queue: DispatchQueue
    private let handoffs: SessionHandoffWrites
    private struct Job: Hashable {
        let pid: pid_t
        let launchID: UInt64
    }
    private var receipts = [Job: SessionHandoffWrites.Ticket]()
    private var reader: Watch?
    private var writer: Watch?
    private var read: Read?
    private var writes = FIFOQueue<Write>()
    private var offset = 0
    private var writing = false

    @objc(initWithQueue:)
    convenience init(queue: DispatchQueue) {
        self.init(queue: queue, handoffs: .shared)
    }

    init(queue: DispatchQueue, handoffs: SessionHandoffWrites) {
        self.queue = queue
        self.handoffs = handoffs
    }

    @objc var readFD: Int32 { reader?.fd ?? -1 }
    @objc var writeFD: Int32 { writer?.fd ?? -1 }

    @objc(installReadFD:)
    func installReader(taking fd: Int32) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        it_assert(reader == nil)
        reader = Watch(taking: fd, queue: queue, reading: true) { [weak self] in self?.readReady() }
        return reader != nil
    }

    @objc(installWriteFD:)
    func installWriter(taking fd: Int32) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        it_assert(writer == nil)
        writer = Watch(taking: fd, queue: queue, reading: false) { [weak self] in self?.writeReady() }
        return writer != nil
    }

    @objc(receiveFrame:completion:)
    func receive(_ frame: MultiServerFrame, completion: @escaping (MultiServerReadStatus) -> Void) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let reader else { return completion(.closed) }
        guard read == nil else { return completion(.invalid) }
        read = Read(frame: frame, callback: completion)
        reader.enabled = true
    }

    private func readReady() {
        guard let reader, let request = read else { return }
        let status = request.frame.receive(from: reader.fd)
        guard status != .pending else { return }
        read = nil
        reader.enabled = false
        request.callback(status)
    }

    /// A v4 handoff stays pending after the pipe accepts the write. The
    /// daemon acknowledges the exact child after enabling detached reads.
    @objc(expectReceiptForPID:launchID:)
    func expectReceipt(pid: pid_t, launchID: UInt64) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        let job = Job(pid: pid, launchID: launchID)
        guard writer != nil, receipts[job] == nil else { return false }
        receipts[job] = handoffs.begin()
        return true
    }

    @objc(receiveReceiptForPID:launchID:accepted:)
    func receiveReceipt(pid: pid_t, launchID: UInt64, accepted: Bool) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let ticket = receipts.removeValue(forKey: Job(pid: pid, launchID: launchID)) else { return false }
        if !accepted { RLog("Job server refused handoff of pid \(pid)") }
        ticket.finish()
        return true
    }

    /// The normal case, including a quit handoff on an idle pipe, completes
    /// before returning. A blocked request keeps its place and its byte offset.
    @objc(send:handoff:completion:)
    func send(_ data: Data, handoff: Bool, completion: @escaping (Bool) -> Void) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard writer != nil, !data.isEmpty else { return completion(false) }
        let idle = writes.isEmpty
        writes.enqueue(Write(data: data, ticket: handoff ? handoffs.begin() : nil, callback: completion))
        if idle { writeReady() }
    }

    private func writeReady() {
        guard !writing else { return }
        writing = true
        defer {
            writing = false
            writer?.enabled = !writes.isEmpty
        }
        // Yield between large bursts so replies and disconnects can run.
        var budget = 256 * 1024
        while budget > 0, let writer, let request = writes.first {
            let (count, code) = request.data.withUnsafeBytes { bytes -> (Int, Int32) in
                let n = Darwin.write(writer.fd, bytes.baseAddress?.advanced(by: offset),
                                     min(bytes.count - offset, budget))
                return (n, n < 0 ? errno : 0)
            }
            if count < 0 && (code == EAGAIN || code == EINTR) { return }
            guard count > 0 else {
                RLog("Job server control write failed with errno \(code)")
                self.writer = nil
                cancelWrites()
                return
            }
            offset += count
            budget -= count
            if offset == request.data.count {
                writes.dequeue()
                offset = 0
                request.finish(true)
            }
        }
    }

    private func cancelWrites() {
        if !receipts.isEmpty {
            RLog("Job server disconnected with \(receipts.count) unconfirmed handoffs")
            receipts.removeAll()
        }
        let cancelled = writes
        writes.removeAll()
        offset = 0
        for request in cancelled { request.finish(false) }
    }

    @objc func close() {
        dispatchPrecondition(condition: .onQueue(queue))
        reader = nil
        writer = nil
        let pending = read
        read = nil
        cancelWrites()
        pending?.callback(.closed)
    }
}

/// Only explicit requests to keep reading across a disconnect participate.
/// A stalled server must not block AppKit or prevent a system shutdown.
@objc final class SessionHandoffWrites: NSObject {
    @objc static let shared = SessionHandoffWrites()
    private let group = DispatchGroup()

    final class Ticket {
        private var group: DispatchGroup?

        init(_ group: DispatchGroup) {
            self.group = group
            group.enter()
        }

        func finish() {
            group?.leave()
            group = nil
        }

        deinit { finish() }
    }

    func begin() -> Ticket { Ticket(group) }

    @MainActor private final class Reply {
        var callback: ((Bool) -> Void)?

        init(_ callback: @escaping (Bool) -> Void) { self.callback = callback }

        func finish(drained: Bool) {
            let callback = callback
            self.callback = nil
            callback?(drained)
        }
    }

    @MainActor @objc(waitIfNeeded:)
    func waitIfNeeded(_ callback: @escaping (Bool) -> Void) -> Bool {
        waitIfNeeded(deadline: .now() + 2, callback: callback)
    }

    @MainActor
    func waitIfNeeded(deadline: DispatchTime, callback: @escaping (Bool) -> Void) -> Bool {
        guard group.wait(timeout: .now()) == .timedOut else { return false }
        let reply = Reply(callback)
        group.notify(queue: .main) { reply.finish(drained: true) }
        DispatchQueue.main.asyncAfter(deadline: deadline) { reply.finish(drained: false) }
        return true
    }
}
