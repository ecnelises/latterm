//
//  TerminalWindowTmuxCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 1) to isolate tmux integration state,
//  per-window settings encoding/decoding, resize coordination, and tab/window
//  lifecycle warnings.
//

import AppKit

@MainActor
@objc final class TerminalWindowTmuxCoordinator: NSObject {
    enum PostponedTabLayoutChange: Int {
        case none = 0
        case fixedSizeWindow = 1
        case variableSizeWindow = 2
    }

    private weak var terminal: PseudoTerminal?

    // If positive, then any window resizing that happens is driven by tmux and
    // shouldn't be reported back to tmux as a user-originated resize.
    @objc private(set) var tmuxOriginatedResizeInProgress: Int32 = 0

    private var postponedTabLayoutChange: PostponedTabLayoutChange = .none

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    @objc func invalidate() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
    }

    // MARK: - Pure Helpers

    static func encodePerWindowSetting(
        shouldShowToolbelt: Bool,
        profileOpensToolbelt: Bool,
        anyFullScreen: Bool,
        windowSize: NSSize
    ) -> String? {
        var settings: [String: Any] = [:]
        if shouldShowToolbelt != profileOpensToolbelt {
            settings["toolbelt"] = NSNumber(value: shouldShowToolbelt)
        }
        if !anyFullScreen {
            settings["size"] = NSStringFromSize(windowSize)
        } else {
            settings["size"] = "fs"
        }
        if settings.isEmpty {
            return nil
        }
        return settings.keys.map { key in
            "\(key)=\(settings[key]!)"
        }.joined(separator: "&")
    }

    static func parsePerWindowSetting(_ setting: String) -> [(key: String, value: String)] {
        let parts = setting.components(separatedBy: "&")
        var result: [(key: String, value: String)] = []
        for part in parts {
            guard let range = part.range(of: "=") else {
                continue
            }
            let key = String(part[..<range.lowerBound])
            let value = String(part[range.upperBound...])
            result.append((key: key, value: value))
        }
        return result
    }

    static func compatibleSize(for tabSizes: [NSSize]) -> NSSize {
        var tmuxSize = NSSize(width: CGFloat(INT_MAX), height: CGFloat(INT_MAX))
        for tabSize in tabSizes {
            tmuxSize.width = CGFloat(Int32(min(tmuxSize.width, tabSize.width)))
            tmuxSize.height = CGFloat(Int32(min(tmuxSize.height, tabSize.height)))
        }
        return tmuxSize
    }

    // MARK: - Resize Counter & Postponed Layout

    @objc func beginTmuxOriginatedResize() {
        tmuxOriginatedResizeInProgress += 1
    }

    @objc func endTmuxOriginatedResize() {
        tmuxOriginatedResizeInProgress -= 1
    }

    @objc func flushPostponedTabLayoutChangeIfNeeded() {
        guard postponedTabLayoutChange != .none else {
            return
        }
        let variableWindowSize = (postponedTabLayoutChange == .variableSizeWindow)
        postponedTabLayoutChange = .none
        tmuxTabLayoutDidChange(true, tab: nil, variableWindowSize: variableWindowSize)
    }

    // MARK: - Controllers & Queries

    @objc func uniqueTmuxControllers() -> [TmuxController] {
        guard let terminal else {
            return []
        }
        let controllers = NSMutableSet()
        for tab in terminal.tabs() ?? [] {
            let sessions = tab.sessions() ?? []
            if sessions.contains(where: { $0.isTmuxClient }),
               let controller = tab.tmuxController() {
                controllers.add(controller)
            }
        }
        return controllers.allObjects.compactMap { $0 as? TmuxController }
    }

    @objc func currentTmuxController() -> TmuxController? {
        guard let terminal else {
            return nil
        }
        if let controller = terminal.currentSession()?.tmuxController() {
            return controller
        }
        return iTermController.sharedInstance().anyTmuxSession()?.tmuxController()
    }

    @objc func tmuxCompatibleSize() -> NSSize {
        let tabs = terminal?.tabs() ?? []
        let tabSizes = tabs.compactMap { tab -> NSSize? in
            tab.isTmuxTab ? tab.tmuxSize : nil
        }
        return Self.compatibleSize(for: tabSizes)
    }

    @objc(numberOfTabsWithTmuxController:)
    func numberOfTabs(with tmuxController: TmuxController) -> UInt {
        let tabs = terminal?.tabs() ?? []
        var count: UInt = 0
        for tab in tabs where tab.tmuxController() === tmuxController {
            count += 1
        }
        return count
    }

    @objc(tabIsAttachedTmuxTabWithSessions:)
    func tabIsAttachedTmuxTabWithSessions(_ tab: PTYTab) -> Bool {
        let sessions = tab.sessions() ?? []
        return tab.isTmuxTab && !sessions.isEmpty && (tab.tmuxController()?.isAttached ?? false)
    }

    @objc(willShowTmuxWarningWhenClosingTab:)
    func willShowTmuxWarningWhenClosingTab(_ tab: PTYTab) -> Bool {
        tabIsAttachedTmuxTabWithSessions(tab) &&
            !iTermWarning.identifierIsSilenced("ClosingTmuxTabKillsTmuxWindows")
    }

    // MARK: - Actions

    @objc func detachTmux() {
        currentTmuxController()?.requestDetach()
    }

    @objc func forceDetachTmux() {
        terminal?.currentSession()?.forceTmuxDetach()
    }

    @objc func newTmuxWindow() {
        guard let terminal,
              let controller = currentTmuxController() else {
            return
        }
        let size = PTYTab.sizeForTmuxWindow(withAffinity: nil, controller: controller)
        let profile = terminal.currentSession()?.profile
        let initialDir = iTermInitialDirectory(fromProfile: profile, objectType: .windowObject)
        controller.newWindow(withAffinity: nil,
                             size: size,
                             initialDirectory: initialDir,
                             index: nil,
                             scope: iTermVariableScope.globals(),
                             completion: nil)
    }

    @objc(newTmuxTabAtIndex:)
    func newTmuxTab(at index: NSNumber?) {
        guard let terminal,
              let controller = currentTmuxController() else {
            return
        }
        var tmuxWindow = terminal.currentTab()?.tmuxWindow() ?? -1
        if tmuxWindow < 0 {
            tmuxWindow = -(terminal.windowNumberIndex + 1)
        }
        let affinity = "\(tmuxWindow)"
        let size = PTYTab.sizeForTmuxWindow(withAffinity: affinity, controller: controller)
        let profile = terminal.currentSession()?.profile
        let initialDir = iTermInitialDirectory(fromProfile: profile, objectType: .tabObject)
        controller.newWindow(withAffinity: affinity,
                             size: size,
                             initialDirectory: initialDir,
                             index: index,
                             scope: iTermVariableScope.globals(),
                             completion: nil)
    }

    // MARK: - Layout Loading & Changes

    @objc(loadTmuxLayout:visibleLayout:window:tmuxController:name:openInBackground:)
    func loadTmuxLayout(
        _ parseTree: NSMutableDictionary,
        visibleLayout visibleParseTree: NSMutableDictionary?,
        window: Int32,
        tmuxController: TmuxController,
        name: String?,
        openInBackground: Bool
    ) {
        guard let terminal else {
            return
        }
        beginTmuxOriginatedResize()
        if let tab = PTYTab.open(
            withTmuxLayout: parseTree,
            visibleLayout: visibleParseTree,
            inTerminal: terminal,
            tmuxWindow: window,
            tmuxController: tmuxController,
            openInBackground: openInBackground
        ) {
            tab.tmuxWindowName = name
            tab.setReportIdealSizeAsCurrent(true)
            terminal.lazyFitWindowToTabs()
            tab.setReportIdealSizeAsCurrent(false)

            for session in tab.sessions() ?? [] {
                tmuxController.register(session, withPane: session.tmuxPane, inWindow: window)
                session.tmuxController = tmuxController
                terminal.setDimmingFor(session)
            }
            tab.updateTitle()
            if (parseTree[kLayoutDictTabOpenedManually] as? NSNumber)?.boolValue == true,
               let profile = tmuxController.profile(forWindow: window),
               iTermProfilePreferences.bool(forKey: KEY_USE_CUSTOM_TAB_TITLE, inProfile: profile) {
                let template = iTermProfilePreferences.string(forKey: KEY_CUSTOM_TAB_TITLE, inProfile: profile)
                tab.applyProfileCustomTabTitle(forNewTmuxWindow: template)
            }
        }
        endTmuxOriginatedResize()
    }

    @objc(tmuxTabLayoutDidChange:tab:variableWindowSize:)
    func tmuxTabLayoutDidChange(_ nontrivialChange: Bool, tab: PTYTab?, variableWindowSize: Bool) {
        guard let terminal else {
            return
        }
        if terminal.isLiveResizing {
            if nontrivialChange {
                postponedTabLayoutChange = variableWindowSize ? .variableSizeWindow : .fixedSizeWindow
            }
            return
        }
        for controller in uniqueTmuxControllers() {
            if controller.hasOutstandingWindowResize {
                return
            }
        }
        if variableWindowSize {
            if !iTermAdvancedSettingsModel.disableTmuxWindowResizing() {
                if let tab {
                    terminal.fitWindow(to: tab)
                } else {
                    terminal.fitWindowToTabs()
                }
            }
        } else {
            beginTmuxOriginatedResize()
            terminal.fitFixedSizeTmuxWindowToTabs()
            endTmuxOriginatedResize()
        }
    }

    // MARK: - Close Warnings

    @objc(killOrHideTmuxTab:)
    func killOrHideTmuxTab(_ tab: PTYTab) {
        guard let terminal else {
            return
        }
        let selection = iTermWarning.show(
            withTitle: "Kill tmux window, terminating its jobs, or hide it? Hidden windows may be restored from the tmux dashboard.",
            actions: ["Hide", "Cancel", "Kill"],
            actionMapping: [
                NSNumber(value: iTermWarningSelection.kiTermWarningSelection0.rawValue),
                NSNumber(value: iTermWarningSelection.kiTermWarningSelection2.rawValue),
                NSNumber(value: iTermWarningSelection.kiTermWarningSelection1.rawValue)
            ],
            accessory: nil,
            identifier: "ClosingTmuxTabKillsTmuxWindows",
            silenceable: .kiTermWarningTypePermanentlySilenceable,
            heading: nil,
            window: terminal.window
        )
        if selection == .kiTermWarningSelection1 {
            tab.tmuxController()?.killWindow(tab.tmuxWindow())
        } else if selection == .kiTermWarningSelection0 {
            tab.tmuxController()?.hideWindow(tab.tmuxWindow())
        }
    }

    @objc(killOrHideTmuxWindowForController:)
    func killOrHideTmuxWindow(for controller: TmuxController?) -> Bool {
        guard let terminal else {
            return true
        }
        let tabs = terminal.tabs() ?? []
        var count = 0
        for tab in tabs {
            if tab.isTmuxTab && !(tab.tmuxController()?.detached ?? true) {
                count += 1
            }
        }
        let title: String?
        if count == 1 {
            title = "Kill window and its jobs, hide window from view, or detach from tmux session?\n\nHidden windows may be restored from the tmux dashboard."
        } else if count > 1 {
            title = "Kill all tmux windows and their jobs, hide windows from view, or detach from tmux session?\n\nHidden windows may be restored from the tmux dashboard."
        } else {
            title = nil
        }
        guard let title else {
            return true
        }
        let selection = iTermWarning.show(
            withTitle: title,
            actions: ["Hide", "Detach tmux Session", "Kill", "Cancel"],
            identifier: "ClosingTmuxWindowKillsTmuxWindows",
            silenceable: .kiTermWarningTypePermanentlySilenceable,
            window: terminal.window
        )
        var doTmuxDetach = false
        for tab in tabs where tab.isTmuxTab {
            if let controller, tab.tmuxController() !== controller {
                continue
            }
            switch selection {
            case .kiTermWarningSelection0:
                tab.tmuxController()?.hideWindow(tab.tmuxWindow())
            case .kiTermWarningSelection1:
                doTmuxDetach = true
            case .kiTermWarningSelection2:
                tab.tmuxController()?.killWindow(tab.tmuxWindow())
            case .kiTermWarningSelection3:
                return false
            case .kiTermWarningSelection4, .kiTermWarningSelection5, .kiTermWarningSelection6:
                it_assert(false, "Unexpected selection \(selection.rawValue)")
            case .kItermWarningSelectionError:
                return false
            @unknown default:
                it_assert(false, "Unexpected selection \(selection.rawValue)")
            }
        }
        if doTmuxDetach {
            terminal.currentSession()?.tmuxController()?.requestDetach()
        }
        return true
    }

    // MARK: - Per-Window Settings & Notifications

    @objc func tmuxPerWindowSetting() -> String? {
        guard let terminal else {
            return nil
        }
        let profile = terminal.currentSession()?.profile
        let profileOpensToolbelt = profile.map {
            iTermProfilePreferences.bool(forKey: KEY_OPEN_TOOLBELT, inProfile: $0)
        } ?? false
        let shouldShowToolbelt = terminal.contentView?.shouldShowToolbelt ?? false
        let windowSize = terminal.window?.frame.size ?? .zero
        return Self.encodePerWindowSetting(
            shouldShowToolbelt: shouldShowToolbelt,
            profileOpensToolbelt: profileOpensToolbelt,
            anyFullScreen: terminal.anyFullScreen(),
            windowSize: windowSize
        )
    }

    @objc(setTmuxPerWindowSetting:tmuxController:)
    func setTmuxPerWindowSetting(_ setting: String, tmuxController: TmuxController) {
        guard let terminal else {
            return
        }
        for pair in Self.parsePerWindowSetting(setting) {
            if pair.key == "toolbelt" {
                let shouldShow = (pair.value as NSString).boolValue
                if shouldShow != terminal.shouldShowToolbelt {
                    terminal.toggleToolbeltVisibility(withSideEffects: false)
                }
            } else if iTermAdvancedSettingsModel.rememberTmuxWindowSizes(),
                      tmuxController.variableWindowSize,
                      pair.key == "size" {
                if pair.value == "fs" && !terminal.anyFullScreen() {
                    terminal.toggleFullScreenMode(nil)
                } else {
                    let size = NSSizeFromString(pair.value)
                    if size.width > 0 && size.height > 0 {
                        DispatchQueue.main.async { [weak terminal] in
                            guard let window = terminal?.window else {
                                return
                            }
                            var frame = window.frame
                            frame.size = size
                            window.setFrame(frame, display: true)
                        }
                    }
                }
            }
        }
    }

    @objc func saveTmuxWindowOrigins() {
        for controller in uniqueTmuxControllers() {
            controller.saveWindowOrigins()
        }
    }

    @objc func notifyTmuxOfWindowResize() {
        guard let terminal else {
            return
        }
        let controllers = uniqueTmuxControllers()
        if !controllers.isEmpty && tmuxOriginatedResizeInProgress == 0 {
            for controller in controllers {
                controller.windowDidResize(terminal)
            }
        }
    }

    @objc func notifyTmuxOfScrollbarStyleChangeIfNeeded() {
        guard let terminal, tmuxOriginatedResizeInProgress == 0 else {
            return
        }
        let tabs = terminal.tabs() ?? []
        for controller in uniqueTmuxControllers() {
            if controller.variableWindowSize {
                let hasMatchingTab = tabs.contains { (tab: PTYTab) in
                    tab.isTmuxTab && tab.tmuxController() === controller
                }
                if hasMatchingTab {
                    controller.windowDidResize(terminal)
                }
            } else {
                controller.setClientSize(tmuxCompatibleSize())
            }
        }
    }

    @objc func notifyTmuxOfTabChange() {
        guard let tab = terminal?.currentTab(), tab.isTmuxTab else {
            return
        }
        tab.tmuxController()?.setCurrentWindow(tab.tmuxWindow())
    }

    @objc(saveAffinitiesAndOriginsForController:)
    func saveAffinitiesAndOrigins(for tmuxController: TmuxController) {
        tmuxController.saveAffinities()
        tmuxController.saveWindowOrigins()
    }

    @objc(saveAffinitiesLater:)
    func saveAffinitiesLater(for tab: PTYTab) {
        guard tab.isTmuxTab, let controller = tab.tmuxController() else {
            return
        }
        perform(#selector(saveAffinitiesAndOrigins(for:)), with: controller, afterDelay: 0)
    }
}
