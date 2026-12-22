import Foundation

/// An ephemeral view of a running workspace. The journal only keeps a GUID.
/// Rebuild this view before reading a mark or acting on a selected task.
@MainActor
struct TaskSession {
    let session: PTYSession
    let location: iTermSessionLookupLocation

    var id: String { session.guid }
    var pane: String {
        switch location {
        case .tab: return String(session.sessionId.prefix(while: { $0 != ":" }))
        case .buried: return "detached"
        default: return "peer"
        }
    }

    static func current() -> [TaskSession] {
        current(identifiedBy: \.guid)
    }

    // Queries expose a GUID once. A handoff must also see different PTYs
    // that claim the same GUID so it can reject an ambiguous snapshot.
    static func current<Key: Hashable>(identifiedBy identity: @escaping (PTYSession) -> Key) -> [TaskSession] {
        var result = [TaskSession]()
        var seen = Set<Key>()
        // Keep visible indexes first, then detached and windowless peers.
        // A realized peer can be present in several lookup locations.
        iTermController.sharedInstance()?.enumerateSessionLookupLocations { candidate, location, _ in
            guard let candidate else { return }
            let session = candidate.live ?? candidate
            guard seen.insert(identity(session)).inserted else { return }
            result.append(TaskSession(session: session, location: location))
        }
        return result
    }
}

extension PTYSession {
    @MainActor
    @objc func taskDidChangeAttachment(_ attached: Bool) {
        let journal = TaskEventJournal.shared
        guard !passwordInput, !exited else {
            journal.changed(guid)
            return
        }
        let history = PTYSessionCommandOutput(session: self)
        var entry: TaskEventJournal.Entry
        switch history.status() {
        case .running(let id):
            entry = .init(sessionID: guid, state: .running, commandID: id)
        case .completed(let id, let code):
            entry = .init(sessionID: guid, state: .completed, commandID: id, exitCode: code)
        case .idle:
            entry = .init(sessionID: guid, state: .idle)
        case .unavailable, .notRetained:
            entry = .init(sessionID: guid, state: .unavailable)
        }
        entry.atShellPrompt = history.atShellPrompt
        entry.attachment = attached ? .attached : .detached
        journal.append(entry)
    }
}
