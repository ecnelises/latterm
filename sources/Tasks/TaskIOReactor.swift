import Foundation
import Synchronization

/// A registration, rather than a descriptor number, is the unit of ownership.
/// A callback can deregister itself or another pane, close the descriptor and
/// register a replacement before the current poll results have been consumed.
private final class TaskRegistration {
    let task: any iTermTask
    private let valid = Synchronization.Atomic(true)

    init(_ task: any iTermTask) { self.task = task }

    func invalidate() { valid.store(false, ordering: .releasing) }

    var isValid: Bool { valid.load(ordering: .acquiring) }

    func stillOwns(_ fd: Int32) -> Bool {
        isValid && task.fd == fd
    }
}

/// Built and consumed exclusively on the notifier thread. Reuse the arrays
/// between turns and poll all sources once, including descriptors above the
/// fixed fd_set limit. A replay gets one bounded turn alongside live panes.
private struct TaskPollSet {
    private static let read = Int16(POLLIN)
    private static let write = Int16(POLLOUT)
    private static let end = Int16(POLLHUP | POLLERR | POLLNVAL)

    private struct Turn {
        let registration: TaskRegistration
        let fd: Int32
        var terminal: Int?
        var replay = false
        var coprocess: Coprocess?
        var input: Int?
        var output: Int?
    }

    private var descriptors = [pollfd]()
    private var turns = [Turn]()
    private var seen = Set<Int32>()
    private var wakeIndex: Int?
    private var immediate = false

    private mutating func monitor(_ fd: Int32, _ events: Int16) -> Int? {
        guard fd >= 0, events != 0, seen.insert(fd).inserted else { return nil }
        descriptors.append(pollfd(fd: fd, events: events, revents: 0))
        return descriptors.count - 1
    }

    mutating func begin(wakeup: Int32) {
        descriptors.removeAll(keepingCapacity: true)
        turns.removeAll(keepingCapacity: true)
        seen.removeAll(keepingCapacity: true)
        immediate = false
        wakeIndex = monitor(wakeup, Self.read)
    }

    mutating func add(_ entry: TaskRegistration, fd: Int32) {
        let task = entry.task
        var turn = Turn(registration: entry, fd: fd)
        if task.hasPendingOutput {
            turn.replay = task.wantsRead
            if turn.replay { immediate = true }
        } else {
            var events: Int16 = 0
            if task.wantsRead { events |= Self.read }
            if task.wantsWrite { events |= Self.write }
            turn.terminal = monitor(fd, events)
        }

        // PTYTask also takes this monitor when stopping a coprocess.
        if task.hasCoprocess {
            objc_sync_enter(task)
            defer { objc_sync_exit(task) }
            if let child = task.coprocess {
                turn.coprocess = child
                if child.wantToRead(), task.writeBufferHasRoom {
                    turn.input = monitor(child.readFileDescriptor, Self.read)
                }
                if child.wantToWrite() {
                    turn.output = monitor(child.writeFileDescriptor, Self.write)
                }
                if child.eof { immediate = true }
            }
        }
        if turn.terminal != nil || turn.replay || turn.coprocess != nil {
            turns.append(turn)
        }
    }

    mutating func wait(timeout: Int32) -> Bool {
        let delay: Int32 = immediate ? 0 : timeout
        let result = descriptors.withUnsafeMutableBufferPointer { fds in
            poll(fds.baseAddress, nfds_t(fds.count), delay)
        }
        if result < 0, errno != EINTR {
            DLog("Task poll failed with error \(errno)")
        }
        return result > 0 || (result == 0 && immediate)
    }

