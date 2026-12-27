import AppKit

/// Replay, filtering, selection zoom and screenshot capture all borrow a single
/// pane. The view-to-session map retains the live pair until it returns.
@MainActor
@objc final class TerminalPaneReplacement: NSObject {
    @objc(exchange:withSession:restoring:root:zoom:map:)
    static func exchange(_ old: PTYSession, with replacement: PTYSession, restoring: Bool,
                         root: NSSplitView, zoom: TerminalPaneZoom?,
                         map: NSMapTable<SessionView, PTYSession>) -> Bool {
        guard old !== replacement, let outgoing = old.view, let incoming = replacement.view,
              incoming !== outgoing, incoming.superview == nil,
              map.object(forKey: outgoing) === old else { return false }

        let attached = outgoing.isDescendant(of: root)
        // Another pane may have been maximized since this operation started.
        // A parked slot is restored in the zoom snapshot, never in the visible root.
        if let zoom {
            guard zoom.id(for: outgoing) != nil, attached || restoring else { return false }
        } else if !attached {
            return false
        }
        let parent = outgoing.superview as? NSSplitView
        guard !attached || parent != nil else { return false }
        if restoring {
            guard old.live === replacement else { return false }
            if old.filter != nil { old.filter = nil }
            old.active = false
            replacement.willRetireSyntheticSession(old)
        } else {
            guard replacement.live == nil, map.object(forKey: incoming) == nil else { return false }
            replacement.live = old
        }

        incoming.frame = outgoing.frame
        map.setObject(replacement, forKey: incoming)
        zoom?.replace(outgoing, with: incoming)
        // Detaching a screenshot can synchronously close its panel and invoke
        // the completion handler again. Invalidate the outgoing slot first.
        if restoring { map.removeObject(forKey: outgoing) }
        if attached { parent?.replaceSubview(outgoing, with: incoming) }
        if restoring {
            old.inScreenshotMode = false
            old.live = nil
        }
        return true
    }

    /// Equal frame sizes can skip AppKit's resize callback even when the two
    /// sessions have different toolbars. Refit both directions of the swap.
    @objc(refit:inTab:)
    static func refit(_ session: PTYSession, in tab: PTYTab) {
        guard let view = session.view, view.isDescendant(of: tab.realRootView) else { return }
        if !tab.isTmuxTab { _ = tab.fitSession(toCurrentViewSize: session) }
        view.layoutContentsForNewlyActiveSession()
    }
}

@MainActor
extension PTYTab {
    private func makeStandIn(for live: PTYSession) -> PTYSession? {
        guard let view = live.view, session(for: view) === live, view.isDescendant(of: realRootView),
              let synthetic = realParentWindow()?.syntheticSession(for: live) else { return nil }
        synthetic.screen.performBlock(joinedThreads: { _, state, _ in state.cursorVisible = false })
        return synthetic
    }

    @objc(setFilter:inSession:)
    func setFilter(_ query: String?, in target: PTYSession) {
        target.resetMode()
        target.screen.performBlock(joinedThreads: { [self] _, _, _ in
            guard let view = target.view, session(for: view) === target else { return }
            if target.filter != nil {
                if let query, !query.isEmpty {
                    target.filter = query
                } else {
                    let live = target.live
                    target.filter = nil
                    delegate?.tabEndSyntheticSession(target)
                    live?.view?.findDriver?.setFilterWithoutSideEffects("")
                }
                return
            }
            guard let query, !query.isEmpty, let synthetic = makeStandIn(for: target) else { return }
            _ = synthetic.divorceAddressBookEntryFromPreferences()
            synthetic.setSessionSpecificProfileValues([KEY_UNLIMITED_SCROLLBACK: true])
            guard install(synthetic, replacing: target) else { return }
            synthetic.filter = query
            synthetic.showFilter()
            synthetic.view?.findDriver?.setFilterWithoutSideEffects(query)
        })
    }

    @objc(enterScreenshotModeForSession:)
    func enterScreenshotMode(for live: PTYSession) -> PTYSession? {
        guard activeSession === live, let synthetic = makeStandIn(for: live) else { return nil }
        let profile = live.profile ?? [:]
        synthetic.setSessionSpecificProfileValues([
            KEY_SCROLLBACK_LINES: iTermProfilePreferences.int(forKey: KEY_SCROLLBACK_LINES, inProfile: profile),
            KEY_UNLIMITED_SCROLLBACK: iTermProfilePreferences.bool(forKey: KEY_UNLIMITED_SCROLLBACK, inProfile: profile)
        ])
        synthetic.appendLines(in: NSRange(location: 0, length: Int(live.screen.numberOfLines())), from: live)
        synthetic.sync()
        guard install(synthetic, replacing: live) else { return nil }
        synthetic.inScreenshotMode = true
        return synthetic
    }

    @objc(exitScreenshotModeForSession:)
    func exitScreenshotMode(for synthetic: PTYSession) {
        guard synthetic.inScreenshotMode, let live = synthetic.live else { return }
        _ = showLiveSession(live, inPlaceOf: synthetic)
    }
}
