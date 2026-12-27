import AppKit

/// A local split can outlive a tab selection, a layout lock or the target
/// itself. Revalidate the actual target when directory resolution finishes.
extension PseudoTerminal {
    typealias SplitReply = (PTYSession?, Bool) -> Void

    @objc(beginLocalSplitVertically:before:profile:target:completion:ready:)
    func beginLocalSplit(vertically: Bool, before: Bool, profile: [AnyHashable: Any]?,
                         target: PTYSession?, completion: SplitReply?, ready: SplitReply?) {
        func failed() {
            ready?(nil, false)
            completion?(nil, false)
        }
        guard let target, let profile, splitTargetTab(for: target) != nil,
              iTermSessionLauncher.profileIsWellFormed(profile) else { return failed() }

        var resolved = false
        let identity = (profile as NSDictionary).sshIdentity
        target.initialDirectoryForNewSession(sshIdentity: identity) { [weak self, weak target] directory in
            guard !resolved else { return }
            resolved = true
            guard let self, let target, let tab = self.splitTargetTab(for: target),
                  let factory = self.sessionFactory else { return failed() }
            let scale = self.window?.screen?.backingScaleFactor ?? self.window?.backingScaleFactor ?? 1
            let minimum = TerminalWindowSizeHelper.minimumPaneSize(profile: profile, scale: scale)
            guard tab.canSplit(target, vertically: vertically, minimum: minimum, moving: nil) else {
                NSSound.beep()
                return failed()
            }
            let selected = Self.splitProfile(profile, target: target)
            let child = factory.newSession(withProfile: selected, parent: target)
            guard self.splitVertically(vertically, before: before, adding: child,
                                       targetSession: target, performSetup: true) else { return failed() }
            var rejected = false
            factory.launchSession(child, objectType: .paneObject, in: self,
                                  previousDirectory: directory, environment: [:],
                                  ready: { [weak self, weak task = child.shell] ok in
                guard !ok else { return }
                rejected = true
                guard let task, task === child.shell, !child.exited else { return }
                RLog("Split launch failed")
                child.terminate()
                self?.tab(for: child)?.remove(child)
            }, completion: ready)
            completion?(rejected ? nil : child, !rejected)
        }
    }

    private func splitTargetTab(for session: PTYSession) -> PTYTab? {
        guard !layoutLocked, !inInstantReplay(), !session.isTmuxClient,
              let tab = tab(for: session), tabs()?.contains(tab) == true,
              tab.sessions()?.contains(where: { $0 === session }) == true else { return nil }
        return tab
    }

    // Divorced profiles belong to exactly one live session. Keep the
    // original shared GUID for the split's later override bookkeeping.
    private static func splitProfile(_ profile: [AnyHashable: Any], target: PTYSession) -> [AnyHashable: Any] {
        guard let guid = profile[KEY_GUID] as? String, let model = ProfileModel.sessionsInstance(),
              model.bookmark(withGuid: guid) != nil else { return profile }
        var copy = profile
        copy[KEY_GUID] = ProfileModel.freshGuid()
        copy[KEY_ORIGINAL_GUID] = target.originalProfile?[KEY_GUID]
        model.addBookmark(copy)
        return copy
    }

    // MARK: - Wave 19: Split Pane Orchestration