    func deliver(onExit: (pid_t) -> Void) {
        if let wakeIndex, descriptors[wakeIndex].revents & Self.read != 0 {
            let fd = descriptors[wakeIndex].fd
            withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 256) { bytes in
                while Darwin.read(fd, bytes.baseAddress, bytes.count) > 0 {}
            }
        }
        for turn in turns {
            let entry = turn.registration
            let task = entry.task
            guard entry.stillOwns(turn.fd) else { continue }
            if turn.replay {
                if task.wantsRead { task.processRead() }
            } else if let index = turn.terminal {
                let result = descriptors[index].revents
                // HUP can be reported with unread data. Reading until EOF on
                // successive turns preserves the last full block of output.
                if result & (Self.read | Self.end) != 0, task.wantsRead {
                    task.processRead()
                } else if result & Self.end != 0, task.wantsWrite {
                    task.brokenPipe()
                }
                if result & Self.write != 0, result & Self.end == 0,
                   entry.stillOwns(turn.fd), task.wantsWrite {
                    task.processWrite()
                }
            }

            if let child = turn.coprocess, entry.stillOwns(turn.fd), !task.hasBrokenPipe {
                deliverCoprocess(child, turn: turn, onExit: onExit)
            }
        }
    }

    private func deliverCoprocess(_ child: Coprocess, turn: Turn, onExit: (pid_t) -> Void) {
        let task = turn.registration.task
        objc_sync_enter(task)
        defer { objc_sync_exit(task) }
        guard task.coprocess === child else { return }
        if let index = turn.input, !child.eof, descriptors[index].fd == child.readFileDescriptor,
           descriptors[index].revents & (Self.read | Self.end) != 0 {
            _ = child.read()
            if let buffer = child.inputBuffer, buffer.length > 0 {
                task.write(buffer as Data, coprocess: true)
                buffer.length = 0
            }
        }
        if let index = turn.output, !child.eof, descriptors[index].fd == child.writeFileDescriptor,
           descriptors[index].revents & (Self.write | Self.end) != 0 {
            _ = child.write()
        }
        if child.eof {
            let pid = child.pid
            child.terminate()
            task.coprocess = nil
            onExit(pid)
        }
    }
}

/// One reader for all PTYs. Only the registry and pending waitpid set are
/// shared. No callbacks, system reads or task property access under its lock.
@objc final class TaskNotifier: NSObject {
    @objc static let sharedInstance: TaskNotifier = {
        let reader = TaskNotifierCreateWakeupPipe()
        if reader < 0 { RLog("No task notification pipe, retrying PTY I/O on a timer") }
        let notifier = TaskNotifier(wakeup: reader, signal: UnblockTaskNotifier)
        let thread = Thread { notifier.run() }
        thread.name = "Latterm PTY I/O"
        thread.start()
        return notifier
    }()

    /// Only the explicit quit checkpoint owns a pause. Deallocation also
    /// releases it, including when a window closes during an async save.
    final class Pause {
        private weak var owner: TaskNotifier?
        fileprivate let id = UUID()

        fileprivate init(_ owner: TaskNotifier) { self.owner = owner }
        var isCurrent: Bool { owner?.isCurrent(id) == true }
        fileprivate var isReleased: Bool { owner == nil }
        func resume() {
            owner?.resume(id)
            owner = nil
        }
        deinit { resume() }
    }

    private struct Suspension {
        let id: UUID
        let tasks: Set<ObjectIdentifier>
        let registrations: [TaskRegistration]
        var ready: (@MainActor () -> Void)?
    }

    private var suspension: Suspension?
    private let wakeup: Int32
    private let signal: () -> Void
    private let lock = NSLock()
    private var entries = [TaskRegistration]()
    private var waiting = Set<pid_t>()
    private var pollSet = TaskPollSet()

    init(wakeup: Int32, signal: @escaping () -> Void) {
        self.wakeup = wakeup
        self.signal = signal
    }

    /// Stop at the next turn boundary. Any read already in progress,
    /// including a replay cursor update, finishes before ready runs.
    /// No changes to the user's own pause or copy-mode state.
    @MainActor
    func pause(_ tasks: Set<ObjectIdentifier>, ready: @escaping @MainActor () -> Void) -> Pause? {
        guard !tasks.isEmpty else { return nil }
        let pause = Pause(self)
        let started = lock.withLock {
            guard suspension == nil else { return false }
            let matches = entries.filter { tasks.contains(ObjectIdentifier($0.task)) }
            guard matches.count == tasks.count else { return false }
            suspension = Suspension(id: pause.id, tasks: tasks, registrations: matches) { [weak pause] in
                guard pause?.isReleased == false else { return }
                ready()
            }
            return true
        }
        guard started else { return nil }
        signal()
        return pause
    }

