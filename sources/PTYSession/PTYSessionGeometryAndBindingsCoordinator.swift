//
//  PTYSessionGeometryAndBindingsCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 8) to isolate window-adjustment guarding,
//  saved grid size, jiggle scheduling, and profile expression bindings.
//

import Cocoa

@objc final class PTYSessionGeometryAndBindingsCoordinator: NSObject {
    private weak var session: PTYSession?

    @objc var windowAdjustmentDisabled: Bool = false
    @objc var savedGridSize: VT100GridSize = VT100GridSizeMake(0, 0)
    @objc var jiggleUponAttach: Bool = false
    @objc private(set) var needsJiggle: Bool = false

    private var bindings: [String: iTermExpressionObserver] = [:]
    @objc var bindingCount: Int { bindings.count }

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - Pure Helpers

    static func clampedGridSize(_ size: VT100GridSize) -> VT100GridSize {
        return VT100GridSizeMake(max(1, size.width), max(1, size.height))
    }

    // MARK: - Window Adjustment Guard

    @objc(withWindowAdjustmentDisabled:)
    func withWindowAdjustmentDisabled(_ block: () -> Void) {
        let saved = windowAdjustmentDisabled
        windowAdjustmentDisabled = true
        defer {
            windowAdjustmentDisabled = saved
        }
        block()
    }

    // MARK: - Jiggle Scheduling

    @objc(setNeedsJiggle:initializationFinished:)
    func setNeedsJiggle(_ newValue: Bool, initializationFinished: Bool) {
        guard initializationFinished, needsJiggle != newValue else {
            return
        }
        needsJiggle = newValue
        if newValue {
            DispatchQueue.main.async { [weak self] in
                self?.jiggleIfNeeded()
            }
        }
    }

    @objc func jiggleIfNeeded() {
        guard needsJiggle else {
            return
        }
        needsJiggle = false
        session?.performJiggle()
    }

    // MARK: - Profile Expression Bindings

    @objc func removeBindings() {
        for observer in bindings.values {
            observer.invalidate()
        }
        bindings.removeAll()
    }

    @objc(makeBindings:)
    func makeBindings(_ rawBindings: [String: String]) {
        guard let session else {
            return
        }
        let myScope = session.genericScope
        for (key, expression) in rawBindings {
            let observer = iTermExpressionObserver(
                string: expression,
                scope: myScope,
                sideEffectsAllowed: false,
                observer: { [weak session] valueWithPlaceholders, _ in
                    iTermExpressionEvaluator.evaluateExpression(
                        expression,
                        timeout: 30,
                        sideEffectsAllowed: true,
                        scope: myScope
                    ) { value, _, _ in
                        session?.notifyBoundVariableDidChange(key, value: value)
                    }
                    return valueWithPlaceholders
                }
            )
            bindings[key] = observer
        }
    }

    @objc(updateBindingsFromProfile:)
    func updateBindings(fromProfile profile: [AnyHashable: Any]) {
        removeBindings()
        if let rawBindings = iTermProfilePreferences.object(forKey: KEY_BINDINGS, inProfile: profile) as? [String: String] {
            makeBindings(rawBindings)
        }
    }

    // MARK: - Split Profile & Grid Alignment

    @objc(overUnderForProposedSize:vertically:showTitle:titleHeight:showBottomStatusBar:statusBarHeight:topBottomMargins:sideMargins:lineHeight:charWidth:)
    static func overUnder(
        proposedSize: Int32,
        vertically: Bool,
        showTitle: Bool,
        titleHeight: CGFloat,
        showBottomStatusBar: Bool,
        statusBarHeight: CGFloat,
        topBottomMargins: Int32,
        sideMargins: Int32,
        lineHeight: CGFloat,
        charWidth: CGFloat
    ) -> Int32 {
        if vertically {
            var result = Int(proposedSize)
            if showTitle {
                result -= Int(titleHeight)
            }
            if showBottomStatusBar {
                result -= Int(statusBarHeight)
            }
            result -= Int(topBottomMargins) * 2
            let iLineHeight = Int(lineHeight)
            if iLineHeight == 0 {
                return 0
            }
            result %= iLineHeight
            if result > iLineHeight / 2 {
                result -= iLineHeight
            }
            return Int32(result)
        } else {
            let remaining = CGFloat(proposedSize) - CGFloat(sideMargins * 2)
            if charWidth <= 0 {
                return 0
            }
            var remainder = fmod(remaining, charWidth)
            if remainder > charWidth / 2.0 {
                remainder -= charWidth
            }
            return Int32(round(remainder))
        }
    }