    @MainActor
    @objc(splitVerticallyImpl:before:addingSession:targetSession:performSetup:)
    func splitVerticallyImpl(
        _ isVertical: Bool,
        before: Bool,
        adding newSession: PTYSession,
        targetSession: PTYSession,
        performSetup: Bool
    ) -> Bool {
        RLog("splitVertically:\(isVertical) before:\(before) addingSession:\(newSession) targetSession:\(targetSession) performSetup:\(performSetup) self=\(self)")
        guard let tab = tab(for: targetSession),
              let tabs = tabs(),
              tabs.contains(tab) else {
            return false
        }
        PaneFocusFollowsMouse.shared.freeze()
        let inheritedTabColor = tab.tabViewItem.flatMap { tabBarControl()?.tabColor(for: $0) }
        let tabColor = TerminalSplitTree.resolvedSplitTabColor(
            newSessionTabColor: newSession.tabColor,
            inheritedTabColor: inheritedTabColor
        )
        let originalNewSessionView = newSession.view

        guard tab.splitVertically(isVertical, newSession: newSession, before: before, targetSession: targetSession) else {
            DLog("Split target is no longer attached to this window")
            return false
        }

        var size = newSession.view?.frame.size ?? .zero
        if performSetup {
            // Adding a newly created session into a new split
            setupSession(newSession, with: &size)
        } else {
            // Moving an existing session (newSession) into a new split
            newSession.setScrollViewDocumentView()
            if let originalNewSessionView, let newView = newSession.view {
                // SessionView doesn't have any state that survives being moved except the progress bar state.
                newView.progress = originalNewSessionView.progress
                newView.enableProgressBars = originalNewSessionView.enableProgressBars
                newView.progressBarHeight = originalNewSessionView.progressBarHeight
                newView.progressBarColorScheme = originalNewSessionView.progressBarColorScheme
            }
            newSession.view?.scrollview.setFrameSize(newSession.view?.frame.size ?? .zero)
        }
        fitTabsToWindow()

        let currentTab = self.currentTab()
        let shouldFocus = TerminalSplitTree.shouldFocusNewSplitPane(
            isTargetActiveInCurrentTab: targetSession === currentTab?.activeSession,
            focusFollowsMouse: iTermPreferences.bool(forKey: kPreferenceKeyFocusFollowsMouse),
            focusNewSplitPaneWithFocusFollowsMouse: iTermAdvancedSettingsModel.focusNewSplitPaneWithFocusFollowsMouse()
        )
        if shouldFocus {
            currentTab?.activeSession = newSession
        }
        tab.recheckBlur()
        tab.numberOfSessionsDidChange()
        setDimmingForSessions()
        for session in tab.sessions() ?? [] {
            session.view?.updateDim()
        }
        let profileGUID = newSession.profile?[KEY_GUID] as? String
        let hasSessionBookmark = profileGUID.flatMap { ProfileModel.sessionsInstance()?.bookmark(withGuid: $0) } != nil
        if TerminalSplitTree.shouldInheritDivorceOnSplit(
            hasSessionProfileBookmark: hasSessionBookmark,
            targetIsDivorced: targetSession.isDivorced
        ) {
            newSession.inheritDivorce(
                from: targetSession,
                decree: "Split vertically with guid \(profileGUID ?? "")"
            )
        }
        if newSession.tabColor != tabColor {
            newSession.tabColor = tabColor
            updateTabColors()
        }
        NotificationCenter.default.post(name: NSNotification.Name("iTermNumberOfSessionsDidChange"), object: self)
        return true
    }

    @objc func willSplitTmuxPaneImpl() {
        for session in allSessions() ?? [] {
            session.sessionIsSeniorToTmuxSplitPane = true
        }
    }

    @objc func didFailToSplitTmuxPaneImpl() {
        for session in allSessions() ?? [] {
            session.sessionIsSeniorToTmuxSplitPane = false
        }
    }

    @objc(asyncSplitVerticallyImpl:before:profile:targetSession:completion:ready:)
    func asyncSplitVerticallyImpl(
        _ isVertical: Bool,
        before: Bool,
        profile: [AnyHashable: Any]?,
        targetSession: PTYSession,
        completion: SplitReply?,
        ready: SplitReply?
    ) {
        if layoutLocked {
            RLog("Layout is locked, refusing to split")
            ready?(nil, false)
            completion?(nil, false)
            return
        }
        if targetSession.isTmuxClient {
            willSplitTmuxPaneImpl()
            guard let controller = targetSession.tmuxController else {
                didFailToSplitTmuxPaneImpl()
                completion?(nil, false)
                ready?(nil, false)
                return
            }
            controller.selectPane(targetSession.tmuxPane)
            let scope = tab(for: targetSession)?.sessionTabScope()
            let initialDirectory = iTermInitialDirectory(
                fromProfile: targetSession.profile ?? [:],
                objectType: .paneObject
            )
            controller.splitWindowPane(
                targetSession.tmuxPane,
                vertically: isVertical,
                scope: scope,
                initialDirectory: initialDirectory
            ) { [weak self] wp in
                if wp < 0 {
                    self?.didFailToSplitTmuxPaneImpl()
                    completion?(nil, false)
                    ready?(nil, false)
                    return
                }
                controller.whenPaneRegistered(wp) { newSession in
                    let ptySession: PTYSession? = newSession
                    completion?(ptySession, true)
                    ready?(ptySession, true)
                }
            }
            return
        }
        beginLocalSplit(
            vertically: isVertical,
            before: before,
            profile: profile,
            target: targetSession,
            completion: completion,
            ready: ready
        )
    }
}

