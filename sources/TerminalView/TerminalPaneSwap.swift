import AppKit

/// Handles pane swaps (sibling, cross-tab, and buried peer) plus tab-content
/// adoption while keeping split delegates, view-to-session maps, and session
/// delegates consistent before fitting or firing notifications.
@MainActor
@objc final class TerminalPaneSwap: NSObject {
    @objc(swapSession:withSession:inTab:map:otherTab:otherMap:)
    static func swap(_ session1: PTYSession,
                     with session2: PTYSession,
                     in tab1: PTYTab,
                     map map1: NSMapTable<SessionView, PTYSession>,
                     otherTab tab2: PTYTab?,
                     otherMap map2: NSMapTable<SessionView, PTYSession>?) {
        RLog("swapSession:\(session1) withSession:\(session2)")
        guard session1 !== session2, session1.delegate === tab1, let tab2, let map2 else { return }
        if tab1.isMaximized {
            tab1.unmaximize()
        }
        if tab2 !== tab1 && tab2.isMaximized {
            tab2.unmaximize()
        }
        guard tab1.lockedSession == nil, tab2.lockedSession == nil else {
            DLog("One or both is locked")
            return
        }
        if session1.isTmuxClient && session2.isTmuxClient && session1.tmuxController === session2.tmuxController {
            DLog("Use tmux to swap")
            session1.tmuxController?.swapPane(session1.tmuxPane, withPane: session2.tmuxPane)
            return
        }
        if session1.isTmuxClient || session2.isTmuxClient || session1.isTmuxGateway || session2.isTmuxGateway {
            return
        }
        guard let view1 = session1.view, let view2 = session2.view, view1 !== view2,
              map1.object(forKey: view1) === session1, map2.object(forKey: view2) === session2,
              let split1 = view1.superview as? PTYSplitView, let split2 = view2.superview as? PTYSplitView,
              let index1 = split1.subviews.firstIndex(of: view1),
              let index2 = split2.subviews.firstIndex(of: view2) else { return }

        split1.delegate = nil
        if split2 !== split1 {
            split2.delegate = nil
        }
        if split1 === split2 {
            split1.swapSubview(view1, withSubview: view2)
        } else {
            view1.removeFromSuperview()
            view2.removeFromSuperview()
            let frame1 = view1.frame
            view1.frame = view2.frame
            view2.frame = frame1
            split1.insertSubview(view2, at: index1)
            split2.insertSubview(view1, at: index2)
        }
        split1.delegate = tab1
        if split2 !== split1 {
            split2.delegate = tab2
        }

        if tab1 !== tab2 {
            map1.removeObject(forKey: view1)
            map2.removeObject(forKey: view2)
            map1.setObject(session2, forKey: view2)
            map2.setObject(session1, forKey: view1)
            session1.delegate = tab2
            session2.delegate = tab1
            tab1.activeSession = session2
            tab2.activeSession = session1
        } else {
            tab1.activeSession = session1
        }

        split1.adjustSubviews()
        if split2 !== split1 {
            split2.adjustSubviews()
        }

        let tabs = tab1 === tab2 ? [tab1] : [tab1, tab2]
        for tab in tabs {
            _ = tab.updatePaneTitles()
            for session in tab.sessions() ?? [] {
                _ = tab.fitSession(toCurrentViewSize: session)
            }
        }

        session1.didMove()
        session2.didMove()

        for tab in tabs {
            tab.updateSessionOrdinals()
            tab.updateAggregatedTabStatus()
        }
    }

    private static func canSwapWithBuried(_ existing: PTYSession,
                                          buried: PTYSession,
                                          in tab: PTYTab,
                                          map: NSMapTable<SessionView, PTYSession>) -> Bool {
        guard existing !== buried, existing.delegate === tab, tab.lockedSession == nil,
              !existing.isTmuxClient, !buried.isTmuxClient, existing.live == nil,
              let existingView = existing.view, let buriedView = buried.view,
              existingView !== buriedView, buriedView.superview == nil,
              map.object(forKey: existingView) === existing else { return false }
        return true
    }

