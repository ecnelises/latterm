import Foundation

/// One row per retained command. The history owns labels and output ranges,
/// the journal supplies completion times (including D without another A).
/// A row never owns the session, view or mark it describes.
struct TaskTimeline {
    enum Scope: Int, CaseIterable {
        case all, running, failed, background

        var title: String {
            switch self {
            case .all: return NSLocalizedString("All", comment: "Task filter")
            case .running: return NSLocalizedString("Running", comment: "Task filter")
            case .failed: return NSLocalizedString("Failed", comment: "Task filter")
            case .background: return NSLocalizedString("In Background", comment: "Task filter")
            }
        }
    }

    struct Key: Hashable {
        let sessionID: String
        let commandID: String?
    }

    struct Row: Equatable {
        let key: Key
        let title: String
        let source: String
        let background: Bool
        let canDetach: Bool
        let state: LattermQuery.State
        var exitCode: Int?
        var date: Date?
        var duration: TimeInterval?
        var hasOutput = false

        var failed: Bool { state == .completed && (exitCode ?? 0) != 0 }

        /// Only generated UUIDs cross the copy boundary. In particular,
        /// never interpolate terminal-supplied titles, paths or shell input.
        var cliQuery: String? {
            guard let sessionID = UUID(uuidString: key.sessionID),
                  let commandID = key.commandID.flatMap(UUID.init(uuidString:)) else { return nil }
            let operation: String
            switch state {
            case .running: operation = "wait"
            case .completed where hasOutput: operation = "output"
            default: return nil
            }
            return "latterm \(operation) --session \(sessionID.uuidString) --command \(commandID.uuidString) --json"
        }

        var label: String {
            switch state {
            case .running: return Scope.running.title
            case .completed:
                guard let exitCode else { return NSLocalizedString("Completed", comment: "Unknown exit code") }
                if exitCode == 0 { return NSLocalizedString("Succeeded", comment: "Zero exit code") }
                return String(format: NSLocalizedString("Exit %ld", comment: "Nonzero exit code"), exitCode)
            case .idle: return NSLocalizedString("At prompt", comment: "Shell waiting for input")
            case .exited: return NSLocalizedString("Exited", comment: "Session exited")
            case .restricted: return NSLocalizedString("Private", comment: "Password input")
            case .unavailable: return NSLocalizedString("No marks", comment: "No shell command marks")
            }
        }

        func matches(_ scope: Scope, search: String) -> Bool {
            switch scope {
            case .running where state != .running: return false
            case .failed where !failed: return false
            case .background where !background: return false
            default: break
            }
            return search.isEmpty || title.localizedStandardContains(search) ||
                source.localizedStandardContains(search) || label.localizedStandardContains(search)
        }
    }

    @MainActor
    static func rows(in sessions: [TaskSession], journal: TaskEventJournal) -> [Row] {
        let page = journal.page(after: nil, limit: .max) { $0.commandID != nil && $0.attachment == nil }
        var timing = [Key: TaskEventJournal.Entry]()
        for entry in page.entries {
            timing[Key(sessionID: entry.sessionID, commandID: entry.commandID)] = entry
        }
        var result = [Row]()
        let limit = min(128, max(1, 2_048 / max(1, sessions.count)))
        for pane in sessions {
            let session = pane.session
            let background = pane.location == .buried
            let location: String
            switch pane.location {
            case .tab:
                if let tab = session.delegate, let window = tab.realParentWindow(),
                   let index = tab.sessions().firstIndex(where: { $0 === session }) {
                    let format = NSLocalizedString("Window %ld · Tab %ld · Pane %ld", comment: "Task location")
                    location = String(format: format, Int(window.number()) + 1, Int(tab.number()) + 1, index + 1)
                } else {
                    location = pane.pane
                }
            case .buried: location = Scope.background.title
            default: location = NSLocalizedString("Workgroup", comment: "Hidden peer session")
            }
            let shell = Key(sessionID: pane.id, commandID: nil)
            guard !session.passwordInput else {
                result.append(Row(key: shell, title: NSLocalizedString("Private session", comment: "Password input"),
                                  source: location, background: background, canDetach: false, state: .restricted))
                continue
            }
            let name = clean(session.name.removingHTMLFromTabTitleIfNeeded())
            let canDetach = pane.location == .tab && session.canMoveToBackground
            let history = PTYSessionCommandOutput(session: session)
            let commands = history.recentTasks(limit: limit)
            if commands.isEmpty {
                let title = name.isEmpty ? NSLocalizedString("Session", comment: "") : name
                let state: LattermQuery.State = session.exited ? .exited : history.atShellPrompt ? .idle : .unavailable
                result.append(Row(key: shell, title: title, source: location, background: background,
                                  canDetach: canDetach, state: state))
                continue
            }
            let source = name.isEmpty ? location : "\(location)  ·  \(name)"
            for command in commands {
                let key = Key(sessionID: pane.id, commandID: command.id)
                let event = timing[key]
                let duration = command.start.flatMap { start in command.end.map { max(0, $0.timeIntervalSince(start)) } }
                let state: LattermQuery.State = command.running ? (session.exited ? .exited : .running) : .completed
                result.append(Row(key: key, title: clean(command.title), source: source,
                                  background: background, canDetach: canDetach, state: state,
                                  exitCode: command.exitCode, date: event?.date ?? command.end ?? command.start,
                                  duration: event?.duration ?? duration, hasOutput: command.hasOutput))
            }
        }
        // Stable ordering keeps panes in index order when there are no marks.
        return result.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    private static func clean(_ title: String) -> String {
        String(title.prefix(200)).components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