extension TerminalSplitTree {
    // MARK: - Wave 19: Split Pane Policies

    static func resolvedSplitTabColor(
        newSessionTabColor: NSColor?,
        inheritedTabColor: NSColor?
    ) -> NSColor? {
        return newSessionTabColor ?? inheritedTabColor
    }

    static func shouldFocusNewSplitPane(
        isTargetActiveInCurrentTab: Bool,
        focusFollowsMouse: Bool,
        focusNewSplitPaneWithFocusFollowsMouse: Bool
    ) -> Bool {
        return isTargetActiveInCurrentTab && (!focusFollowsMouse || focusNewSplitPaneWithFocusFollowsMouse)
    }

    static func shouldInheritDivorceOnSplit(
        hasSessionProfileBookmark: Bool,
        targetIsDivorced: Bool
    ) -> Bool {
        return hasSessionProfileBookmark && targetIsDivorced
    }

    @objc(tmuxLayoutForRoot:)
    static func tmuxLayout(for root: NSSplitView) -> String {
        if root.subviews.contains(where: { $0 is NSSplitView }) { return "tiled" }
        return root.isVertical ? "even-horizontal" : "even-vertical"
    }

    /// A split parallel to its parent can share the parent's available length.
    /// A perpendicular split has only the target's slot. A dragged sibling
    /// releases its slot before insertion, so count its space only once.
    @objc(canSplitPane:inRoot:zoom:vertical:minimum:moving:measure:)
    static func canSplit(_ target: SessionView, in root: NSSplitView, zoom: TerminalPaneZoom?,
                         vertical: Bool, minimum: NSSize, moving: SessionView?,
                         measure: (SessionView) -> NSSize) -> Bool {
        guard target !== moving else { return false }
        if let zoom {
            return zoom.canSplit(target, vertical: vertical, minimum: minimum, moving: moving,
                                 divider: root.dividerThickness, measure: measure)
        }
        guard target.isDescendant(of: root), let parent = target.superview as? NSSplitView else { return false }
        let available: NSSize
        var geometry = SplitGeometry(vertical: vertical, divider: parent.dividerThickness)
        if parent.isVertical == vertical {
            available = parent.bounds.size
            for child in parent.subviews where child !== moving {
                geometry.append(TerminalSplitLayout.size(of: child, lockedPane: nil, measurePane: measure))
            }
        } else {
            available = target.frame.size
            geometry.append(measure(target))
        }
        geometry.append(minimum)
        return available.width >= geometry.size.width && available.height >= geometry.size.height
    }

    /// Return the parent that needs a final session resize. No change is made
    /// when a target has been detached or reparented into another tab.
    @objc(insertPane:beside:inRoot:vertical:before:delegate:prepareNested:adjust:)
    static func insert(_ pane: SessionView, beside target: SessionView, in root: NSSplitView,
                       vertical: Bool, before: Bool, delegate: PTYSplitViewDelegate,
                       prepareNested: (NSSplitView) -> Void,
                       adjust: (NSSplitView) -> Void) -> NSSplitView? {
        guard pane.superview == nil, target.isDescendant(of: root),
              let parent = target.superview as? NSSplitView else { return nil }
        if parent.subviews.count == 1 {
            guard parent === root else { return nil }
            parent.isVertical = vertical
        }
        if parent.isVertical == vertical {
            parent.addSubview(pane, positioned: before ? .below : .above, relativeTo: target)
            adjust(parent)
            return parent
        }
        let nested = iTermSplitTreeRebuilder.makeSplit(frame: target.frame, vertical: vertical)
        nested.delegate = delegate
        parent.replaceSubview(target, with: nested)
        nested.addSubview(before ? pane : target)
        nested.addSubview(before ? target : pane)
        if vertical { prepareNested(nested) }
        adjust(parent)
        nested.adjustSubviews()
        return nested
    }
}
