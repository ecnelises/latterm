import Darwin
import Foundation
import Synchronization

/// A stream without a local child. TaskNotifier reads the tmux pipe,
/// while an embedded channel has its own I/O queue and file monitor.
@objc(iTermChannelJobManager)
final class ChannelJobManager: NSObject, iTermJobManager {
    @objc let ioBuffer: IOBuffer?
    private let descriptor: Synchronization.Atomic<Int32>
    private let invalidated = Synchronization.Atomic(false)
    let queue: DispatchQueue!
    let isReadOnly: Bool
    var tty: String?

    @objc(initWithQueue:takingFileDescriptor:readOnly:)
    init(queue: DispatchQueue, taking fd: Int32, readOnly: Bool) {
        self.queue = queue
        self.isReadOnly = readOnly
        self.ioBuffer = nil
        descriptor = Synchronization.Atomic(fd)
    }

    @objc(initWithQueue:ioBuffer:)
    init(queue: DispatchQueue, ioBuffer: IOBuffer?) {
        self.queue = queue
        self.isReadOnly = true
        self.ioBuffer = ioBuffer
        descriptor = Synchronization.Atomic(-1)
        tty = "(embedded)"
    }

    deinit {
        if ioBuffer == nil { _ = closeFileDescriptor() }
    }

    var fd: Int32 { descriptor.load(ordering: .acquiring) }
    var externallyVisiblePid: pid_t { 0 }
    var hasJob: Bool { true }
    var sessionRestorationIdentifier: Any? { nil }
    var pidToWaitOn: pid_t { 0 }
    var isSessionRestorationPossible: Bool { false }
    var ioAllowed: Bool {
        guard let ioBuffer else { return fd >= 0 }
        return !invalidated.load(ordering: .acquiring) && ioBuffer.isValid
    }
    static func available() -> Bool { true }

    func forkAndExec(with ttyState: iTermTTYState,
                     argpath: String!, argv: [String]!, initialPwd: String!,
                     newEnviron: [String]!, task: (any iTermTask)!,
                     completion: ((iTermJobManagerForkAndExecStatus, NSNumber?) -> Void)!) {
        completion?(.serverError, nil)
    }

    func kill(with mode: iTermJobManagerKillingMode) {}

    func closeFileDescriptor() -> Bool {
        if let ioBuffer {
            guard !invalidated.exchange(true, ordering: .acquiringAndReleasing) else { return false }
            ioBuffer.invalidate()
            return true
        }
        let fd = descriptor.exchange(-1, ordering: .acquiringAndReleasing)
        guard fd >= 0 else { return false }
        Darwin.close(fd)
        return true
    }
}