    static func resolvedSplitProfile(
        useDivorcedProfileToSplit: Bool,
        isDivorced: Bool,
        currentProfile: [AnyHashable: Any]?,
        originalProfile: [AnyHashable: Any]?,
        lookupByGUID: (String) -> [AnyHashable: Any]?,
        defaultProfile: () -> [AnyHashable: Any]?,
        sshCommandLine: String?
    ) -> [AnyHashable: Any]? {
        if useDivorcedProfileToSplit && isDivorced {
            return currentProfile
        }
        var result: [AnyHashable: Any]?
        if let originalProfile, let guid = originalProfile[KEY_GUID] as? String {
            result = lookupByGUID(guid)
        }
        if result == nil {
            result = currentProfile
        }
        if result == nil {
            result = originalProfile
        }
        if result == nil {
            result = defaultProfile()
        }
        if let sshCommandLine, let base = result {
            var merged = base
            merged[KEY_SSH_CONFIG] = [AnyHashable: Any]()
            merged[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeSSHValue
            merged[KEY_COMMAND_LINE] = sshCommandLine
            result = merged
        }
        return result
    }

    @objc(profileForSplitWithSSHCommandLine:)
    func profileForSplit(sshCommandLine: String?) -> [AnyHashable: Any]? {
        guard let session else {
            return nil
        }
        let model = ProfileModel.sharedInstance()
        return Self.resolvedSplitProfile(
            useDivorcedProfileToSplit: iTermAdvancedSettingsModel.useDivorcedProfileToSplit(),
            isDivorced: session.isDivorced,
            currentProfile: session.profile,
            originalProfile: session.originalProfile,
            lookupByGUID: { guid in model?.bookmark(withGuid: guid) },
            defaultProfile: { model?.defaultBookmark() },
            sshCommandLine: sshCommandLine
        )
    }

    // MARK: - Scrollview Geometry, Timestamps & Right Extra (Wave 16)

    @objc(desiredTimestampsModeForProfile:)
    static func desiredTimestampsMode(forProfile profile: [AnyHashable: Any]?) -> iTermTimestampsMode {
        let dict = profile ?? [:]
        guard iTermProfilePreferences.bool(forKey: KEY_TIMESTAMPS_VISIBLE, inProfile: dict) else {
            return .off
        }
        let raw = iTermProfilePreferences.unsignedInteger(forKey: KEY_TIMESTAMPS_STYLE, inProfile: dict)
        return iTermTimestampsMode(rawValue: raw) ?? .off
    }

    static func rightExtraWidth(timestampsMode: iTermTimestampsMode, panelReservation: CGFloat) -> CGFloat {
        (timestampsMode == .adjacent ? 100.0 : 0.0) + panelReservation
    }

    @objc(desiredRightExtraForProfile:session:)
    static func desiredRightExtra(forProfile profile: [AnyHashable: Any]?, session: PTYSession?) -> CGFloat {
        let mode = desiredTimestampsMode(forProfile: profile)
        let panelReservation = iTermRightGutterPanelRegistry.sharedInstance().totalWidth(
            forProfile: profile ?? [:],
            session: session
        )
        return rightExtraWidth(timestampsMode: mode, panelReservation: panelReservation)
    }

    struct ScrollbarLayoutDecision: Equatable {
        let changed: Bool
        let shouldUpdateMetal: Bool
        let nextActualRightExtra: CGFloat
        let nextActualPanelReservation: CGFloat
    }

    static func scrollbarLayoutDecision(
        currentHasVerticalScroller: Bool,
        desiredVisible: Bool,
        currentScrollerStyle: NSScroller.Style,
        desiredStyle: NSScroller.Style,
        currentRightExtra: CGFloat,
        desiredRightExtra: CGFloat,
        currentPanelReservation: CGFloat,
        desiredPanelReservation: CGFloat
    ) -> ScrollbarLayoutDecision {
        var changed = (currentHasVerticalScroller != desiredVisible) || (currentScrollerStyle != desiredStyle)
        var shouldUpdateMetal = false
        if currentRightExtra != desiredRightExtra || currentPanelReservation != desiredPanelReservation {
            // Panel reservation can change without total rightExtra changing; keep them in lockstep.
            shouldUpdateMetal = true
            changed = true
        }
        return ScrollbarLayoutDecision(
            changed: changed,
            shouldUpdateMetal: shouldUpdateMetal,
            nextActualRightExtra: desiredRightExtra,
            nextActualPanelReservation: desiredPanelReservation
        )
    }

    @objc(idealScrollViewSizeWithGridSize:charWidth:lineHeight:hasScrollbar:scrollerStyle:rightExtra:)
    static func idealScrollViewSize(
        gridSize: VT100GridSize,
        charWidth: CGFloat,
        lineHeight: CGFloat,
        hasScrollbar: Bool,
        scrollerStyle: NSScroller.Style,
        rightExtra: CGFloat
    ) -> NSSize {
        let innerSize = NSSize(
            width: ceil(CGFloat(gridSize.width) * charWidth) + CGFloat(iTermPreferences.sideMargins() * 2),
            height: CGFloat(gridSize.height) * lineHeight + CGFloat(iTermPreferences.topBottomMargins() * 2)
        )
        return PTYScrollView.frameSize(
            forContentSize: innerSize,
            horizontalScrollerClass: nil,
            verticalScrollerClass: hasScrollbar ? PTYScroller.self : nil,
            borderType: .noBorder,
            controlSize: .regular,
            scrollerStyle: scrollerStyle,
            rightExtra: rightExtra
        )
    }

    @objc(setScrollBarVisible:style:)
    func setScrollBarVisible(_ visible: Bool, style: NSScroller.Style) -> Bool {
        guard let session,
              let view = session.view else {
            return false
        }
        let scrollview = view.scrollview
        let decision = Self.scrollbarLayoutDecision(
            currentHasVerticalScroller: scrollview.hasVerticalScroller,
            desiredVisible: visible,
            currentScrollerStyle: scrollview.scrollerStyle,
            desiredStyle: style,
            currentRightExtra: view.actualRightExtra,
            desiredRightExtra: session.desiredRightExtra(),
            currentPanelReservation: view.actualPanelReservation,
            desiredPanelReservation: session.desiredPanelReservation()
        )
        scrollview.hasVerticalScroller = visible
        scrollview.scrollerStyle = style
        session.textview?.updateScrollerForBackgroundColor()
        if decision.shouldUpdateMetal {
            view.actualRightExtra = decision.nextActualRightExtra
            view.actualPanelReservation = decision.nextActualPanelReservation
            session.updateMetalDriver()
        }
        if decision.changed {
            view.updateLayout()
        }
        return decision.changed
    }

    // MARK: - Wave 18: Session Sizing & Scale Sync

    static func shouldRefreshSearchAfterResize(inLiveResize: Bool) -> Bool {
        return !inLiveResize
    }

    @objc func updateSizeAfterAttach() {
        guard let session else {
            return
        }
        session.shell.winSizeController.set(
            size: session.screen.size,
            viewSize: session.screen.viewSize,
            scaleFactor: session.swiftState.viewBridgeCoordinator.backingScaleFactor()
        )
        if jiggleUponAttach {
            session.shell.winSizeController.forceJiggle()
        }
    }

    @objc(didChangeScreen:)
    func didChangeScreen(_ scaleFactor: CGFloat) {
        guard let session else {
            return
        }
        session.shell.winSizeController.set(
            size: session.screen.currentGrid().size,
            viewSize: session.screen.viewSize,
            scaleFactor: scaleFactor
        )
    }

    @objc(applySize:)
    func applySize(_ rawSize: VT100GridSize) {
        guard let session else {
            return
        }
        if rawSize.width <= 0 || rawSize.height <= 0 {
            RLog("Nonpositive grid size \(VT100GridSizeDescription(rawSize))")
        }
        let size = Self.clampedGridSize(rawSize)
        savedGridSize = size
        session.recordLastResizeTimestamp(Date.timeIntervalSinceReferenceDate)
        DLog("Set session \(session) to \(VT100GridSizeDescription(size))")
        if let textview = session.textview {
            DLog("Before, range of visible lines is \(VT100GridRangeDescription(textview.rangeOfVisibleLines))")
        }

        let screen = session.screen
        session.screenEnsureDefaultMode()
        screen.performBlock(joinedThreads: { _, mutableState, screenDelegate in
            if let screenDelegate {
                mutableState.setSize(size, delegate: screenDelegate)
            }
        })
        // Sync so that we'll have an updated model as we go forward so that, for example, tail find
        // will be sane.
        session.sync()
        if session.delegate == nil || session.delegate?.sessionShouldSendWindowSizeIOCTL(session) == true {
            session.shell.winSizeController.set(
                size: size,
                viewSize: screen.viewSize,
                scaleFactor: session.swiftState.viewBridgeCoordinator.backingScaleFactor()
            )
        }
        session.textview?.clearHighlights(false)
        session.textview?.updatePortholeFrames()
        session.delegate?.realParentWindow()?.invalidateRestorableState()
        DispatchQueue.main.async { [weak session] in
            session?.startTailFindIfVisible()
        }
        session.updateMetalDriver()
        session.genericScope.setValuesFrom([
            iTermVariableKeySessionColumns: NSNumber(value: screen.width()),
            iTermVariableKeySessionRows: NSNumber(value: screen.height())
        ])

        // For non-live resizes (zoom, programmatic, etc.), refresh search immediately.
        // For live resizes, windowDidEndLiveResize: will handle it.
        if Self.shouldRefreshSearchAfterResize(inLiveResize: session.textview?.window?.inLiveResize ?? false) {
            session.swiftState.findCoordinator.refreshSearchAfterResize()
        }
    }

    // MARK: - Wave 21: Parent Scope Binding

    @objc(applyParentScope:)
    func applyParentScope(_ parentScope: iTermVariableScope?) {
        guard let session else {
            return
        }
        let scope = session.genericScope
        it_assert(parentScope !== scope)
        _ = scope.setValue(nil, forVariableNamed: iTermVariableKeySessionParent)
        scope.removeFrame(withName: iTermVariableKeySessionParent)
        guard let parentScope else {
            return
        }
        var variables: iTermVariables?
        for tuple in parentScope.frames {
            if tuple.firstObject != nil {
                continue
            }
            if let rootVars = tuple.secondObject {
                variables = rootVars
                scope.add(rootVars, toScopeNamed: iTermVariableKeySessionParent)
                break
            }
        }
        for tuple in parentScope.frames {
            guard let name = tuple.firstObject as String? else {
                continue
            }
            variables?.setValue(tuple.secondObject, forVariableNamed: name)
        }
    }
}

extension PTYSession {
    @objc func updateSizeAfterAttach() {
        swiftState.geometryAndBindingsCoordinator.updateSizeAfterAttach()
    }

