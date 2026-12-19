//
//  TerminalWindowScreenAndMoveCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 4) to isolate screen-change handling,
//  window movement/anchor tracking, deminiaturization frame constraining,
//  deferred canonicalization, and restoration width adjustment.
//

import Cocoa

@objc final class TerminalWindowScreenAndMoveCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    private var inWindowDidChangeScreen = false
    private var windowIsMoving = false
    private var screenBeforeMoving: Int = NSNotFound
    private var constrainFrameAfterDeminiaturization = false
    private var inWindowDidMove = false
    @objc var backingScaleFactor: CGFloat = 0
    private var needsCanonicalize = false
    @objc var widthAdjustment: CGFloat = 0

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    // MARK: - Pure Helpers

    static func adjustedRect(
        _ rect: NSRect,
        windowType: iTermWindowType,
        widthAdjustment: CGFloat
    ) -> NSRect {
        switch windowType {
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return rect
        case .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY:
            var adjusted = rect
            adjusted.size.width += widthAdjustment
            return adjusted
        @unknown default:
            it_assert(false, "Unexpected window type \(windowType.rawValue)")
            return rect
        }
    }

    static func shouldDropScreenAnchor(
        wasMoving: Bool,
        isAnchored: Bool,
        screenBefore: Int,
        screenAfter: Int
    ) -> Bool {
        return wasMoving && isAnchored && screenAfter != screenBefore
    }

    static func shouldBounceMetalForBackingScaleChange(
        previous: CGFloat,
        current: CGFloat
    ) -> Bool {
        return current != previous
    }

    private static func screenIndex(for screen: NSScreen?) -> Int {
        guard let screen else {
            return NSNotFound
        }
        return MainActor.assumeIsolated {
            NSScreen.screens.firstIndex(of: screen) ?? NSNotFound
        }
    }

    // MARK: - Frame Constrain & Deferred Canonicalization

    @objc func markConstrainFrameAfterDeminiaturization() {
        constrainFrameAfterDeminiaturization = true
    }

    @objc func constrainFrameAfterDeminiaturizationIfNeeded() {
        guard constrainFrameAfterDeminiaturization else {
            return
        }
        constrainFrameAfterDeminiaturization = false
        guard let window = terminal?.window else {
            return
        }
        MainActor.assumeIsolated {
            let constrained = window.constrainFrameRect(window.frame, to: window.screen)
            window.setFrame(constrained, display: true, animate: false)
        }
    }

    @objc func markNeedsCanonicalize() {
        needsCanonicalize = true
    }

    @objc func canonicalizeIfNeeded() {
        if needsCanonicalize {
            terminal?.canonicalizeWindowFrame()
        }
        needsCanonicalize = false
    }

    // MARK: - Restoration Width Adjustment

    @objc(updateWidthAdjustmentForSavedScrollerWidth:preferredWidth:)
    func updateWidthAdjustment(savedScrollerWidth: CGFloat, preferredWidth: CGFloat) {
        widthAdjustment = preferredWidth - savedScrollerWidth
    }

    @objc func clearWidthAdjustment() {
        widthAdjustment = 0
    }

    @objc(rectByAdjustingWidth:)
    func rectByAdjustingWidth(_ rect: NSRect) -> NSRect {
        let windowType = terminal?.windowType() ?? .WINDOW_TYPE_NORMAL
        return Self.adjustedRect(rect, windowType: windowType, widthAdjustment: widthAdjustment)
    }

    @objc func didFinishRestoringWindow() {
        guard widthAdjustment != 0, let terminal, let window = terminal.window else {
            return
        }
        MainActor.assumeIsolated {
            let rect = rectByAdjustingWidth(window.frame)
            if !NSEqualRects(rect, window.frame) {
                window.setFrame(rect, display: true)
                terminal.fitTabsToWindow()
            }
        }
        widthAdjustment = 0
    }

    // MARK: - Screen Configuration & Transitions

    @objc func screenConfiguration() -> [[String: String]] {
        return MainActor.assumeIsolated {
            NSScreen.screens.map { screen in
                [
                    "frame": NSStringFromRect(screen.frame),
                    "visibleFrame": NSStringFromRect(screen.visibleFrame)
                ]
            }
        }
    }

    @objc func windowDidChangeScreen() {
        guard let terminal, let window = terminal.window else {
            return
        }
        if terminal.applyForceFrameIfNeeded() {
            return
        }
        let canonicalize = !terminal.shouldPreserveMiniaturizedFrame()
        if canonicalize && !inWindowDidChangeScreen {
            inWindowDidChangeScreen = true
            terminal.canonicalizeWindowFrame()
            inWindowDidChangeScreen = false
        }
        let scale = MainActor.assumeIsolated { window.backingScaleFactor }
        for session in terminal.allSessions() {
            session.updateMetalDriver()
            session.textview?.requestDelegateRedraw()
            session.didChangeScreen(scale)
        }
        if terminal.displayLayoutWindowChangedDisplay() {
            for tab in terminal.tabs() {
                tab.bounceMetal()
            }
        }
        MainActor.assumeIsolated {
            terminal.notifyViewsWindowDidMove(to: window.screen)
        }
    }

    @objc func screenParametersDidChange() {
        guard let terminal, let window = terminal.window else {
            return
        }
        terminal.canonicalizeWindowFrame()
        let scale = MainActor.assumeIsolated { window.backingScaleFactor }
        if Self.shouldBounceMetalForBackingScaleChange(previous: backingScaleFactor, current: scale) {
            backingScaleFactor = scale
            terminal.currentTab()?.bounceMetal()
        }
        terminal.displayLayoutParametersChanged()
        terminal.chaseAnchoredScreenIfNeeded()
    }

    // MARK: - Window Movement

    @objc func windowWillMove() {
        guard let terminal else {
            return
        }
        terminal.clearForceFrame()
        windowIsMoving = true
        screenBeforeMoving = MainActor.assumeIsolated {
            Self.screenIndex(for: terminal.window?.screen)
        }
    }

    @objc func windowDidMove() {
        guard let terminal, !inWindowDidMove else {
            return
        }
        inWindowDidMove = true
        defer {
            inWindowDidMove = false
        }
        let windowType = terminal.windowType()
        if windowType == .WINDOW_TYPE_MAXIMIZED || windowType == .WINDOW_TYPE_COMPACT_MAXIMIZED {
            terminal.canonicalizeWindowFrame()
        }
        terminal.saveTmuxWindowOrigins()
        let screenAfter = MainActor.assumeIsolated {
            Self.screenIndex(for: terminal.window?.screen)
        }
        if Self.shouldDropScreenAnchor(
            wasMoving: windowIsMoving,
            isAnchored: terminal.windowPositionerIsAnchoredToScreen(),
            screenBefore: screenBeforeMoving,
            screenAfter: screenAfter
        ) {
            terminal.clearWindowScreenAnchor()
        }
        windowIsMoving = false
        terminal.updateVariables()
    }
}