    private func isCurrent(_ id: UUID) -> Bool {
        lock.withLock {
            guard let suspension, suspension.id == id else { return false }
            return suspension.registrations.allSatisfy(\.isValid)
        }
    }

    private func resume(_ id: UUID) {
        // Release registrations and the callback outside the lock.
        let previous = lock.withLock { () -> Suspension? in
            guard let current = suspension, current.id == id else { return nil }
            suspension = nil
            return current
        }
        if previous != nil { signal() }
    }

    @objc(registerTask:)
    func register(_ task: any iTermTask) {
        let inserted = lock.withLock {
            guard !entries.contains(where: { $0.task === task }) else { return false }
            entries.append(TaskRegistration(task))
            return true
        }
        guard inserted else { return }
        signal()
        DispatchQueue.main.async { [weak task] in task?.didRegister() }
    }

    @objc(deregisterTask:)
    func deregister(_ task: any iTermTask) {
        deregister(task, ifCurrent: nil)
    }

    private func deregister(_ task: any iTermTask, ifCurrent registration: TaskRegistration?) {
        let pid = task.pidToWaitOn
        let coprocess = task.coprocess?.pid ?? -1
        let removed = lock.withLock {
            let index = entries.firstIndex(where: { $0.task === task })
            if let registration {
                guard let index, entries[index] === registration else { return false }
            }
            if let index { entries.remove(at: index).invalidate() }
            if pid > 0 { waiting.insert(pid) }
            if coprocess > 0 { waiting.insert(coprocess) }
            return true
        }
        if removed { signal() }
    }

    @objc(waitForPid:)
    func waitForProcess(_ pid: pid_t) {
        guard pid > 0 else { return }
        _ = lock.withLock { waiting.insert(pid) }
        signal()
    }

    @objc func unblock() { signal() }

    @objc func notifyCoprocessChange() {
        NotificationCenter.default.post(name: .coprocessStatusChange, object: nil)
    }

    private func run() {
        let timeout: Int32 = wakeup < 0 ? 50 : -1
        while true {
            autoreleasepool { runOnce(timeout: timeout) }
        }
    }

    /// The timeout is zero in synchronous descriptor tests. Production waits
    /// for a kernel event unless some task has replay bytes ready to deliver.
    func runOnce(timeout: Int32) {
        let (registered, pids, onPause) = lock.withLock {
            let pids = waiting
            if !pids.isEmpty { waiting = [] }
            let ready = suspension?.ready
            if ready != nil { suspension?.ready = nil }
            let active: [TaskRegistration]
            if let suspension {
                active = entries.filter { !suspension.tasks.contains(ObjectIdentifier($0.task)) }
            } else {
                active = entries
            }
            return (active, pids, ready)
        }
        if let onPause { DispatchQueue.main.async { onPause() } }
        for pid in pids {
            var result: pid_t
            repeat {
                result = waitpid(pid, nil, WNOHANG)
            } while result < 0 && errno == EINTR
            if result == 0 || (result < 0 && errno != ECHILD) {
                _ = lock.withLock { waiting.insert(pid) }
            }
        }

        pollSet.begin(wakeup: wakeup)
        for entry in registered {
            let fd = entry.task.fd
            if fd >= 0 {
                pollSet.add(entry, fd: fd)
            } else {
                deregister(entry.task, ifCurrent: entry)
            }
        }
        guard pollSet.wait(timeout: timeout) else { return }
        var changed = false
        pollSet.deliver { pid in
            waitForProcess(pid)
            changed = true
        }
        if changed {
            DispatchQueue.main.async { [weak self] in self?.notifyCoprocessChange() }
        }
    }
}
