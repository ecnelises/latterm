//
//  TerminalWindowToolbeltCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 1) to isolate toolbelt layout,
//  hide-resize policy, appearance syncing, and toolbelt delegate forwarding.
//

import AppKit

struct ShowToolbeltLayout: Equatable {
    let windowFrame: NSRect
    let toolbeltWidth: CGFloat
    let didResizeWindow: Bool
}

@MainActor
@objc final class TerminalWindowToolbeltCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    // If true, hiding the toolbelt shrinks the window by the toolbelt's width.
    @objc private(set) var hidingToolbeltShouldResizeWindow: Bool = false

    // Prevents hidingToolbeltShouldResizeWindow from being re-inferred from frame.
    private var hidingToolbeltShouldResizeWindowInitialized: Bool = false

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    static func shouldResizeOnHideWhenInitialized(windowFrame: NSRect,
                                                screenVisibleFrame: NSRect) -> Bool {
        let distanceFromRightEdge = abs(windowFrame.maxX - screenVisibleFrame.maxX)
        return distanceFromRightEdge >= 10
    }

    static func computeShowToolbeltLayout(
        windowFrame initialWindowFrame: NSRect,
        screenVisibleFrame: NSRect,
        toolbeltWidth initialToolbeltWidth: CGFloat,
        decorationWidth: CGFloat,
        maxToolbeltWidthForViewWidth: (CGFloat) -> CGFloat
    ) -> ShowToolbeltLayout {
        var windowFrame = initialWindowFrame
        var toolbeltWidth = initialToolbeltWidth
        var didResizeWindow = false

        windowFrame.size.width += toolbeltWidth
        let rightLimit = screenVisibleFrame.maxX
        var overage = windowFrame.maxX - rightLimit
        if overage > 0, toolbeltWidth - overage > 100 {
            windowFrame.size.width -= overage
            let viewWidth = windowFrame.size.width - decorationWidth
            let proposedToolbeltWidth = toolbeltWidth - overage
            let desiredNonToolbeltWidth = windowFrame.size.width - proposedToolbeltWidth
            toolbeltWidth = min(maxToolbeltWidthForViewWidth(viewWidth), proposedToolbeltWidth)
            windowFrame.size.width = desiredNonToolbeltWidth + toolbeltWidth
            overage = 0
        }
        if overage <= 0 && !NSEqualRects(initialWindowFrame, windowFrame) {
            didResizeWindow = true
        }
        return ShowToolbeltLayout(windowFrame: windowFrame,
                                  toolbeltWidth: toolbeltWidth,
                                  didResizeWindow: didResizeWindow)
    }

    static func toolbeltAppearance(tabStyle: iTermPreferencesTabStyle,
                                   minimalBackgroundIsDark: Bool) -> NSAppearance? {
        switch tabStyle {
        case .TAB_STYLE_MINIMAL:
            return NSAppearance(named: minimalBackgroundIsDark ? .darkAqua : .aqua)
        default:
            return nil
        }
    }

    @objc func finishToolbeltInitialization() {
        guard !hidingToolbeltShouldResizeWindowInitialized,
              let window = terminal?.window,
              let visibleFrame = window.screen?.visibleFrame else {
            return
        }
        hidingToolbeltShouldResizeWindow = Self.shouldResizeOnHideWhenInitialized(
            windowFrame: window.frame,
            screenVisibleFrame: visibleFrame
        )
        hidingToolbeltShouldResizeWindowInitialized = true
    }

    @objc(restoreArrangementStateWithHidingToolbeltShouldResizeWindow:)
    func restoreArrangementState(hidingToolbeltShouldResizeWindow: Bool) {
        self.hidingToolbeltShouldResizeWindow = hidingToolbeltShouldResizeWindow
        hidingToolbeltShouldResizeWindowInitialized = true
    }

    @objc var shouldShowToolbelt: Bool {
        terminal?.contentView?.shouldShowToolbelt ?? false
    }

    @objc func hideToolbelt() {
        guard shouldShowToolbelt else {
            return
        }
        toggleToolbeltVisibility(withSideEffects: true)
    }

    @objc func setDefaultToolbeltWidth() {
        guard let width = terminal?.contentView?.toolbelt?.frame.size.width else {
            return
        }
        iTermPreferences.setFloat(Double(width), forKey: kPreferenceKeyDefaultToolbeltWidth)
    }

    @objc func showToolbeltNotFullScreen() -> Bool {
        guard let terminal,
              let contentView = terminal.contentView,
              let window = terminal.window else {
            return false
        }
        let screenVisibleFrame = window.screen?.visibleFrame ?? .zero
        let decorationWidth = terminal.windowDecorationSize().width
        let layout = Self.computeShowToolbeltLayout(
            windowFrame: window.frame,
            screenVisibleFrame: screenVisibleFrame,
            toolbeltWidth: contentView.toolbeltWidth,
            decorationWidth: decorationWidth,
            maxToolbeltWidthForViewWidth: { contentView.maximumToolbeltWidth(forViewWidth: $0) }
        )
        contentView.toolbeltWidth = layout.toolbeltWidth
        if layout.didResizeWindow {
            window.setFrame(layout.windowFrame, display: true)
        }
        hidingToolbeltShouldResizeWindow = layout.didResizeWindow
        return layout.didResizeWindow
    }

    @objc(toggleToolbeltVisibilityWithSideEffects:)
    func toggleToolbeltVisibility(withSideEffects sideEffects: Bool) {
        guard let terminal,
              let contentView = terminal.contentView else {
            return
        }
        contentView.shouldShowToolbelt = !contentView.shouldShowToolbelt
        var didResizeWindow = false
        if contentView.shouldShowToolbelt {
            if !terminal.anyFullScreen() {
                didResizeWindow = showToolbeltNotFullScreen()
            }
            terminal.refreshTools()
        } else if !terminal.anyFullScreen() && hidingToolbeltShouldResizeWindow,
                  let window = terminal.window {
            var windowFrame = window.frame
            windowFrame.size.width -= contentView.toolbeltWidth
            didResizeWindow = true
            window.setFrame(windowFrame, display: true)
        }

        if !didResizeWindow {
            terminal.repositionWidgets()
            terminal.notifyTmuxOfWindowResize()
        }
        if sideEffects {
            for case let controller as TmuxController in terminal.uniqueTmuxControllers() ?? [] {
                controller.savePerWindowSettings()
            }
        }
    }

    @objc(growToolbeltBy:)
    func growToolbelt(by diff: CGFloat) -> CGFloat {
        guard let terminal,
              let contentView = terminal.contentView else {
            return 0
        }
        let before = contentView.toolbeltWidth
        contentView.toolbeltWidth = before + diff
        contentView.constrainToolbeltWidth()
        terminal.repositionWidgets()
        return contentView.toolbeltWidth - before
    }

    @objc func toolbeltDidFinishGrowing() {
        terminal?.fitTabsToWindow()
    }

    @objc func updateToolbeltAppearance() {
        guard let terminal,
              let contentView = terminal.contentView else {
            return
        }
        let rawStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        let style = iTermPreferencesTabStyle(rawValue: rawStyle) ?? .TAB_STYLE_AUTOMATIC
        let appearance = Self.toolbeltAppearance(
            tabStyle: style,
            minimalBackgroundIsDark: (terminal.minimalTabStyleBackgroundColor() as NSColor?)?.isDark ?? false
        )
        contentView.toolbelt?.appearance = appearance
        if !terminal.useSeparateStatusbarsPerPane() {
            contentView.statusBarViewController?.view.appearance = appearance
        }
    }

    @objc func currentShellProcessId() -> pid_t {
        guard let value = terminal?.currentSession()?.genericScope.value(forVariableName: iTermVariableKeySessionEffectiveSessionRootPid) as? NSNumber else {
            return 0
        }
        return value.int32Value
    }

    @objc func currentShellProcessInfoProvider() -> ProcessInfoProvider? {
        terminal?.currentSession()?.processInfoProvider
    }

    @objc func currentSessionNoteModel() -> SessionNoteModel? {
        terminal?.currentSession()?.sessionNoteModel
    }

    @objc func ensureCurrentSessionNoteModel() -> SessionNoteModel? {
        guard let session = terminal?.currentSession() else {
            return nil
        }
        if session.sessionNoteModel == nil {
            session.sessionNoteModel = SessionNoteModel()
        }
        return session.sessionNoteModel
    }

    @objc func currentSnippetTags() -> [String]? {
        guard let profile = terminal?.currentSession()?.profile else {
            return nil
        }
        return iTermProfilePreferences.object(forKey: KEY_SNIPPETS_FILTER, inProfile: profile) as? [String]
    }
}