    @objc(swapSession:withBuriedSession:inTab:map:)
    static func swap(_ existing: PTYSession,
                     withBuried buried: PTYSession,
                     in tab: PTYTab,
                     map: NSMapTable<SessionView, PTYSession>) {
        RLog("swapSession:\(existing) withBuriedSession:\(buried)")
        guard canSwapWithBuried(existing, buried: buried, in: tab, map: map),
              let existingView = existing.view, let buriedView = buried.view else { return }

        let wasMaximized = tab.isMaximized
        if wasMaximized {
            // A buried pane may replace a hidden sibling. Restore the live tree before the swap.
            DLog("Unmaximize before peer swap")
            tab.unmaximize()
        }
        guard let split = existingView.superview as? PTYSplitView,
              let index = split.subviews.firstIndex(of: existingView) else {
            if wasMaximized {
                tab.maximize()
            }
            return
        }

        buried.disinter()
        buriedView.frame = existingView.frame
        existingView.removeFromSuperview()
        split.insertSubview(buriedView, at: index)

        map.removeObject(forKey: existingView)
        map.setObject(buried, forKey: buriedView)
        existing.unbindBackgroundTextView()
        existing.delegate = nil
        buried.delegate = tab

        tab.activeSession = buried
        split.adjustSubviews()
        _ = tab.updatePaneTitles()
        for session in tab.sessions() ?? [] {
            _ = tab.fitSession(toCurrentViewSize: session)
        }
        buried.didMove()
        tab.updateSessionOrdinals()
        tab.updateAggregatedTabStatus()
        // Born-buried workgroup peers are intentionally absent from iTermBuriedSessions.
        _ = iTermBuriedSessions.sharedInstance()?.swapSession(existing, withBuriedSession: buried)

        if wasMaximized {
            // Re-maximize with the newly swapped-in peer active so the layout stays transparent.
            DLog("Re-maximize after peer swap")
            tab.maximize()
        }
    }

    @objc(activatePeer:amongPeers:moveToolbar:inTab:map:)
    static func activatePeer(_ sessionToActivate: PTYSession,
                             amongPeers peerPort: PTYSessionPeerPort,
                             moveToolbar: Bool,
                             in tab: PTYTab,
                             map: NSMapTable<SessionView, PTYSession>) {
        RLog("sessionActivateSession: activate=\(sessionToActivate) moveToolbar=\(moveToolbar)")
        for visiblePeer in tab.sessions() ?? [] {
            if visiblePeer !== sessionToActivate && visiblePeer.belongs(toPeers: peerPort) {
                guard canSwapWithBuried(visiblePeer, buried: sessionToActivate, in: tab, map: map) else {
                    RLog("Refusing peer activation swap because \(visiblePeer) cannot be swapped with \(sessionToActivate)")
                    break
                }
                if moveToolbar {
                    visiblePeer.moveToolbar(to: sessionToActivate)
                }
                swap(visiblePeer, withBuried: sessionToActivate, in: tab, map: map)
                break
            }
        }
        if tab.sessions()?.contains(where: { $0 === sessionToActivate }) == true {
            tab.activeSession = sessionToActivate
        }
        _ = tab.updatePaneTitles()
        if !tab.isTmuxTab {
            _ = tab.fitSession(toCurrentViewSize: sessionToActivate)
        }
        sessionToActivate.view?.layoutContentsForNewlyActiveSession()
    }

    @objc(replaceContentsOfTab:withTab:root:sourceRoot:map:sourceMap:)
    static func replaceContents(of tab: PTYTab,
                                with source: PTYTab,
                                root: NSSplitView,
                                sourceRoot: NSSplitView,
                                map: NSMapTable<SessionView, PTYSession>,
                                sourceMap: NSMapTable<SessionView, PTYSession>) {
        guard tab !== source else { return }
        // Both complete trees must be visible before transferring their panes (issue 12992).
        if tab.isMaximized {
            tab.unmaximize()
        }
        if source.isMaximized {
            source.unmaximize()
        }
        for session in source.sessions() ?? [] {
            session.delegate = tab
        }
        for split in TerminalSplitTree.splitters(in: root) where split !== root {
            split.delegate = nil
        }
        for split in TerminalSplitTree.splitters(in: sourceRoot) where split !== sourceRoot {
            split.delegate = tab
        }
        for subview in root.subviews {
            subview.removeFromSuperview()
        }
        root.isVertical = sourceRoot.isVertical
        for subview in sourceRoot.subviews {
            subview.removeFromSuperview()
            root.addSubview(subview)
        }

        map.removeAllObjects()
        let enumerator = sourceMap.keyEnumerator()
        while let key = enumerator.nextObject() as? SessionView {
            if let session = sourceMap.object(forKey: key) {
                map.setObject(session, forKey: key)
            }
        }
        sourceMap.removeAllObjects()

        tab.updateAggregatedTabStatus()
    }
}
