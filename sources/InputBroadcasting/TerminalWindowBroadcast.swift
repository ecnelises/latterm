import AppKit

/// Resolve membership against this window's live panes. Only custom groups and
/// explicit senders need stable IDs across tab changes and pane restoration.
@MainActor
@objc final class TerminalWindowBroadcast: NSObject {
    private weak var terminal: PseudoTerminal?
    private var mode = BroadcastMode.BROADCAST_OFF
    private var groups = [Set<String>]()
    private var sources = Set<String>()

    @objc init(terminal: PseudoTerminal) {
        self.terminal = terminal
    }

    private var sessions: [PTYSession] { terminal?.allSessions() ?? [] }
    private var currentTab: PTYTab? { terminal?.currentTab() }

    @objc var broadcastMode: BroadcastMode {
        get {
            if mode == .BROADCAST_TO_ALL_PANES && currentTab?.isBroadcasting != true { return .BROADCAST_OFF }
            return mode
        }
        set {
            let previous = broadcastMode
            if previous == newValue {
                if previous == .BROADCAST_TO_ALL_PANES {
                    currentTab?.isBroadcasting = false
                    didChange()
                }
                return
            }
            if previous == .BROADCAST_OFF && newValue != .BROADCAST_OFF {
                let choice = iTermWarning.show(withTitle: "Keyboard input will be sent to \(destinations(newValue)).",
                                               actions: ["OK", "Cancel"],
                                               identifier: "NoSyncSuppressBroadcastInputWarning",
                                               silenceable: .kiTermWarningTypePermanentlySilenceable,
                                               window: terminal?.window)
                guard choice == .kiTermWarningSelection0 else { return }
            }
            if newValue == .BROADCAST_TO_ALL_PANES {
                currentTab?.isBroadcasting = true
            } else {
                clearTabFlags()
            }
            mode = newValue
            didChange()
        }
    }

    private func destinations(_ mode: BroadcastMode) -> String {
        switch mode {
        case .BROADCAST_TO_ALL_TABS:
            let count = sessions.count
            return count < 2 ? "all panes in all tabs in this window" : "\(count) panes across all tabs in this window"
        case .BROADCAST_TO_ALL_PANES:
            let count = currentTab?.sessions()?.filter { !$0.exited }.count ?? 0
            return count < 2 ? "all panes in the current tab" : "\(count) panes in the current tab"
        default:
            return "multiple sessions"
        }
    }

    private func clearTabFlags() {
        for tab in terminal?.tabs() ?? [] where tab.isBroadcasting { tab.isBroadcasting = false }
    }

    @objc func setGroups(_ proposed: [[PTYSession]]) {
        // Preserve input order so the first valid group wins an overlap.
        var available = Set(sessions)
        var result = [Set<String>]()
        for group in proposed {
            let members = available.intersection(group)
            guard members.count > 1 else { continue }
            result.append(Set(members.map(\.guid)))
            available.subtract(members)
        }
        if result.isEmpty && mode == .BROADCAST_OFF { return }
        applyGroups(result)
    }

    private func applyGroups(_ result: [Set<String>]) {
        clearTabFlags()
        groups = result
        mode = groups.isEmpty ? .BROADCAST_OFF : .BROADCAST_CUSTOM
        didChange()
    }

    @objc func toggleSession(_ session: PTYSession?) {
        guard let session, sessions.contains(session) else { return }
        let id = session.guid
        let current = terminal?.currentSession()
        var result: [Set<String>]
        switch broadcastMode {
        case .BROADCAST_TO_ALL_TABS:
            result = [Set(sessions.map(\.guid))]
        case .BROADCAST_TO_ALL_PANES:
            result = [Set((currentTab?.sessions() ?? []).map(\.guid))]
        case .BROADCAST_CUSTOM:
            result = groups
        default:
            result = []
        }
        if let index = result.firstIndex(where: { $0.contains(id) }) {
            result[index].remove(id)
            if result[index].count < 2 { result.remove(at: index) }
        } else if result.isEmpty {
            // Focus-follows-mouse needs a singleton while the user picks a second pane.
            result = [[id, current?.guid ?? id]]
        } else {
            let index = current.flatMap { pane in result.firstIndex { $0.contains(pane.guid) } } ?? 0
            result[index].insert(id)
        }
        applyGroups(result)
    }

    // A delayed write can originate in a background tab. Never resolve it
    // against the selected tab, even if both tabs currently broadcast.
    private func members(of session: PTYSession?) -> [PTYSession] {
        guard mode != .BROADCAST_OFF, let session else { return [] }
        let candidates: [PTYSession]
        switch mode {
        case .BROADCAST_TO_ALL_TABS:
            candidates = sessions
        case .BROADCAST_TO_ALL_PANES:
            guard let tab = terminal?.tab(for: session), tab.isBroadcasting,
                  terminal?.tabs()?.contains(tab) == true else { return [] }
            candidates = tab.sessions() ?? []
        case .BROADCAST_CUSTOM:
            guard let group = groups.first(where: { $0.contains(session.guid) }) else { return [] }
            candidates = sessions.filter { group.contains($0.guid) }
        default:
            return []
        }
        return candidates.contains(session) ? candidates : []
    }

    private func allows(_ sender: String, in group: [PTYSession]) -> Bool {
        guard group.contains(where: { $0.guid == sender }) else { return false }
        return sources.isEmpty || sources.contains(sender) || !group.contains { sources.contains($0.guid) }
    }

    @objc func includes(_ session: PTYSession?, from sender: String?) -> Bool {
        let group = members(of: session)
        guard let sender else { return !group.isEmpty }
        return allows(sender, in: group)
    }

    @objc func isSource(_ session: PTYSession?) -> Bool {
        guard let session, sources.contains(session.guid) else { return false }
        return !members(of: session).isEmpty
    }

    @objc func toggleSource() {
        guard let session = terminal?.currentSession() else { return }
        let group = members(of: session)
        guard !group.isEmpty else { return }
        let wasSource = sources.contains(session.guid)
        sources.subtract(group.map(\.guid))
        if !wasSource { sources.insert(session.guid) }
        didChange()
    }

    @objc var currentGroup: [PTYSession] { members(of: terminal?.currentSession()) }

    @objc func recipients(for sender: PTYSession) -> [PTYSession] {
        guard mode != .BROADCAST_OFF, !sender.exited else { return [] }
        let group = members(of: sender)
        guard allows(sender.guid, in: group) else { return [] }
        return group.filter { !$0.exited && !$0.isTmuxGateway }
    }

    private func didChange() {
        guard let terminal else { return }
        for session in sessions { session.view?.needsDisplay = true }
        terminal.refreshTerminal(nil)
        terminal.setDimmingForSessions()
        NotificationCenter.default.post(name: Notification.Name("iTermWindowBecameKey"), object: terminal)
        terminal.setWindowTitle()
        NotificationCenter.default.post(name: .iTermBroadcastDomainsDidChange, object: nil)
    }
}
