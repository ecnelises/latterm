import AppKit

/// Identities only. A saved layout or an identical command in a replacement
/// pane is insufficient to recover an existing PTY.
struct SessionHandoff: Equatable {
    struct Job: Hashable {
        let guid: String
        let identity: MultiServerJobIdentity
        var pid: pid_t { identity.pid }
        let window: String?  // nil for a detached session

        init?(guid: String, identifier: Any?, window: String?) {
            guard !guid.isEmpty, window?.isEmpty != true,
                  let identifier = identifier as? PTYTab.Arrangement,
                  let identity = MultiServerJobIdentity(restorationIdentifier: identifier) else { return nil }
            self.guid = guid
            self.identity = identity
            self.window = window
        }
    }

    private let jobs: Set<Job>

    init?(_ jobs: [Job]) {
        guard !jobs.isEmpty, Set(jobs.map(\.guid)).count == jobs.count,
              Set(jobs.map(\.pid)).count == jobs.count else { return nil }
        self.jobs = Set(jobs)
    }

    @MainActor
    static func current() -> SessionHandoff? {
        snapshot()?.handoff
    }

    @MainActor
    static func snapshot() -> (handoff: SessionHandoff, sessions: [PTYSession])? {
        var sessions = [PTYSession]()
        var jobs = [Job]()
        for pane in TaskSession.current(identifiedBy: ObjectIdentifier.init) {
            let session = pane.session
            guard !session.exited, !session.isArchive else { continue }
            let window: String?
            switch pane.location {
            case .tab:
                guard let terminal = iTermController.sharedInstance()?.terminal(with: session),
                      !terminal.isHotKeyWindow() else { return nil }
                guard let guid = terminal.terminalGuid else { return nil }
                window = guid
            case .buried:
                window = nil
            default:
                return nil
            }
            let task = session.shell
            guard !session.isTmuxClient, !session.isTmuxGateway,
                  !task.hasBrokenPipe(), task.isSessionRestorationPossible,
                  let job = Job(guid: pane.id, identifier: task.sessionRestorationIdentifier, window: window),
                  job.pid == task.pid else { return nil }
            jobs.append(job)
            sessions.append(session)
        }
        guard let handoff = SessionHandoff(jobs) else { return nil }
        return (handoff, sessions)
    }

    /// Walk the same branches as window and background restoration. Do not
    /// materialize scrollback or match unrelated GUIDs in saved arrangements.
    func matches(_ record: iTermEncoderGraphRecord) -> Bool {
        var remaining = jobs
        let expected = Set(jobs.map(\.guid))
        func accept(_ guid: Any?, identifier: Any?, window: String?) -> Bool {
            guard let guid = guid as? String, expected.contains(guid) else { return identifier == nil }
            guard let job = Job(guid: guid, identifier: identifier, window: window) else { return false }
            return remaining.remove(job) != nil
        }

        for window in record.recordArray(withKey: "windows") ?? [] {
            for tab in window.recordArray(withKey: TERMINAL_ARRANGEMENT_TABS) ?? [] {
                guard let root = tab.childRecord(withKey: TAB_ARRANGEMENT_ROOT, identifier: "") else { return false }
                var pending = [root]
                while let node = pending.popLast() {
                    if node.pod[TAB_ARRANGEMENT_VIEW_TYPE] as? String == VIEW_TYPE_SPLITTER {
                        pending += node.recordArray(withKey: SUBVIEWS) ?? []
                        continue
                    }
                    guard var pane = node.childRecord(withKey: TAB_ARRANGEMENT_SESSION, identifier: "") else { return false }
                    while let live = pane.childRecord(withKey: SESSION_ARRANGEMENT_LIVE_SESSION, identifier: "") {
                        pane = live
                    }
                    guard accept(pane.pod[SESSION_ARRANGEMENT_GUID],
                                 identifier: PTYSession.restorationServer(in: pane.pod),
                                 window: window.identifier) else { return false }
                }
            }
        }

        let app = record.childRecord(withKey: "app", identifier: "")
        let background = app?.pod[iTermBuriedSessionState] as? [[String: Any]] ?? []
        for group in background {
            guard let tuples = group["sessionFrameTuples"] as? [[Any]] else { return false }
            for tuple in tuples {
                guard tuple.count == 2, let pane = tuple[1] as? PTYTab.Arrangement,
                      accept(pane[SESSION_ARRANGEMENT_GUID], identifier: PTYSession.restorationServer(in: pane),
                             window: nil) else { return false }
            }
        }
        return remaining.isEmpty
    }
}