    @objc(didChangeScreen:)
    func didChangeScreen(_ scaleFactor: CGFloat) {
        swiftState.geometryAndBindingsCoordinator.didChangeScreen(scaleFactor)
    }

    @objc(setSize:)
    func setSize(_ size: VT100GridSize) {
        swiftState.geometryAndBindingsCoordinator.applySize(size)
    }

    @objc func profileForSplit() -> [AnyHashable: Any]? {
        swiftState.geometryAndBindingsCoordinator.profileForSplit(sshCommandLine: conductor?.sshIdentity.commandLine)
    }

    @objc(setParentScope:)
    func setParentScope(_ parentScope: iTermVariableScope?) {
        swiftState.geometryAndBindingsCoordinator.applyParentScope(parentScope)
    }

    @discardableResult
    @objc(setScrollBarVisible:style:)
    func setScrollBarVisible(_ visible: Bool, style: NSScroller.Style) -> Bool {
        swiftState.geometryAndBindingsCoordinator.setScrollBarVisible(visible, style: style)
    }

    @objc func removeBindings() {
        swiftState.geometryAndBindingsCoordinator.removeBindings()
    }

    @objc(makeBindings:)
    func makeBindings(_ bindings: [String: String]) {
        swiftState.geometryAndBindingsCoordinator.makeBindings(bindings)
    }

