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

    // MARK: - Screen Frame Selection & Canonicalization

    enum ScreenFrameKind {
        case fullScreen
        case edgeSpanning
        case visible
    }

    static func screenFrameKind(for windowType: iTermWindowType) -> ScreenFrameKind {
        switch windowType {
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN:
            return .fullScreen
        case .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS:
            return .edgeSpanning
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_CENTERED:
            return .visible
        @unknown default:
            it_assert(false, "Unexpected window type \(windowType.rawValue)")
            return .visible
        }
    }

    static func edgeSpanningScreenFrame(
        floats: Bool,
        menuBarHidden: Bool,
        hasAnotherAppsFullScreenWindow: Bool,
        screenFrame: NSRect,
        frameExceptMenuBar: NSRect,
        visibleFrameIgnoringHiddenDock: NSRect
    ) -> NSRect {
        if floats {
            if menuBarHidden && !hasAnotherAppsFullScreenWindow {
                return screenFrame
            }
            return frameExceptMenuBar
        }
        return visibleFrameIgnoringHiddenDock
    }

    static func visibleScreenFrame(
        floats: Bool,
        menuBarHidden: Bool,
        isFullScreen: Bool,
        activeLionFullScreenFrameOnSameScreen: NSRect?,
        otherScreenHasActiveLionFullScreen: Bool,
        screenFrame: NSRect,
        frameExceptMenuBar: NSRect,
        visibleFrame: NSRect
    ) -> NSRect {
        if floats {
            return menuBarHidden ? screenFrame : frameExceptMenuBar
        }
        if isFullScreen {
            return visibleFrame
        }
        if let sameScreenFrame = activeLionFullScreenFrameOnSameScreen {
            return sameScreenFrame
        }
        if otherScreenHasActiveLionFullScreen {
            return frameExceptMenuBar
        }
        return visibleFrame
    }

    @objc(isEdgeWindowType:)
    static func isEdgeWindowType(_ windowType: iTermWindowType) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS:
            return true
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_CENTERED:
            return false
        @unknown default:
            it_assert(false, "Unexpected window type \(windowType.rawValue)")
            return false
        }
    }

    @objc(movesWhenDraggedOntoSelfForWindowType:)
    static func movesWhenDraggedOntoSelf(windowType: iTermWindowType) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_CENTERED:
            return false
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY:
            return true
        @unknown default:
            it_assert(false, "Unexpected window type \(windowType.rawValue)")
            return true
        }
    }

    @objc(screenFrameForEdgeSpanningWindowsOnScreen:floats:)
    func screenFrameForEdgeSpanningWindows(on screen: NSScreen?, floats: Bool) -> NSRect {
        guard let screen else {
            return .zero
        }
        return MainActor.assumeIsolated {
            let menuBarHidden = !iTermMenuBarObserver.sharedInstance().menuBarVisible(on: screen)
            return Self.edgeSpanningScreenFrame(
                floats: floats,
                menuBarHidden: menuBarHidden,
                hasAnotherAppsFullScreenWindow: screen.it_hasAnotherAppsFullScreenWindow(),
                screenFrame: screen.frame,
                frameExceptMenuBar: screen.frameExceptMenuBar(),
                visibleFrameIgnoringHiddenDock: screen.visibleFrameIgnoringHiddenDock()
            )
        }
    }

    @objc(visibleFrameForScreen:floats:)
    func visibleFrame(for screen: NSScreen?, floats: Bool) -> NSRect {
        guard let screen else {
            return .zero
        }
        return MainActor.assumeIsolated {
            let menuBarHidden = !iTermMenuBarObserver.sharedInstance().menuBarVisible(on: screen)
            let isFullScreen = terminal?.fullScreen() ?? false
            var sameScreenLionFrame: NSRect?
            var otherScreenHasLionFullScreen = false

            if !floats && !isFullScreen {
                for term in iTermController.sharedInstance()?.terminals() ?? [] {
                    if term.lionFullScreen() && term.window?.isOnActiveSpace == true {
                        if term.window?.screen === screen {
                            sameScreenLionFrame = term.window?.frame
                            break
                        } else {
                            otherScreenHasLionFullScreen = true
                        }
                    }
                }
            }

            return Self.visibleScreenFrame(
                floats: floats,
                menuBarHidden: menuBarHidden,
                isFullScreen: isFullScreen,
                activeLionFullScreenFrameOnSameScreen: sameScreenLionFrame,
                otherScreenHasActiveLionFullScreen: otherScreenHasLionFullScreen,
                screenFrame: screen.frame,
                frameExceptMenuBar: screen.frameExceptMenuBar(),
                visibleFrame: screen.visibleFrame
            )
        }
    }

    @objc(screenFrameWithFloats:)
    func screenFrame(floats: Bool) -> NSRect {
        guard let terminal else {
            return .zero
        }
        return MainActor.assumeIsolated {
            let screen = terminal.window?.screen
            switch Self.screenFrameKind(for: terminal.windowType()) {
            case .fullScreen:
                return screen?.frame ?? .zero
            case .edgeSpanning:
                return screenFrameForEdgeSpanningWindows(on: screen, floats: floats)
            case .visible:
                return visibleFrame(for: screen, floats: floats)
            }
        }
    }

    @objc(canonicalFrameForScreen:windowFrame:preserveSize:percentage:windowType:windowSizeHelper:scrollbarWidth:floats:)
    func canonicalFrame(
        for screen: NSScreen?,
        windowFrame: NSRect,
        preserveSize: Bool,
        percentage: iTermPercentage,
        windowType: iTermWindowType,
        windowSizeHelper: TerminalWindowSizeHelper,
        scrollbarWidth: CGFloat,
        floats: Bool
    ) -> NSRect {
        guard let terminal else {
            return .zero
        }
        return MainActor.assumeIsolated {
            let screenVisibleFrame = visibleFrame(for: screen, floats: floats)
            let screenVisibleFrameIgnoringHiddenDock = screenFrameForEdgeSpanningWindows(on: screen, floats: floats)
            let decorationSize = terminal.windowDecorationSize()

            if terminal.tabs().isEmpty {
                return terminal.window?.frame ?? .zero
            }
            guard let textView = terminal.currentSession()?.textview,
                  textView.lineHeight != 0,
                  textView.charWidth != 0 else {
                return terminal.window?.frame ?? .zero
            }

            let canonicalizer = FrameCanonicalizer(
                preserveSize: preserveSize,
                windowType: windowType,
                screenVisibleFrame: screenVisibleFrame,
                screenVisibleFrameIgnoringHiddenDock: screenVisibleFrameIgnoringHiddenDock,
                initialFrame: windowFrame,
                cellSize: NSSize(width: textView.charWidth, height: textView.lineHeight),
                percentage: percentage,
                decorationSize: NSSize(width: scrollbarWidth, height: decorationSize.height),
                windowSizeHelper: windowSizeHelper,
                screen: screen,
                window: terminal.window
            )
            return canonicalizer.canonicalized()
        }
    }

    // MARK: - Miniaturized Frame & Post-Drag Origin Policies

    static func shouldPreserveMiniaturizedFrame(
        isMiniaturized: Bool,
        windowType: iTermWindowType
    ) -> Bool {
        guard isMiniaturized else {
            return false
        }
        switch windowType {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_ACCESSORY:
            return true
        case .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_COMPACT:
            return false
        @unknown default:
            return false
        }
    }

    @objc func shouldPreserveMiniaturizedFrame() -> Bool {
        guard let terminal else { return false }
        let isMiniaturized = MainActor.assumeIsolated {
            terminal.window?.isMiniaturized ?? false
        }
        return Self.shouldPreserveMiniaturizedFrame(
            isMiniaturized: isMiniaturized,
            windowType: terminal.windowType()
        )
    }

    @objc(shouldRestoreOriginAfterTabDragForWindowType:)
    static func shouldRestoreOriginAfterTabDrag(windowType: iTermWindowType) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_ACCESSORY:
            return true
        case .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return false
        @unknown default:
            return false
        }
    }

    // MARK: - Canonicalize Window Frame (Wave 15)

    enum CanonicalizeAction: Equatable {
        case updateScrollbarsAndFitTabs
        case setCanonicalFrame
        case setTraditionalFullScreenFrame
    }

    static func canonicalizeAction(for windowType: iTermWindowType) -> CanonicalizeAction {
        switch windowType {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_ACCESSORY:
            return .updateScrollbarsAndFitTabs
        case .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS:
            return .setCanonicalFrame
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return .setTraditionalFullScreenFrame
        @unknown default:
            return .updateScrollbarsAndFitTabs
        }
    }

    static func shouldFitTabsAfterTraditionalFullScreenCanonicalize(
        changedScrollBars: Bool,
        originalSize: NSSize,
        newSize: NSSize
    ) -> Bool {
        changedScrollBars && NSEqualSizes(newSize, originalSize)
    }

    @MainActor
    @objc(canonicalizeWindowFrameWithFallbackScreen:updateScrollbars:notifyTmuxScrollbarChange:updateToolbeltFrame:)
    func canonicalizeWindowFrame(
        fallbackScreen: () -> NSScreen?,
        updateScrollbars: () -> Bool,
        notifyTmuxScrollbarChange: () -> Void,
        updateToolbeltFrame: (NSWindow) -> Void
    ) {
        guard let terminal else {
            return
        }
        if terminal.ptyWindow()?.it_isMovingScreen == true {
            markNeedsCanonicalize()
            RLog("Moving screens so don't canonicalize")
            return
        }
        guard let window = terminal.window else {
            return
        }
        guard let screen = window.screen ?? fallbackScreen() else {
            // Headless
            return
        }
        switch Self.canonicalizeAction(for: terminal.windowType()) {
        case .updateScrollbarsAndFitTabs:
            if updateScrollbars() {
                terminal.fitTabsToWindow()
            }
        case .setCanonicalFrame:
            let desiredWindowFrame = terminal.canonicalFrame(for: screen)
            if desiredWindowFrame.size.width > 0 && desiredWindowFrame.size.height > 0 {
                window.setFrame(desiredWindowFrame, display: true)
            }
        case .setTraditionalFullScreenFrame:
            if screen.frame.size.width > 0 {
                let changedScrollBars = updateScrollbars()
                let originalSize = window.frame.size
                let canonical = terminal.canonicalFrame(for: screen)
                window.setFrame(canonical, display: true)
                let newSize = window.frame.size
                if Self.shouldFitTabsAfterTraditionalFullScreenCanonicalize(
                    changedScrollBars: changedScrollBars,
                    originalSize: originalSize,
                    newSize: newSize
                ) {
                    RLog("Fitting tabs to window when canonicalizing fullscreen window because of scrollbar change")
                    terminal.fitTabsToWindow()
                    notifyTmuxScrollbarChange()
                }
            }
        }
        updateToolbeltFrame(window)
    }

    // MARK: - Wave 19: Window Collection Behavior

    @objc(desiredWindowCollectionBehaviorWithCurrent:windowType:spaceSetting:hotkeyWindowType:hotkeyWindowsExcludedFromCycling:isHotKeyWindowOpen:)
    static func desiredWindowCollectionBehavior(
        current: NSWindow.CollectionBehavior,
        windowType: iTermWindowType,
        spaceSetting: iTermProfileSpaceSetting,
        hotkeyWindowType: iTermHotkeyWindowType,
        hotkeyWindowsExcludedFromCycling: Bool,
        isHotKeyWindowOpen: Bool
    ) -> NSWindow.CollectionBehavior {
        if windowType == .WINDOW_TYPE_ACCESSORY {
            return [.fullScreenAuxiliary, .managed, .participatesInCycle]
        }
        var result = current
        if spaceSetting == .joinsAllSpaces {
            result.insert(.canJoinAllSpaces)
        }
        switch hotkeyWindowType {
        case .none:
            // This allows the window to enter Lion fullscreen.
            result.insert(.fullScreenPrimary)
            return result
        case .regular, .floatingPanel, .floatingWindow:
            result.insert(.fullScreenAuxiliary)
            let excludeFromCycling = hotkeyWindowsExcludedFromCycling || !isHotKeyWindowOpen
            if excludeFromCycling {
                result.insert(.ignoresCycle)
                result.remove(.participatesInCycle)
            } else {
                result.remove(.ignoresCycle)
                result.insert(.participatesInCycle)
            }
        @unknown default:
            break
        }
        return result
    }

    // MARK: - Wave 22: Detached Window For Dragged Tab

    static func shouldUsePointScreenForDraggedTabWindow(windowType: iTermWindowType) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_COMPACT:
            return false
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_ACCESSORY:
            return true
        @unknown default:
            return true
        }
    }

    struct DraggedTabWindowTypes: Equatable {
        let windowType: iTermWindowType
        let savedWindowType: iTermWindowType
    }

    static func draggedTabWindowTypes(
        currentWindowType: iTermWindowType,
        savedWindowType: iTermWindowType,
        lionFullScreen: Bool,
        defaultWindowType: iTermWindowType
    ) -> DraggedTabWindowTypes {
        let realWindowType: iTermWindowType = lionFullScreen ? .WINDOW_TYPE_LION_FULL_SCREEN : currentWindowType
        switch iTermThemedWindowType(realWindowType) {
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return DraggedTabWindowTypes(
                windowType: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
                savedWindowType: savedWindowType
            )
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS:
            return DraggedTabWindowTypes(
                windowType: defaultWindowType,
                savedWindowType: defaultWindowType
            )
        case .WINDOW_TYPE_LION_FULL_SCREEN:
            return DraggedTabWindowTypes(
                windowType: savedWindowType,
                savedWindowType: savedWindowType
            )
        case .WINDOW_TYPE_ACCESSORY:
            return DraggedTabWindowTypes(
                windowType: .WINDOW_TYPE_ACCESSORY,
                savedWindowType: .WINDOW_TYPE_ACCESSORY
            )
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_NO_TITLE_BAR:
            return DraggedTabWindowTypes(
                windowType: currentWindowType,
                savedWindowType: currentWindowType
            )
        @unknown default:
            return DraggedTabWindowTypes(
                windowType: currentWindowType,
                savedWindowType: currentWindowType
            )
        }
    }

    enum DraggedTabPostCreateAction: Equatable {
        case setFrameOrigin
        case makeKeyAndUpdatePresentation
        case none
    }

    static func draggedTabPostCreateAction(newWindowType: iTermWindowType) -> DraggedTabPostCreateAction {
        switch iTermThemedWindowType(newWindowType) {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY:
            return .setFrameOrigin
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return .makeKeyAndUpdatePresentation
        case .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS:
            return .none
        @unknown default:
            return .none
        }
    }

    @MainActor
    @objc(terminalDraggedFromAnotherWindowAtPoint:)
    func terminalDraggedFromAnotherWindow(at point: NSPoint) -> PseudoTerminal? {
        guard let terminal else {
            return nil
        }
        let screen: Int32 = Self.shouldUsePointScreenForDraggedTabWindow(windowType: terminal.windowType())
            ? terminal.screenIndex(at: point)
            : -1
        let types = Self.draggedTabWindowTypes(
            currentWindowType: terminal.windowType(),
            savedWindowType: terminal.savedWindowType(),
            lionFullScreen: terminal.lionFullScreen(),
            defaultWindowType: iTermWindowDefaultType()
        )
        guard let term = PseudoTerminal(
            smartLayout: false,
            windowType: types.windowType,
            savedWindowType: types.savedWindowType,
            percentage: terminal.windowPercentage,
            screen: screen,
            profile: terminal.initialProfile
        ) else {
            return nil
        }
        term.wasDraggedFromAnotherWindow = true
        term.copySettings(from: terminal)
        iTermController.sharedInstance()?.addTerminalWindow(term)

        switch Self.draggedTabPostCreateAction(newWindowType: types.windowType) {
        case .setFrameOrigin:
            term.window?.setFrameOrigin(point)
        case .makeKeyAndUpdatePresentation:
            term.window?.makeKeyAndOrderFront(nil)
            iTermPresentationController.sharedInstance().update()
        case .none:
            break
        }
        return term
    }

    // MARK: - Wave 26 Screen Movement

    static func movedWindowFrame(originalFrame: NSRect,
                                 sourceScreenFrame: NSRect,
                                 destinationScreenFrame: NSRect) -> NSRect {
        guard sourceScreenFrame.size.width > 0 && sourceScreenFrame.size.height > 0 else {
            return NSRect(
                x: destinationScreenFrame.origin.x,
                y: destinationScreenFrame.origin.y,
                width: min(originalFrame.size.width, destinationScreenFrame.size.width),
                height: min(originalFrame.size.height, destinationScreenFrame.size.height)
            )
        }
        let originOffset = NSPoint(
            x: originalFrame.origin.x - sourceScreenFrame.origin.x,
            y: originalFrame.origin.y - sourceScreenFrame.origin.y
        )
        let offsetFraction = NSPoint(
            x: originOffset.x / sourceScreenFrame.size.width,
            y: originOffset.y / sourceScreenFrame.size.height
        )
        let destinationOrigin = NSPoint(
            x: destinationScreenFrame.origin.x + offsetFraction.x * destinationScreenFrame.size.width,
            y: destinationScreenFrame.origin.y + offsetFraction.y * destinationScreenFrame.size.height
        )
        var destinationFrame = NSRect(
            origin: destinationOrigin,
            size: NSSize(
                width: min(originalFrame.size.width, destinationScreenFrame.size.width),
                height: min(originalFrame.size.height, destinationScreenFrame.size.height)
            )
        )
        let xOverage = max(0, destinationFrame.maxX - destinationScreenFrame.maxX)
        destinationFrame.origin.x = max(destinationScreenFrame.origin.x, destinationFrame.origin.x - xOverage)
        let yOverage = max(0, destinationFrame.maxY - destinationScreenFrame.maxY)
        destinationFrame.origin.y = max(destinationScreenFrame.origin.y, destinationFrame.origin.y - yOverage)
        return destinationFrame
    }

    @objc(moveToScreen:)
    func move(toScreen screen: NSScreen?) {
        guard let terminal,
              let window = terminal.window,
              let currentScreen = window.screen,
              let screen else {
            return
        }
        let originalFrame = window.frame
        let isFullScreen = terminal.fullScreen()
        let sourceScreenFrame = isFullScreen ? currentScreen.frame : currentScreen.visibleFrame
        let destinationScreenFrame = isFullScreen ? screen.frame : screen.visibleFrame
        let destinationFrame = Self.movedWindowFrame(
            originalFrame: originalFrame,
            sourceScreenFrame: sourceScreenFrame,
            destinationScreenFrame: destinationScreenFrame
        )
        RLog("Failed to move window. Current screen is \(currentScreen). Desired screen is \(screen). originalFrame=\(NSStringFromRect(originalFrame)) destinationFrame=\(NSStringFromRect(destinationFrame)) sourceScreenFrame=\(NSStringFromRect(sourceScreenFrame)) destinationScreenFrame=\(NSStringFromRect(destinationScreenFrame))")
        window.setFrame(destinationFrame, display: false)
        terminal.canonicalizeWindowFrame()
    }

    // MARK: - Wave 30 Screen Selection, Anchor Clear, Lookup & Rect Equality

    enum PreferredScreenChoice: Equatable {
        case none
        case anchored(Int)
        case currentWindow
        case firstProfile(Int)
        case firstAvailable
    }

    static func preferredScreenChoice(
        screenCount: Int,
        isAnchored: Bool,
        anchoredScreenNumber: Int,
        hasCurrentWindowScreen: Bool,
        screenNumberFromFirstProfile: Int
    ) -> PreferredScreenChoice {
        guard screenCount > 0 else {
            return .none
        }
        if isAnchored && anchoredScreenNumber >= 0 && anchoredScreenNumber < screenCount {
            return .anchored(anchoredScreenNumber)
        }
        if hasCurrentWindowScreen {
            return .currentWindow
        }
        if screenNumberFromFirstProfile >= 0 && screenNumberFromFirstProfile < screenCount {
            return .firstProfile(screenNumberFromFirstProfile)
        }
        return .firstAvailable
    }

    static func shouldClearScreenAnchor(
        isAnchored: Bool,
        anchoredScreenNumber: Int,
        screenCount: Int,
        currentScreenFrame: NSRect?,
        targetScreenFrame: NSRect
    ) -> Bool {
        guard isAnchored else {
            return false
        }
        guard anchoredScreenNumber >= 0 && anchoredScreenNumber < screenCount,
              let currentScreenFrame else {
            return true
        }
        return !NSEqualRects(currentScreenFrame, targetScreenFrame)
    }

    static func screenIndex(containing point: NSPoint, in screenFrames: [NSRect]) -> Int {
        for (index, frame) in screenFrames.enumerated() {
            if NSPointInRect(point, frame) {
                return index
            }
        }
        return 0
    }

    static func approximatelyEqualRects(_ lhs: NSRect, _ rhs: NSRect, epsilon: Double) -> Bool {
        abs(lhs.minX - rhs.minX) <= epsilon &&
            abs(lhs.maxX - rhs.maxX) <= epsilon &&
            abs(lhs.minY - rhs.minY) <= epsilon &&
            abs(lhs.maxY - rhs.maxY) <= epsilon
    }

    @objc func ensureSaneFrame() {
        guard let window = terminal?.window else {
            return
        }
        MainActor.assumeIsolated {
            var recommendedOrigin = window.frame.origin
            let fractionOnScreen = NSScreen.fractionOfFrame(onAnyScreen: window.frame,
                                                            recommendedOrigin: &recommendedOrigin)
            if fractionOnScreen < 0.05 {
                RLog("Frame \(NSStringFromRect(window.frame)) is \(fractionOnScreen) percent onscreen. Move to \(NSStringFromPoint(recommendedOrigin))")
                window.setFrameOrigin(recommendedOrigin)
            }
        }
    }

    @MainActor
    @objc func resolvedScreen() -> NSScreen? {
        guard let terminal else {
            return nil
        }
        let screens = NSScreen.screens
        let anchoredScreenNumber = Int(terminal.anchoredScreenNumberValue)
        let screenNumberFromFirstProfile = Int(terminal.screenNumberFromFirstProfileValue)
        let choice = Self.preferredScreenChoice(
            screenCount: screens.count,
            isAnchored: terminal.windowPositionerIsAnchoredToScreen(),
            anchoredScreenNumber: anchoredScreenNumber,
            hasCurrentWindowScreen: terminal.window?.screen != nil,
            screenNumberFromFirstProfile: screenNumberFromFirstProfile
        )
        switch choice {
        case .none:
            RLog("We are headless")
            return nil
        case .anchored(let index):
            RLog("Anchor screen preference \(index) respected")
            return screens[index]
        case .currentWindow:
            RLog("Not anchored, or anchored screen does not exist. Using current screen.")
            return terminal.window?.screen
        case .firstProfile(let index):
            RLog("Using screen number from first profile \(index)")
            return screens[index]
        case .firstAvailable:
            RLog("Using first screen because screen number from first profile is \(screenNumberFromFirstProfile)")
            return screens.first
        }
    }

    @objc(terminalWindowWillMoveToScreen:)
    func terminalWindowWillMove(to screen: NSScreen) {
        guard let terminal else {
            return
        }
        MainActor.assumeIsolated {
            RLog("moving to screen with frame \(NSStringFromRect(screen.frame)). self=\(terminal)")
            guard terminal.windowPositionerIsAnchoredToScreen() else {
                RLog("Not anchored, do nothing")
                return
            }
            let screens = NSScreen.screens
            let anchoredScreenNumber = Int(terminal.anchoredScreenNumberValue)
            let currentScreenFrame: NSRect? = (anchoredScreenNumber >= 0 && anchoredScreenNumber < screens.count)
                ? screens[anchoredScreenNumber].frame
                : nil
            if Self.shouldClearScreenAnchor(
                isAnchored: true,
                anchoredScreenNumber: anchoredScreenNumber,
                screenCount: screens.count,
                currentScreenFrame: currentScreenFrame,
                targetScreenFrame: screen.frame
            ) {
                if let currentScreenFrame {
                    RLog("Current screen has frame \(NSStringFromRect(currentScreenFrame)). Moving.")
                } else {
                    RLog("Am anchored to screen \(anchoredScreenNumber) but there aren't that many screens. Unanchor")
                }
                terminal.clearWindowScreenAnchor()
            } else {
                RLog("New screen has same frame. Doing nothing.")
            }
        }
    }

    @objc(screenIndexForPoint:)
    func screenIndex(for point: NSPoint) -> Int32 {
        MainActor.assumeIsolated {
            let frames = NSScreen.screens.map { $0.frame }
            let index = Self.screenIndex(containing: point, in: frames)
            if !frames.contains(where: { NSPointInRect(point, $0) }) {
                RLog("Point \(point.x),\(point.y) not in any screen")
            }
            return Int32(index)
        }
    }

    @objc func moveToPreferredScreen() {
        guard let terminal, terminal.screenNumberFromFirstProfileValue == -2 else {
            return
        }
        MainActor.assumeIsolated {
            let cursor = NSEvent.mouseLocation
            for (index, screen) in NSScreen.screens.enumerated() {
                if NSPointInRect(cursor, screen.frame) {
                    terminal.setAnchoredScreenNumberValue(Int32(index))
                    RLog("Move window to screen \(index) \(NSStringFromRect(screen.frame))")
                    break
                }
            }
        }
    }

    @objc func isWindowMaximized() -> Bool {
        guard let window = terminal?.window else {
            return false
        }
        return MainActor.assumeIsolated {
            guard let screen = window.screen else {
                return false
            }
            return Self.approximatelyEqualRects(window.frame, screen.visibleFrame, epsilon: 0.5)
        }
    }

    // MARK: - Wave 35 Pure Policies

    static func preferredScreenNumber(
        screenNumber: Int32,
        windowType: iTermWindowType,
        defaultScreenIndex: Int?,
        cursorScreenIndex: Int?
    ) -> Int32 {
        if (windowType == .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN ||
            windowType == .WINDOW_TYPE_LION_FULL_SCREEN) &&
            screenNumber == -1 {
            return Int32(defaultScreenIndex ?? 0)
        } else if screenNumber == -2 {
            return Int32(cursorScreenIndex ?? 0)
        } else {
            return screenNumber
        }
    }

    static func anchoredScreenResolution(
        screenNumber: Int32,
        screenCount: Int
    ) -> (screenIndex: Int?, anchoredNumber: Int32) {
        if screenNumber == -1 || Int(screenNumber) >= screenCount {
            return (nil, -1)
        } else if screenNumber >= 0 {
            return (Int(screenNumber), screenNumber)
        } else {
            return (nil, screenNumber)
        }
    }

    static func shouldChaseAnchoredScreen(
        chaseEnabled: Bool,
        isAnchored: Bool,
        anchoredScreenNumber: Int32,
        currentScreenIndex: Int?,
        screenCount: Int
    ) -> Bool {
        return chaseEnabled &&
            isAnchored &&
            anchoredScreenNumber >= 0 &&
            Int(anchoredScreenNumber) < screenCount &&
            currentScreenIndex != Int(anchoredScreenNumber)
    }

    static func shouldApplyForceFrame(
        currentFrame: NSRect,
        forceFrame: NSRect,
        timeSinceBoot: TimeInterval,
        forceFrameUntil: TimeInterval,
        screenConfigMatches: Bool
    ) -> Bool {
        return !NSEqualRects(currentFrame, forceFrame) &&
            !NSEqualRects(.zero, forceFrame) &&
            timeSinceBoot < forceFrameUntil &&
            screenConfigMatches
    }

    static func unionVisibleFrame(of screenVisibleFrames: [NSRect]) -> NSRect {
        return screenVisibleFrames.reduce(.zero) { NSUnionRect($0, $1) }
    }

    // MARK: - Wave 36 Pure Policies

    @objc(resolveInitialFrameForWindowType:defaultFrame:visibleFrameIgnoringHiddenDock:traditionalFullScreenFrame:isAnchoredToScreen:baseVisibleFrame:destinationVisibleFrame:)
    static func resolveInitialFrame(
        windowType: iTermWindowType,
        defaultFrame: NSRect,
        visibleFrameIgnoringHiddenDock: NSRect,
        traditionalFullScreenFrame: NSRect,
        isAnchoredToScreen: Bool,
        baseVisibleFrame: NSRect,
        destinationVisibleFrame: NSRect
    ) -> TerminalWindowInitialFrameResolution {
        switch windowType {
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_MAXIMIZED:
            return TerminalWindowInitialFrameResolution(
                initialFrame: visibleFrameIgnoringHiddenDock,
                setOldFrameToDefault: false,
                oldFrameSizeIsBogus: false,
                unknownWindowType: false
            )

        case .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return TerminalWindowInitialFrameResolution(
                initialFrame: traditionalFullScreenFrame,
                setOldFrameToDefault: true,
                oldFrameSizeIsBogus: true,
                unknownWindowType: false
            )

        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_ACCESSORY:
            return TerminalWindowInitialFrameResolution(
                initialFrame: anchoredInitialFrame(
                    defaultFrame: defaultFrame,
                    isAnchoredToScreen: isAnchoredToScreen,
                    baseVisibleFrame: baseVisibleFrame,
                    destinationVisibleFrame: destinationVisibleFrame
                ),
                setOldFrameToDefault: false,
                oldFrameSizeIsBogus: false,
                unknownWindowType: false
            )

        @unknown default:
            return TerminalWindowInitialFrameResolution(
                initialFrame: anchoredInitialFrame(
                    defaultFrame: defaultFrame,
                    isAnchoredToScreen: isAnchoredToScreen,
                    baseVisibleFrame: baseVisibleFrame,
                    destinationVisibleFrame: destinationVisibleFrame
                ),
                setOldFrameToDefault: false,
                oldFrameSizeIsBogus: false,
                unknownWindowType: true
            )
        }
    }

    private static func anchoredInitialFrame(
        defaultFrame: NSRect,
        isAnchoredToScreen: Bool,
        baseVisibleFrame: NSRect,
        destinationVisibleFrame: NSRect
    ) -> NSRect {
        var initialFrame = defaultFrame
        guard isAnchoredToScreen else {
            return initialFrame
        }
        let basePoint = baseVisibleFrame.origin
        let xOffset = initialFrame.origin.x - basePoint.x
        let yOffset = initialFrame.origin.y - basePoint.y
        var destPoint = destinationVisibleFrame.origin
        destPoint.x += xOffset
        destPoint.y += yOffset
        let xOver = destPoint.x + initialFrame.size.width - (destinationVisibleFrame.origin.x + destinationVisibleFrame.size.width)
        let yOver = destPoint.y + initialFrame.size.height - (destinationVisibleFrame.origin.y + destinationVisibleFrame.size.height)
        if xOver > 0 {
            destPoint.x -= xOver
        }
        if yOver > 0 {
            destPoint.y -= yOver
        }
        initialFrame.origin = destPoint
        return initialFrame
    }

    @objc(sanitizedSavedWindowTypeForSavedWindowType:windowType:defaultWindowType:)
    static func sanitizedSavedWindowType(
        savedWindowType: iTermWindowType,
        windowType: iTermWindowType,
        defaultWindowType: iTermWindowType
    ) -> iTermWindowType {
        guard savedWindowType == .WINDOW_TYPE_LION_FULL_SCREEN ||
                savedWindowType == .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN else {
            return savedWindowType
        }
        if windowType == .WINDOW_TYPE_LION_FULL_SCREEN ||
            windowType == .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN {
            return defaultWindowType
        }
        return windowType
    }

    static func minimumWindowWidth(tabMinWidths: [CGFloat], floor: Float) -> Float {
        var minWidth = floor
        for width in tabMinWidths {
            minWidth = max(minWidth, Float(width))
        }
        return minWidth
    }
}

@objcMembers final class TerminalWindowInitialFrameResolution: NSObject {
    let initialFrame: NSRect
    let setOldFrameToDefault: Bool
    let oldFrameSizeIsBogus: Bool
    let unknownWindowType: Bool

    init(
        initialFrame: NSRect,
        setOldFrameToDefault: Bool,
        oldFrameSizeIsBogus: Bool,
        unknownWindowType: Bool
    ) {
        self.initialFrame = initialFrame
        self.setOldFrameToDefault = setOldFrameToDefault
        self.oldFrameSizeIsBogus = oldFrameSizeIsBogus
        self.unknownWindowType = unknownWindowType
    }
}
