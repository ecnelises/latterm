import Foundation

/// One Undo Close entry can contain many panes with different expiry times.
/// Keep the original layout for matching intact tabs and prune only the tasks
/// that can no longer be revived.
@MainActor
@objc final class SessionCloseHistory: NSObject {
    private var pending = [iTermRestorableSession]()
    private var entries = [iTermRestorableSession]()

    @objc var current: iTermRestorableSession? { pending.last }
    @objc var canUndo: Bool { !entries.isEmpty }

    /// Terminating a task can call removeSession while shutdown is in progress.
    @objc var sessions: [PTYSession] { entries.flatMap { $0.sessions ?? [] } }

    @objc func add(_ entry: iTermRestorableSession) {
        guard pending.isEmpty, entry.sessions?.isEmpty == false else { return }
        entries.append(entry)
    }

    @objc func begin(_ group: iTermRestorableSession) {
        pending.append(group)
    }

    @objc func commit() {
        guard let group = pending.popLast() else {
            it_assert(false, "Unbalanced Undo Close group")
            return
        }
        if group.sessions?.isEmpty == false { entries.append(group) }
    }

    @objc func pop() -> iTermRestorableSession? { entries.popLast() }

    @objc func removeSession(_ session: PTYSession) {
        // A non-undoable pane can stop synchronously during a grouped close.
        // Keep an empty pending group on the stack until its matching commit.
        for group in pending { remove(session, from: group) }
        entries.removeAll { entry in
            remove(session, from: entry)
            return entry.sessions?.isEmpty != false
        }
    }

    private func remove(_ session: PTYSession, from entry: iTermRestorableSession) {
        guard let sessions = entry.sessions, sessions.contains(where: { $0 === session }) else { return }
        entry.sessions = sessions.filter { $0 !== session }
    }
}