    // MARK: - Wave 29 Swift Implementations

    @objc(moveToolbarTo:)
    func moveToolbar(to destination: PTYSession) {
        if let destView = destination.view {
            view?.moveToolbar(to: destView)
        }
    }

    @objc func coprocessChanged() {
        textview?.requestDelegateRedraw()
    }

    @objc func showOrphanAnnouncement() {
        jiggle()
        swiftState.geometryAndBindingsCoordinator.jiggleUponAttach = true
        naggingController.didRestoreOrphan()
    }

    @objc(overUnder:inVerticalDimension:)
    func overUnder(_ proposedSize: Int32, inVerticalDimension vertically: Bool) -> Int32 {
        PTYSessionGeometryAndBindingsCoordinator.overUnder(
            proposedSize: proposedSize,
            vertically: vertically,
            showTitle: view?.showTitle() ?? false,
            titleHeight: SessionView.titleHeight(),
            showBottomStatusBar: view?.showBottomStatusBar() ?? false,
            statusBarHeight: iTermGetStatusBarHeight(),
            topBottomMargins: iTermPreferences.topBottomMargins(),
            sideMargins: iTermPreferences.sideMargins(),
            lineHeight: textview?.lineHeight ?? 0,
            charWidth: textview?.charWidth ?? 0
        )
    }

