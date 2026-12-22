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
        var result = [TaskSession]()
        var seen = Set<String>()
        // Keep visible indexes first, then detached and windowless peers.
        // A realized peer can be present in several lookup locations.
        iTermController.sharedInstance()?.enumerateSessionLookupLocations { candidate, location, _ in
            guard let candidate else { return }
            let session = candidate.live ?? candidate
            guard seen.insert(session.guid).inserted else { return }
            result.append(TaskSession(session: session, location: location))
        }
        return result
    }
}
