import AppKit

/// A saved arrangement launches jobs. Undo Close must only reattach the
/// in-memory sessions it was given, even when part of the layout has expired.
@MainActor
struct TerminalWindowTabRestoration {
    typealias Arrangement = PTYTab.Arrangement
    typealias SessionMap = [String: PTYSession]

    struct Tab {
        let layout: Arrangement
        let sessions: SessionMap?
    }

    let tabs: [Tab]
    let unplacedSessions: [PTYSession]

    init?(_ arrangement: Arrangement, sessions: [PTYSession]?) {
        guard let layouts = arrangement[TERMINAL_ARRANGEMENT_TABS] as? [Arrangement],
              !layouts.isEmpty else { return nil }
        var result = [Tab]()
        var claimed = Set<ObjectIdentifier>()
        var savedGUIDs = Set<String>()
        for layout in layouts {
            let map: SessionMap?
            if let sessions {
                // Different tabs can have different undo deadlines. An expired
                // pane in one tab must not flatten every other split tree.
                guard let matched = PTYTab.sessionMap(withArrangement: layout, sessions: sessions),
                      PTYTab.canRestoreLayout(layout, sessions: matched) else { continue }
                for pane in matched.values {
                    guard claimed.insert(ObjectIdentifier(pane)).inserted else { return nil }
                }
                map = matched
            } else {
                // During startup a session can adopt its saved identity. Do
                // not let a second tab take the same ID or its saved contents.
                guard let guids = PTYTab.validatedSessionGUIDs(in: layout),
                      savedGUIDs.isDisjoint(with: guids) else { return nil }
                savedGUIDs.formUnion(guids)
                map = nil
            }
            result.append(Tab(layout: layout, sessions: map))
        }
        guard !result.isEmpty else { return nil }
        tabs = result
        unplacedSessions = (sessions ?? []).filter { !claimed.contains(ObjectIdentifier($0)) }
    }

    static func revivableSessions(_ sessions: [PTYSession]) -> [PTYSession] {
        var seen = Set<ObjectIdentifier>()
        return sessions.filter { seen.insert(ObjectIdentifier($0)).inserted && $0.revive() }
    }

    static func insertionIndex(after predecessors: [NSNumber], among tabs: [PTYTab]) -> Int32 {
        let ids = Set(predecessors.map(\.int32Value))
        guard let index = tabs.lastIndex(where: { ids.contains($0.uniqueId) }) else { return 0 }
        return Int32(index + 1)
    }
}

@MainActor
extension PseudoTerminal {
    private var reservedTabGUIDs: Set<String> {
        Set((tabs() ?? []).compactMap { $0.stringUniqueIdentifier() })
    }

    /// If the saved tree is stale, keep every surviving pane accessible,
    /// without moving any pane already attached to a tab in this window.
    private func addUnplacedSessions(_ sessions: [PTYSession]) {
        var placed = Set((allSessions() ?? []).map(ObjectIdentifier.init))
        for session in sessions where placed.insert(ObjectIdentifier(session)).inserted {
            addRevivedSession(session)
        }
    }

    @objc(restoreSavedTabs:named:sessions:partialAttachments:largeContentProvider:)
    func restoreSavedTabs(_ arrangement: PTYTab.Arrangement, named name: String?, sessions: [PTYSession]?,
                          partialAttachments: PTYTab.Arrangement?, largeContentProvider: iTermLargeContentProvider?) -> Bool {
        guard !closing else { return false }
        // Validate the whole tree before launching the first job. In particular,
        // a nil map for an undo operation would otherwise launch a second shell.
        guard let plan = TerminalWindowTabRestoration(arrangement, sessions: sessions) else {
            if let sessions, !sessions.isEmpty {
                addUnplacedSessions(sessions)
                updateUseTransparency()
                return true
            }
            return false
        }
        var options = PTYTab.Arrangement()
        if arrangement[TERMINAL_ARRANGEMENT_ARCHIVE] != nil { options[PTYSessionArrangementOptionsArchive] = true }
        if let largeContentProvider { options[PTYSessionArrangementOptionsLargeContentProvider] = largeContentProvider }
        for tab in plan.tabs {
            guard openTab(tab.layout, named: name, hasFlexibleView: false, viewMap: nil,
                          sessionMap: tab.sessions, partialAttachments: partialAttachments,
                          options: options.isEmpty ? nil : options) != nil else {
                if let sessions {
                    addUnplacedSessions(sessions)
                    updateUseTransparency()
                    return true
                }
                return false
            }
        }
        if !plan.unplacedSessions.isEmpty { addUnplacedSessions(plan.unplacedSessions) }
        updateUseTransparency()
        return true
    }