    @objc(didMoveSession)
    func didMove() {
        setTermIDIfPossible()
    }

    @objc(didInitializeSessionWithName:)
    func didInitializeSession(withName name: String) {
        genericScope.setValue(name, forVariableNamed: iTermVariableKeySessionAutoNameFormat)
    }

    @objc func softTerminate() {
        live = nil
        terminate()
    }

    @objc func disinter() {
        textview?.dataSource = screen
        textview?.delegate = self
    }

    @objc(broadcastDomainsDidChange:)
    func broadcastDomainsDidChange(_ notification: Notification) {
        let isSource = delegate?.realParentWindow()?.sessionIsBroadcastSource(self) ?? false
        genericScope.setValue(NSNumber(value: isSource), forVariableNamed: iTermVariableKeyIsBroadcastSource)
    }

    @objc func lockScroll() {
        let scroller = view?.scrollview.verticalScroller as? PTYScroller
        scroller?.userScroll = true
    }

    @objc(idealScrollViewSizeWithStyle:)
    func idealScrollViewSize(with style: NSScroller.Style) -> NSSize {
        let hasScrollbar = delegate?.realParentWindow()?.scrollbarShouldBeVisible() ?? false
        return PTYSessionGeometryAndBindingsCoordinator.idealScrollViewSize(
            gridSize: VT100GridSizeMake(screen.width(), screen.height()),
            charWidth: textview?.charWidth ?? 0,
            lineHeight: textview?.lineHeight ?? 0,
            hasScrollbar: hasScrollbar,
            scrollerStyle: style,
            rightExtra: desiredRightExtra()
        )
    }

