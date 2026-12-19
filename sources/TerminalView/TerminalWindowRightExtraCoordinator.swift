//
//  TerminalWindowRightExtraCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 2) to isolate right-gutter panel
//  window growth tracking, screen-edge clamping, and coalesced relayout.
//

import AppKit

@MainActor
@objc final class TerminalWindowRightExtraCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    private var pendingUpdate = false

    // Total width the window was grown by to accommodate right-gutter panels.
    // When a panel shrinks rightExtra, we undo at most this much width so
    // windows pinned to the screen edge stay pinned when panels hide.
    private var windowGrowthDelta: CGFloat = 0

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    @objc func invalidate() {
        pendingUpdate = false
    }

    // MARK: - Pure Helpers

    static func shouldSkipResizeWhenPinnedToRightEdge(
        beforeFrame: NSRect,
        screenVisibleFrame: NSRect,
        priorGrowthDelta: CGFloat
    ) -> Bool {
        let distanceToRightEdge = screenVisibleFrame.maxX - beforeFrame.maxX
        return distanceToRightEdge < 10 && priorGrowthDelta <= 0
    }

    static func correctedWidthDelta(
        beforeFrame: NSRect,
        afterFrame: NSRect,
        screenVisibleFrame: NSRect,
        priorGrowthDelta: CGFloat
    ) -> CGFloat {
        let rawDelta = afterFrame.size.width - beforeFrame.size.width
        var correctedDelta = rawDelta
        if rawDelta > 0 {
            let overage = afterFrame.maxX - screenVisibleFrame.maxX
            if overage > 0 {
                correctedDelta = max(0, rawDelta - overage)
            }
        } else if rawDelta < 0 && -rawDelta > priorGrowthDelta {
            correctedDelta = -priorGrowthDelta
        }
        return correctedDelta
    }

    static func updatedGrowthDelta(priorGrowthDelta: CGFloat, actualDelta: CGFloat) -> CGFloat {
        max(0, priorGrowthDelta + actualDelta)
    }

    // MARK: - Coordinator Entry Points

    @objc func rightExtraDidChange() {
        guard !pendingUpdate else {
            return
        }
        pendingUpdate = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingUpdate else {
                return
            }
            self.pendingUpdate = false
            self.rightExtraDidChangeImpl()
        }
    }

    @objc func rightExtraDidChangeImpl() {
        guard let terminal else {
            return
        }
        let needsGrow = requiresWindowGrow()
        terminal.updateSessionScrollbars()
        if terminal.anyFullScreen() {
            terminal.fitTabsToWindow()
            return
        }
        if !needsGrow {
            fitTabsAndTmux(in: terminal)
            return
        }
        guard let window = terminal.window else {
            terminal.fitTabsToWindow()
            return
        }
        let beforeFrame = window.frame
        guard let screen = window.screen else {
            terminal.fitTabsToWindow()
            return
        }
        let screenFrame = screen.visibleFrame

        if Self.shouldSkipResizeWhenPinnedToRightEdge(
            beforeFrame: beforeFrame,
            screenVisibleFrame: screenFrame,
            priorGrowthDelta: windowGrowthDelta
        ) {
            fitTabsAndTmux(in: terminal)
            return
        }

        terminal.fitWindow(toIdealizedTabsPreservingHeight: true)

        var correctedFrame = window.frame
        let rawDelta = correctedFrame.size.width - beforeFrame.size.width
        let correctedDelta = Self.correctedWidthDelta(
            beforeFrame: beforeFrame,
            afterFrame: correctedFrame,
            screenVisibleFrame: screenFrame,
            priorGrowthDelta: windowGrowthDelta
        )
        if correctedDelta != rawDelta {
            correctedFrame.size.width = beforeFrame.size.width + correctedDelta
            window.setFrame(correctedFrame, display: true)
        }
        let actualDelta = window.frame.size.width - beforeFrame.size.width
        windowGrowthDelta = Self.updatedGrowthDelta(
            priorGrowthDelta: windowGrowthDelta,
            actualDelta: actualDelta
        )

        fitTabsAndTmux(in: terminal)
    }

    @objc func requiresWindowGrow() -> Bool {
        guard let terminal else {
            return false
        }
        let currentTabSessions = terminal.currentTab()?.sessions() ?? []
        for session in terminal.allSessions() ?? [] {
            guard let view = session.view else {
                continue
            }
            if view.actualRightExtra == session.desiredRightExtra() {
                continue
            }
            if currentTabSessions.contains(where: { $0 === session }) {
                return true
            }
            guard let tab = terminal.tab(for: session) else {
                continue
            }
            let minSize = tab._minSessionSize(view, respectPinning: false)
            if view.frame.size.width < minSize.width {
                return true
            }
        }
        return false
    }

    private func fitTabsAndTmux(in terminal: PseudoTerminal) {
        terminal.fitTabsToWindow()
        for case let controller as TmuxController in terminal.uniqueTmuxControllers() ?? [] {
            controller.fitLayoutToWindows()
        }
    }
}
