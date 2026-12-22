import Foundation

/// Process-local, bounded metadata for the CLI and task timeline. No screens,
/// marks, command text, working directories or output are retained here.
@MainActor
final class TaskEventJournal: NSObject {
    static let shared = TaskEventJournal()
    static let didChange = Notification.Name("LattermTaskEventsDidChange")

    struct Entry {
        let sessionID: String
        let state: LattermQuery.State
        var commandID: String?
        var exitCode: Int?
        var atShellPrompt = false
        var date = Date()
        var duration: TimeInterval?
        var attachment: Attachment?
        fileprivate(set) var lastVisibleIndex: Int?
        enum Attachment { case detached, attached }
        let cursor = UUID().uuidString
    }

    struct Page {
        let entries: [Entry]
        let cursor: String
        let gap: Bool
        let hasMore: Bool
    }

    private let capacity: Int
    private var entries = [Entry]()
    private var head = 0
    // A reader positioned exactly one entry before the oldest retained
    // record has not lost anything. Keep that boundary even after wrapping.
    private var boundary = UUID().uuidString
    private var revision: UInt64 = 0
    private var pendingChanges = [String: UInt64]()
    private var waiters = [UUID: Waiter]()
    private var visibleIndices = [String: Int]()
    private let waiterLimit: Int

    init(capacity: Int = 2_048, waiterLimit: Int = 32) {
        self.capacity = max(1, capacity)
        self.waiterLimit = waiterLimit
    }

    var cursor: String { entries.isEmpty ? boundary : entry(at: entries.count - 1).cursor }

    private func entry(at offset: Int) -> Entry {
        entries[(head + offset) % capacity]
    }

    /// A pane can disappear before the main queue resumes a workspace watch.
    /// Remember only its previously published identifier and display index.
    /// Never enumerate windows or read the screen from a teardown callback.
    func observeWorkspace(_ indices: [String: Int]) {
        visibleIndices = indices
    }

    func append(_ event: Entry) {
        var entry = event
        if entry.state == .exited {
            entry.lastVisibleIndex = visibleIndices.removeValue(forKey: entry.sessionID)
        }
        if entries.count < capacity {
            entries.append(entry)
        } else {
            boundary = entries[head].cursor
            entries[head] = entry
            head = (head + 1) % capacity
        }
        changed(entry.sessionID)
    }

    /// Without a cursor, read the newest matching entries in chronological
    /// order. With one, page forwards without skipping the unread tail.
    func page(after anchor: String?, limit: Int, matching include: (Entry) -> Bool) -> Page {
        let limit = max(1, limit)
        var start = 0
        var gap = false
        if let anchor, anchor != boundary {
            if let i = entries.indices.reversed().first(where: { entry(at: $0).cursor == anchor }) {
                start = i + 1
            } else {
                gap = true
            }
        }
        var result = [Entry]()
        if anchor == nil || gap {
            for index in entries.indices.reversed() {
                let item = entry(at: index)
                guard include(item) else { continue }
                result.append(item)
                if result.count == limit { break }
            }
            return Page(entries: result.reversed(), cursor: cursor, gap: gap, hasMore: false)
        }
        for index in start..<entries.count {
            let item = entry(at: index)
            guard include(item) else { continue }
            if result.count == limit, let last = result.last {
                return Page(entries: result, cursor: last.cursor, gap: false, hasMore: true)
            }
            result.append(item)
        }
        return Page(entries: result, cursor: cursor, gap: false, hasMore: false)
    }

    /// Shell side effects may run with the mutation thread paused. Never
    /// reenter the screen, refresh AppKit or resume Apple events inline.
    func changed(_ sessionID: String) {
        let schedule = pendingChanges.isEmpty
        revision &+= 1
        pendingChanges[sessionID] = revision
        guard schedule else { return }
        DispatchQueue.main.async { [weak self] in self?.flushChanges() }
    }

    private func flushChanges() {
        let changed = pendingChanges
        pendingChanges.removeAll(keepingCapacity: true)
        let ready = waiters.compactMap { id, waiter -> UUID? in
            let lastChange = waiter.sessionID.map { changed[$0] ?? 0 } ?? revision
            return lastChange > waiter.revision ? id : nil
        }
        for id in ready { finish(id) }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private struct Waiter {
        let sessionID: String?
        let revision: UInt64
        let timer: DispatchWorkItem
        let resume: () -> Void
    }

    /// Single-shot long polls. The delivery and timeout paths consume the
    /// same token. A disconnected client can only occupy a slot until expiry.
    var canWait: Bool { waiters.count < waiterLimit }

    @discardableResult
    func wait(sessionID: String?, milliseconds: Int, resume: @escaping () -> Void) -> Bool {
        guard canWait, (1...LattermQuery.heartbeatMilliseconds).contains(milliseconds) else { return false }
        let id = UUID()
        let timer = DispatchWorkItem { [weak self] in self?.finish(id) }
        waiters[id] = Waiter(sessionID: sessionID, revision: revision, timer: timer, resume: resume)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: timer)
        return true
    }

    private func finish(_ id: UUID) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timer.cancel()
        waiter.resume()
    }
}