    @objc(desiredTimestampsModeForProfile:)
    static func desiredTimestampsMode(forProfile profile: [AnyHashable: Any]) -> iTermTimestampsMode {
        PTYSessionGeometryAndBindingsCoordinator.desiredTimestampsMode(forProfile: profile)
    }

    @objc func desiredTimestampMode() -> iTermTimestampsMode {
        PTYSession.desiredTimestampsMode(forProfile: profile ?? [:])
    }

    @objc(desiredRightExtraForProfile:session:)
    static func desiredRightExtra(forProfile profile: [AnyHashable: Any], session: PTYSession?) -> CGFloat {
        PTYSessionGeometryAndBindingsCoordinator.desiredRightExtra(forProfile: profile, session: session)
    }

    @objc(desiredPanelReservationForProfile:session:)
    static func desiredPanelReservation(forProfile profile: [AnyHashable: Any], session: PTYSession?) -> CGFloat {
        iTermRightGutterPanelRegistry.sharedInstance().totalWidth(forProfile: profile, session: session)
    }

    @objc func desiredPanelReservation() -> CGFloat {
        PTYSession.desiredPanelReservation(forProfile: profile ?? [:], session: self)
    }

    @objc func jiggle() {
        DLog("\(Thread.callStackSymbols)")
        shell.winSizeController?.jiggle()
    }

    @objc(setNeedsJiggle:)
    func setNeedsJiggle(_ needsJiggle: Bool) {
        DLog("setNeedsJiggle:\(needsJiggle)")
        swiftState.geometryAndBindingsCoordinator.setNeedsJiggle(
            needsJiggle,
            initializationFinished: isInitializationFinished
        )
    }

    @objc func jiggleIfNeeded() {
        DLog("jiggleIfNeeded")
        swiftState.geometryAndBindingsCoordinator.jiggleIfNeeded()
    }

    @objc func revealAsPeerWithoutActivatingWindow() {
        activatePeerForSilentReveal()
    }

    @objc func reveal() {
        revealTerminalWindowAndPane {
            orderWindowForSessionReveal()
        }
    }

    @objc func makeActive() {
        delegate?.sessionActivate(self)
    }

    @objc(hideSession)
    func hide() {
        bury()
    }

    @objc func notifyActive() {
        DLog("notifyActive for \(self)")
        delegate?.setActiveSession(self)
        view?.needsDisplay = true
        view?.findDriver?.owningViewDidBecomeFirstResponder()
        if haveAutoComposer() {
            makeComposerFirstResponderIfAllowed()
        }
    }

    @discardableResult
    @objc func updateTTYSize() -> Bool {
        DLog("\(self)\n\(Thread.callStackSymbols)")
        return shell.winSizeController?.set(
            size: screen.size,
            viewSize: screen.viewSize,
            scaleFactor: backingScaleFactor
        ) ?? false
    }

    @objc func invalidateStatusBar() {
        view?.invalidateStatusBar()
        delegate?.sessionDidInvalidateStatusBar(self)
    }

    @objc func abortFileDownload() {
        screen.performBlock(joinedThreads: { terminal, mutableState, _ in
            terminal?.stopReceivingFile()
            mutableState.inlineImageHelper = nil
        })
        screenFileReceiptEndedUnexpectedly()
    }
}

extension PTYSessionGeometryAndBindingsCoordinator {
    @objc(launchProfileInCurrentTerminal:withURL:)
    static func launchProfileInCurrentTerminal(_ profile: [AnyHashable: Any], withURL url: String?) {
        let term = iTermController.sharedInstance()?.currentTerminal
        iTermSessionLauncher.launchBookmark(
            profile,
            in: term,
            style: .tab,
            withURL: url,
            hotkeyWindowType: .none,
            makeKey: false,
            canActivate: false,
            respectTabbingMode: false,
            index: nil,
            command: nil,
            makeSession: nil,
            didMakeSession: nil,
            completion: nil
        )
    }

