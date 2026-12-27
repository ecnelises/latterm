//
//  TerminalWindowMenuValidationCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 5) to isolate validateMenuItem:
//  state and layout-lock / window-style / capture-title policy helpers.
//

import Cocoa

@objc final class TerminalWindowMenuValidationCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    private static let layoutLockedActionNames: Set<String> = [
        "closeCurrentTab:",
        "closeCurrentSession:",
        "closeTabContextualMenuAction:",
        "splitVertically:",
        "splitHorizontally:",
        "openSplitHorizontallySheet:",
        "openSplitVerticallySheet:",
        "moveTabLeft:",
        "moveTabRight:",
        "moveTabToNewWindow:",
        "moveTabToNewWindowContextualMenuAction:",
        "moveSessionToWindow:",
        "moveSessionToTab:",
        "duplicateTab:",
        "newTabToTheRight:",
        "closeOtherTabs:",
        "closeTabsToTheRight:"
    ]

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    // MARK: - Pure Policy Helpers

    static func isActionBlockedWhenLayoutLocked(_ action: Selector?) -> Bool {
        guard let action else {
            return false
        }
        return layoutLockedActionNames.contains(NSStringFromSelector(action))
    }

    static func normalizedWindowStyleForMenuTag(
        windowType: iTermWindowType,
        percentageWidth: Double,
        percentageHeight: Double
    ) -> iTermWindowType {
        let normalized = iTermWindowTypeNormalized(windowType)
        switch normalized {
        case .WINDOW_TYPE_TOP_CELLS, .WINDOW_TYPE_TOP_PERCENTAGE:
            return round(percentageWidth) == 100.0 ? .WINDOW_TYPE_TOP_PERCENTAGE : .WINDOW_TYPE_TOP_CELLS
        case .WINDOW_TYPE_BOTTOM_CELLS, .WINDOW_TYPE_BOTTOM_PERCENTAGE:
            return round(percentageWidth) == 100.0 ? .WINDOW_TYPE_BOTTOM_PERCENTAGE : .WINDOW_TYPE_BOTTOM_CELLS
        case .WINDOW_TYPE_LEFT_CELLS, .WINDOW_TYPE_LEFT_PERCENTAGE:
            return round(percentageHeight) == 100.0 ? .WINDOW_TYPE_LEFT_PERCENTAGE : .WINDOW_TYPE_LEFT_CELLS
        case .WINDOW_TYPE_RIGHT_CELLS, .WINDOW_TYPE_RIGHT_PERCENTAGE:
            return round(percentageHeight) == 100.0 ? .WINDOW_TYPE_RIGHT_PERCENTAGE : .WINDOW_TYPE_RIGHT_CELLS
        default:
            return normalized
        }
    }

    static func gpuFrameCaptureMenuTitle(isMetalCaptureEnabled: Bool) -> String {
        if isMetalCaptureEnabled {
            return NSLocalizedString("Capture GPU Frame", comment: "Menu item title")
        }
        return NSLocalizedString("Enable GPU Frame Capture", comment: "Menu item title")
    }

    // MARK: - Menu Validation

    @objc(validateMenuItem:)
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let terminal else {
            return false
        }
        return MainActor.assumeIsolated {
            validateMenuItemOnMainActor(item, terminal: terminal)
        }
    }

    @MainActor
    private func validateMenuItemOnMainActor(_ item: NSMenuItem, terminal: PseudoTerminal) -> Bool {
        let action = item.action
        if terminal.isLayoutLocked() && Self.isActionBlockedWhenLayoutLocked(action) {
            return false
        }
        guard let action else {
            return true
        }
        let actionName = NSStringFromSelector(action)
        let session = terminal.currentSession()
        let contentView = terminal.contentView
        let broadcast = terminal.windowInputBroadcast()

        switch actionName {
        case "detachTmux:",
             "newTmuxWindow:",
             "newTmuxTab:",
             "forceDetachTmux:":
            return iTermController.sharedInstance().haveTmuxConnection

        case "closeCurrentTab:",
             "saveTabAsWindowArrangement:",
             "toggleTriggerEnabled:",
             "performClose:":
            return true

        case "toggleTmuxPausePane:":
            let ok = (session?.isTmuxClient ?? false) &&
                (session?.tmuxController?.gateway?.pauseModeEnabled ?? false)
            if ok {
                item.state = (session?.tmuxPaused ?? false) ? .on : .off
            }
            return ok

        case "setDefaultToolbeltWidth:":
            return contentView?.shouldShowToolbelt ?? false

        case "toggleToolbeltVisibility:":
            item.state = (contentView?.shouldShowToolbelt ?? false) ? .on : .off
            return iTermToolbeltView.numberOfVisibleTools() > 0

        case "toggleNotifyOnStatusChange:":
            let armed = NotifyOnStatusChangeController.instance.isWindowArmed(forGuid: terminal.terminalGuid)
            item.state = armed ? .on : .off
            return true

        case "toggleSizeLocked:":
            item.state = terminal.isSizeLocked() ? .on : .off
            return terminal.windowTypeSupportsSizeLock()

        case "toggleLayoutLocked:":
            item.state = terminal.isLayoutLocked() ? .on : .off
            return true

        case "moveSessionToWindow:":
            if session?.locked ?? false {
                return false
            }
            return terminal.allSessions().count > 1

        case "moveSessionToTab:":
            if session?.locked ?? false {
                return false
            }
            guard let session else {
                return false
            }
            return (terminal.tab(for: session)?.sessions().count ?? 0) > 1

        case "openSplitHorizontallySheet:",
             "openSplitVerticallySheet:",
             "duplicateTab:":
            return !(terminal.currentTab()?.isTmuxTab ?? false)

        case "jumpToSavedScrollPosition:":
            return terminal.hasSavedScrollPosition()

        case "editTabTitle:":
            return terminal.numberOfTabs() > 0

        case "moveTabLeft:",
             "moveTabRight:",
             "moveTabToNewWindow:":
            return (contentView?.tabView?.numberOfTabViewItems ?? 0) > 1

        case "toggleBroadcastingToCurrentSession:":
            return !(session?.exited ?? true)

        case "enableSendInputToAllTabs:":
            item.state = (broadcast?.broadcastMode == .BROADCAST_TO_ALL_TABS) ? .on : .off
            return true

        case "enableSendInputToAllPanes:":
            item.state = (broadcast?.broadcastMode == .BROADCAST_TO_ALL_PANES) ? .on : .off
            return true

        case "disableBroadcasting:":
            item.state = (broadcast?.broadcastMode == .BROADCAST_OFF) ? .on : .off
            return true

        case "toggleBroadcastSource:":
            item.isEnabled = !(session?.exited ?? true) && (broadcast?.includes(session, from: nil) ?? false)
            item.state = (broadcast?.isSource(session) ?? false) ? .on : .off
            return true

        case "runCoprocess:":
            return !(session?.hasCoprocess ?? false)

        case "stopCoprocess:":
            return session?.hasCoprocess ?? false

        case "startStopLogging:":
            guard let session, !session.exited else {
                item.state = .off
                return false
            }
            item.state = session.logging ? .on : .off
            return true

        case "irPrev:":
            return session?.live == nil && (session?.canInstantReplayPrev ?? false)

        case "irNext:":
            return session?.canInstantReplayNext ?? false

        case "toggleCursorGuide:":
            item.state = (session?.highlightCursorLine ?? false) ? .on : .off
            return true

        case "editSessionNote:":
            item.state = (session?.view?.isSessionNoteVisible ?? false) ? .on : .off
            return session != nil

        case "toggleShowClippings:":
            item.state = (session != nil && (session?.clippingsVisible ?? false)) ? .on : .off
            return session != nil

        case "toggleSelectionRespectsSoftBoundaries:":
            item.state = iTermController.sharedInstance().selectionRespectsSoftBoundaries ? .on : .off
            return true

        case "toggleAutoComposer:":
            item.state = iTermPreferences.bool(forKey: kPreferenceAutoComposer) ? .on : .off
            return true

        case "toggleAlertOnNextMark:":
            item.state = (session?.alertOnNextMark ?? false) ? .on : .off
            return session != nil

        case "nextMark:",
             "previousMark:":
            return !(terminal.window?.firstResponder is NSTextView)

        case "selectPaneUp:",
             "selectPaneDown:",
             "selectPaneLeft:",
             "selectPaneRight:":
            return (terminal.currentTab()?.sessions().count ?? 0) > 1

        case "closeCurrentSession:":
            guard let controller = NSApp.keyWindow?.windowController else {
                return false
            }
            return controller.responds(to: NSSelectorFromString("closeCurrentSession:"))

        case "restartSession:":
            return session?.isRestartable() ?? false

        case "duplicateSession:":
            return session?.tmuxMode == TMUX_NONE

        case "resetCharset:":
            return !(session?.screen.allCharacterSetPropertiesHaveDefaultValues() ?? true)

        case "movePaneDividerDown:":
            return terminal.currentTab()?.canMoveCurrentSessionDivider(by: 1, horizontally: false) ?? false

        case "movePaneDividerUp:":
            return terminal.currentTab()?.canMoveCurrentSessionDivider(by: -1, horizontally: false) ?? false

        case "movePaneDividerRight:":
            return terminal.currentTab()?.canMoveCurrentSessionDivider(by: 1, horizontally: true) ?? false

        case "movePaneDividerLeft:":
            return terminal.currentTab()?.canMoveCurrentSessionDivider(by: -1, horizontally: true) ?? false

        case "zoomOnSelection:":
            return !terminal.inInstantReplay() && (session?.hasSelection ?? false)

        case "jumpToSelection:",
             "openSelection:",
             "clearToStartOfSelection:",
             "annotateSelection:":
            return session?.hasSelection ?? false

        case "zoomOut:":
            return (session?.textViewIsZoomedIn() ?? false) || (session?.textViewIsFiltered() ?? false)

        case "captureNextMetalFrame:":
            let enabled = session?.canProduceMetalFramecap ?? false
            item.title = Self.gpuFrameCaptureMenuTitle(isMetalCaptureEnabled: terminal.isMetalCaptureEnabled())
            return enabled

        case "exportRecording:":
            return !(session?.screen.dvr?.empty ?? true)

        case "toggleSizeChangesAffectProfile:":
            item.state = iTermPreferences.bool(forKey: kPreferenceKeySizeChangesAffectProfile) ? .on : .off
            return true

        case "changeTabColorToMenuAction:":
            return terminal.validateTabColorMenuItem(item)

        case "setWindowStyle:":
            let normalized = Self.normalizedWindowStyleForMenuTag(
                windowType: terminal.windowType(),
                percentageWidth: terminal.windowPercentageWidth(),
                percentageHeight: terminal.windowPercentageHeight()
            )
            item.state = (Int(normalized.rawValue) == item.tag) ? .on : .off
            return true

        case "enableAllTriggers:":
            return session?.anyTriggerCanBeEnabled() ?? false

        case "disableAllTriggers:":
            return session?.anyTriggerCanBeDisabled() ?? false

        case "clearScrollbackBuffer:":
            return (session?.screen.numberOfScrollbackLines() ?? 0) > 0

        case "clearToLastMark:":
            return session?.screen.lastMark() != nil

        case "clearInstantReplay:":
            return session?.live == nil && (session?.screen.dvr?.canClear ?? false)

        case "compose:":
            return session != nil && !(session?.shouldShowAutoComposer ?? false)

        case "exitWorkgroup:":
            return session?.swiftState.workgroupInstance != nil

        case "findPrevious:",
             "findNext:",
             "findUrls:",
             "reset:",
             "addNamedMark:",
             "clearBuffer:",
             "findCursor:",
             "filter:",
             "browseCommandOutput:",
             "saveScrollPosition:",
             "addNoteAtCursor:",
             "nextAnnotation:",
             "previousAnnotation:":
            return session != nil

        default:
            return true
        }
    }

    @objc(windowStyleSelectionForTargetType:previousPercentage:)
    static func windowStyleSelection(
        for targetType: iTermWindowType,
        previousPercentage: iTermPercentage
    ) -> TerminalWindowStyleSelectionResult {
        var percentage = iTermPercentage(width: -1, height: -1)
        var force = false
        switch targetType {
        case .WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_BOTTOM_PERCENTAGE:
            force = (previousPercentage.width != 100)
            percentage.width = 100
        case .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE:
            force = (previousPercentage.height != 100)
            percentage.height = 100
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_CENTERED:
            break
        @unknown default:
            it_assert(false, "Unexpected window type \(targetType.rawValue)")
        }
        return TerminalWindowStyleSelectionResult(percentage: percentage, forceCanonicalize: force)
    }
}

@objc final class TerminalWindowStyleSelectionResult: NSObject {
    @objc let percentage: iTermPercentage
    @objc let forceCanonicalize: Bool

    init(percentage: iTermPercentage, forceCanonicalize: Bool) {
        self.percentage = percentage
        self.forceCanonicalize = forceCanonicalize
        super.init()
    }
}
