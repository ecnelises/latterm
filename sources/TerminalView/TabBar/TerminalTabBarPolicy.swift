import AppKit

/// Window and tab hit testing must agree on which edge can move the window.
extension TerminalTabBarView {
    @objc(pointIsInEdgeDragArea:)
    func pointIsInEdgeDragArea(_ point: NSPoint) -> Bool {
        let edge = style.edgeDragHeight
        guard edge > 0 else { return false }
        switch PSMTabPosition(rawValue: tabLocation) {
        case .topTab: return point.y < edge
        case .bottomTab: return point.y > bounds.height - edge
        default: return false
        }
    }
}

extension PseudoTerminal {
    private var preferredTabStyle: iTermPreferencesTabStyle? {
        iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle))
    }

    private var preferredTabPosition: PSMTabPosition? {
        PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition))
    }

    private func dimmingAmount(for bar: TerminalTabBarView) -> Double {
        guard bar.window?.isKeyWindow != true, iTermPreferences.dimBackgroundWindows(),
              !iTermPreferences.dimOnlyText() else { return 0 }
        return min(0.9, max(0, iTermPreferences.splitPaneDimmingAmount()))
    }

    private var minimalOutlineStrength: Double {
        let strength = iTermAdvancedSettingsModel.minimalTabStyleOutlineStrength()
        // Compensate only for dimmed panes touching this edge. Full-window
        // dimming already applies to both the pane and the outline.
        guard iTermPreferences.bool(forKey: kPreferenceKeyDimInactiveSplitPanes),
              !iTermPreferences.dimOnlyText(),
              !iTermPreferences.dimBackgroundWindows() || window?.isKeyWindow == true,
              let tab = currentTab() else { return strength }
        let adjacent: [PTYSession]?
        switch preferredTabPosition {
        case .leftTab: adjacent = tab.sessionsAtLeft
        case .rightTab: adjacent = tab.sessionsAtRight
        case .topTab: adjacent = tab.sessionsAtTop
        case .bottomTab: adjacent = tab.sessionsAtBottom
        default: return strength
        }
        guard adjacent?.contains(where: { $0 !== tab.activeSession }) == true else { return strength }
        let dimming = iTermPreferences.splitPaneDimmingAmount() * 0.375
        return dimming + strength * (1 - dimming)
    }

    private var tabDragEdgeHeight: Double {
        guard let window = ptyWindow(), ptyWindowIsDraggable(window) else { return 0 }
        switch preferredTabStyle {
        case .TAB_STYLE_MINIMAL: return iTermAdvancedSettingsModel.minimalEdgeDragSize()
        case .TAB_STYLE_COMPACT: return iTermAdvancedSettingsModel.compactEdgeDragSize()
        default: return 0
        }
    }

    /// Resolve only the requested option. The active session, window focus
    /// and preferences can all change between draws of the same tab.
    @objc func tabView(_ bar: TerminalTabBarView, valueOfOption option: PSMTabBarControlOptionKey) -> Any? {
        typealias Settings = iTermAdvancedSettingsModel
        switch option {
        case .coloredSelectedTabOutlineStrength: return Settings.coloredSelectedTabOutlineStrength()
        case .minimalStyleBackgroundColorDifference: return Settings.minimalTabStyleBackgroundColorDifference()
        case .minimalBackgroundAlphaValue: return currentSession()?.textview?.transparencyAlpha ?? 0
        case .minimalTextLegibilityAdjustment: return Settings.minimalTextLegibilityAdjustment()
        case .coloredUnselectedTabTextProminence: return Settings.coloredUnselectedTabTextProminence()
        case .coloredMinimalOutlineStrength: return minimalOutlineStrength
        case .dimmingAmount: return dimmingAmount(for: bar)
        case .minimalStyleTreatLeftInsetAsPartOfFirstTab: return Settings.minimalTabStyleTreatLeftInsetAsPartOfFirstTab()
        case .minimumSpaceForLabel: return Settings.minimumTabLabelWidth()
        case .highVisibility: return Settings.highVisibility()
        case .coloredDrawBottomLineForHorizontalTabBar: return Settings.drawBottomLineForHorizontalTabBar()
        case .minimalSelectedTabUnderlineProminence: return Settings.minimalSelectedTabUnderlineProminence()
        case .fontSizeOverride: return Settings.useCustomTabBarFontSize() ? Settings.customTabBarFontSize() : nil
        case .dragEdgeHeight: return tabDragEdgeHeight
        case .attachedToTitleBar: return preferredTabStyle != .TAB_STYLE_COMPACT || preferredTabPosition != .topTab
        case .htmlTabTitles: return iTermPreferences.bool(forKey: kPreferenceKeyHTMLTabTitles)
        case .minimalNonSelectedColoredTabAlpha: return Settings.minimalDeslectedColoredTabAlpha()
        case .textColor: return currentSession()?.minimalThemeTextColor
        case .lightModeInactiveTabDarkness: return Settings.lightModeInactiveTabDarkness()
        case .darkModeInactiveTabDarkness: return Settings.darkModeInactiveTabDarkness()
        case .puaFontProvider: return self
        default: return nil
        }
    }

    @objc(shouldDragWindowFromTabBar:event:optionPressed:)
    func shouldDragWindow(from bar: TerminalTabBarView, event: NSEvent, optionPressed: Bool) -> Bool {
        if optionPressed { return true }
        let style = preferredTabStyle
        guard style == .TAB_STYLE_MINIMAL || style == .TAB_STYLE_COMPACT ||
                windowType() == .WINDOW_TYPE_NO_TITLE_BAR else { return false }
        if bar.numberOfVisibleTabs() > 1 {
            return bar.pointIsInEdgeDragArea(bar.convert(event.locationInWindow, from: nil))
        }
        return iTermAdvancedSettingsModel.convertTabDragToWindowDragForSolitaryTabInCompactOrMinimalTheme()
    }
}

extension iTermTabBarControlView {
    /// Each sync also refreshes inline indicators throughout the window.
    /// Assign all cell values first so the delegate sees one consistent update.
    @objc func refreshTabProgress() {
        for case let cell as PSMTabBarCell in cells() {
            if let tab = (cell.representedObject as? NSTabViewItem)?.identifier as? PTYTab {
                cell.progress = tab.progress
            }
        }
        syncTabProgressBars()
    }

    /// Only a visible, single-pane tab in a multi-tab window can replace
    /// inline progress. Match by identity during reordering and detachment.
    @objc(updateInlineProgressForTabs:tabBarVisible:)
    func updateInlineProgress(for tabs: [PTYTab], tabBarVisible: Bool) {
        let showAll = !tabBarVisible || tabs.count <= 1
        var overflow = Set<ObjectIdentifier>()
        if !showAll {
            for case let cell as PSMTabBarCell in cells() where cell.isInOverflowMenu {
                if let tab = (cell.representedObject as? NSTabViewItem)?.identifier as? PTYTab {
                    overflow.insert(ObjectIdentifier(tab))
                }
            }
        }
        for tab in tabs {
            guard let sessions = tab.sessions() else { continue }
            let inline = showAll || sessions.count > 1 || overflow.contains(ObjectIdentifier(tab))
            for session in sessions {
                guard let view = session.view, view.showInlineProgressBar != inline else { continue }
                view.showInlineProgressBar = inline
            }
        }
    }
}