    @objc(shouldActivateAppForSessionRevealWithIsHotKeyWindow:hotkeyWindowType:)
    static func shouldActivateAppForSessionReveal(
        isHotKeyWindow: Bool,
        hotkeyWindowType: iTermHotkeyWindowType
    ) -> Bool {
        isHotKeyWindow ? (hotkeyWindowType != .floatingPanel) : true
    }

    @MainActor
    @objc(textViewSplitVertically:withProfileGuid:)
    func textViewSplitVertically(_ vertically: Bool, withProfileGuid guid: String?) {
        guard let session else { return }
        let profile: [AnyHashable: Any]?
        if let guid {
            profile = ProfileModel.sharedInstance()?.bookmark(withGuid: guid)
        } else {
            profile = profileForSplit(sshCommandLine: session.conductor?.sshIdentity.commandLine)
        }
        session.delegate?.realParentWindow()?.asyncSplitVertically(
            vertically,
            before: false,
            profile: profile,
            targetSession: session,
            completion: nil,
            ready: nil
        )
    }
}

// MARK: - Wave 37 PTYSession Geometry & Bindings Extensions

extension PTYSession {
    @objc(setSplitSelectionMode:move:)
    func setSplitSelectionMode(_ mode: SplitSelectionMode, move: Bool) {
        view?.setSplitSelectionMode(mode, move: move, session: self)
    }

    @objc(reallySetCellSize:)
    func reallySetCellSize(_ proposedSize: VT100GridSize) {
        applyTerminal(rows: proposedSize.width, columns: proposedSize.height)
    }

    @objc(performKeyBindingAction:event:)
    func perform(_ action: iTermKeyBindingAction, event: NSEvent?) {
        PTYSessionKeyBindings.dispatch(action, focused: self, event: event)
    }

    @objc(toggleSettingWithKey:isProfile:)
    func toggleSetting(_ key: String?, isProfile: Bool) {
        if isProfile {
            let panel = PreferencePanel.sessionsInstance()
            panel.bindSession(self, selectGeneralTab: false, showWindow: false)
            panel.toggleProfileSetting(key)
        } else {
            PreferencePanel.sharedInstance().toggleSetting(key)
        }
    }

    @objc(reportFunctionCallError:forInvocation:origin:window:)
    class func reportFunctionCallError(_ error: Error, forInvocation invocation: String, origin: String, window: NSWindow?) {
        iTermScriptFunctionCall.reportError(error, forInvocation: invocation, origin: origin, window: window)
    }

    @objc(safeFrameForWrapperViewFrame:)
    func safeFrameForWrapperViewFrame(_ proposed: NSRect) -> NSRect {
        swiftState.viewBridgeCoordinator.safeFrameForWrapperViewFrame(proposed)
    }

    // Wave 37 Batch 3 computed readonly properties
    @objc var savedGridSize: VT100GridSize {
        swiftState.geometryAndBindingsCoordinator.savedGridSize
    }

    @objc var rows: Int32 {
        screen.height()
    }

    @objc var columns: Int32 {
        screen.width()
    }

    @objc var mainResponder: NSView? {
        swiftState.viewBridgeCoordinator.mainResponder()
    }

    @objc var hasSelection: Bool {
        textview?.selection?.hasSelection ?? false
    }

    @objc var backingScaleFactor: CGFloat {
        swiftState.viewBridgeCoordinator.backingScaleFactor()
    }

    @objc var externalSearchResultsController: ExternalSearchResultsController? {
        textview
    }

    @objc var quickLookController: QuickLookController? {
        textview?.quickLookController
    }
}