    @discardableResult
    @objc(openTabWithArrangement:named:hasFlexibleView:viewMap:sessionMap:partialAttachments:options:)
    func openTab(_ arrangement: PTYTab.Arrangement, named name: String?, hasFlexibleView: Bool,
                 viewMap: [NSNumber: SessionView]?, sessionMap: [String: PTYSession]?,
                 partialAttachments: PTYTab.Arrangement?, options: PTYTab.Arrangement?) -> PTYTab? {
        guard let tab = PTYTab.restored(arrangement: arrangement, name: name, terminal: self,
                                        flexible: hasFlexibleView, viewMap: viewMap, sessionMap: sessionMap,
                                        tmuxController: nil, partialAttachments: partialAttachments,
                                        reservedTabGUIDs: reservedTabGUIDs, options: options),
              tab.sessionViews()?.isEmpty == false else { return nil }
        if hasFlexibleView {
            append(tab)
        } else {
            addTab(atAutomaticallyDeterminedLocation: tab)
        }
        tab.didAdd(to: self, arrangement: arrangement)
        return tab
    }

    @objc(restorePanesInTab:arrangement:sessions:revive:)
    func restorePanes(in tab: PTYTab, arrangement: PTYTab.Arrangement, sessions: [PTYSession], revive: Bool) {
        guard tabs()?.contains(where: { $0 === tab }) == true else { return }
        let returning = revive ? TerminalWindowTabRestoration.revivableSessions(sessions) : sessions
        guard !returning.isEmpty else { return }
        let existing = tab.sessions() ?? []
        let active = tab.activeSession
        let all = returning + existing
        // Users can split another pane after closing one. A stale saved tree
        // must never replace a live pane added in the meantime.
        guard let map = PTYTab.sessionMap(withArrangement: arrangement, sessions: all),
              Set(map.values.map(ObjectIdentifier.init)) == Set(all.map(ObjectIdentifier.init)),
              PTYTab.canRestoreLayout(arrangement, sessions: map) else {
            addUnplacedSessions(returning)
            return
        }
        // Unzoom while all original views still belong to this tab. Doing
        // this after restoring would pull them out of the temporary tree.
        if tab.isMaximized { tab.unmaximize() }
        guard let temporary = PTYTab.restored(arrangement: arrangement, name: nil, terminal: nil,
                                              flexible: false, viewMap: nil, sessionMap: map,
                                              tmuxController: nil, partialAttachments: nil,
                                              reservedTabGUIDs: reservedTabGUIDs, options: nil) else {
            addUnplacedSessions(returning)
            return
        }
        tab.replaceContents(with: temporary)
        _ = tab.updatePaneTitles()
        tab.activeSession = nil
        tab.activeSession = active
    }

    @objc(restoreClosedTab:uniqueId:sessions:predecessors:)
    func restoreClosedTab(_ arrangement: PTYTab.Arrangement, uniqueId: Int32,
                          sessions: [PTYSession], predecessors: [NSNumber]?) {
        let revived = TerminalWindowTabRestoration.revivableSessions(sessions)
        guard !revived.isEmpty else { return }
        guard let map = PTYTab.sessionMap(withArrangement: arrangement, sessions: revived),
              map.count == revived.count, PTYTab.canRestoreLayout(arrangement, sessions: map),
              let tab = PTYTab.restored(arrangement: arrangement, name: nil, terminal: self,
                                        flexible: false, viewMap: nil, sessionMap: map,
                                        tmuxController: nil, partialAttachments: nil,
                                        reservedTabGUIDs: reservedTabGUIDs, options: nil) else {
            addUnplacedSessions(revived)
            return
        }
        tab.uniqueId = uniqueId
        let index = TerminalWindowTabRestoration.insertionIndex(after: predecessors ?? [], among: tabs() ?? [])
        insert(tab, at: index)
        tab.didAdd(to: self, arrangement: arrangement)
    }
}
