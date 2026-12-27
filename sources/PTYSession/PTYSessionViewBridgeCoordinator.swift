//
//  PTYSessionViewBridgeCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 5) to isolate view geometry/layout
//  policies, hotkey navigation, PUA font fallback, legacy drawing, and
//  split-pane width locking.
//

import Cocoa

enum PTYSessionViewLayoutPolicy {
    static func safeWrapperFrame(proposed: NSRect, minimumHeight: CGFloat) -> NSRect {
        if proposed.height >= minimumHeight {
            return proposed
        }
        var frame = proposed
        frame.size.height = minimumHeight
        return frame
    }

    static func clampedTmuxScrollViewSize(proposed: NSSize,
                                          ideal: NSSize,
                                          charWidth: CGFloat,
                                          lineHeight: CGFloat) -> NSSize {
        let maxWidth = ideal.width + charWidth - 1
        let maxHeight = ideal.height + lineHeight - 1
        return NSSize(width: min(proposed.width, maxWidth),
                      height: min(proposed.height, maxHeight))
    }

    static func useSeparateStatusBarsPerPane(preferenceEnabled: Bool, isTmuxClient: Bool) -> Bool {
        return preferenceEnabled && !isTmuxClient
    }

    static func splitPaneWidthLockAllowed(tmuxMode: PTYSessionTmuxMode,
                                          sessionCount: Int,
                                          hasVerticalSplitAncestor: Bool) -> Bool {
        if tmuxMode == TMUX_CLIENT || sessionCount <= 1 {
            return false
        }
        return hasVerticalSplitAncestor
    }

    static func selectionScrollAllowed(disabledInAltScreen: Bool,
                                       isAltScreen: Bool,
                                       isScrolledToBottom: Bool) -> Bool {
        if !disabledInAltScreen {
            return true
        }
        return !(isAltScreen && isScrolledToBottom)
    }

    static func initialGridSize(contentSize: NSSize,
                                sideMargins: CGFloat,
                                topBottomMargins: CGFloat,
                                charWidth: CGFloat,
                                lineHeight: CGFloat) -> VT100GridSize {
        let width = Int32((contentSize.width - sideMargins * 2) / charWidth)
        let height = Int32((contentSize.height - topBottomMargins * 2) / lineHeight)
        return VT100GridSizeMake(width, height)
    }

    static func legacyViewFrame(bottomMarginHeight: CGFloat,
                                textViewWidth: CGFloat,
                                lineHeight: CGFloat,
                                screenHeight: Int32) -> NSRect {
        return NSRect(x: 0,
                      y: bottomMarginHeight,
                      width: textViewWidth,
                      height: lineHeight * CGFloat(screenHeight))
    }

    static func shouldUpdateSubviewsFramesAutomatically(isTmuxClient: Bool,
                                                        splitsBeingDragged: Bool) -> Bool {
        return isTmuxClient ? !splitsBeingDragged : true
    }

    static func normalizedFlippedRelativeFrame(viewRect: NSRect,
                                               containerBounds: NSRect) -> CGRect {
        let flippedY = containerBounds.size.height - viewRect.origin.y - viewRect.size.height
        return CGRect(x: viewRect.origin.x / containerBounds.size.width,
                      y: flippedY / containerBounds.size.height,
                      width: viewRect.size.width / containerBounds.size.width,
                      height: viewRect.size.height / containerBounds.size.height)
    }

    static func resizedWrapperFrameIfNeeded(currentTextViewFrame: NSRect,
                                            desiredHeight: CGFloat,
                                            topBottomMargins: CGFloat,
                                            minimumWrapperHeight: CGFloat) -> NSRect? {
        guard abs(desiredHeight - currentTextViewFrame.height) >= 0.5 else {
            return nil
        }
        var frame = currentTextViewFrame
        frame.size.height = desiredHeight + topBottomMargins
        return safeWrapperFrame(proposed: frame, minimumHeight: minimumWrapperHeight)
    }

    static func tmuxPauseMenuTitle(isTmuxClient: Bool,
                                   pauseModeEnabled: Bool,
                                   isTmuxPaused: Bool) -> String? {
        guard isTmuxClient && pauseModeEnabled else {
            return nil
        }
        return isTmuxPaused ? "Unpause tmux Pane" : "Pause tmux Pane"
    }

    static func shouldScrollToNewTopLine(userScroll: Bool, newTop: Int32) -> Bool {
        return userScroll && newTop >= 0
    }
}

@objc final class PTYSessionViewBridgeCoordinator: NSObject, iTermLegacyViewDelegate {
    private weak var session: PTYSession?

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - iTermLegacyViewDelegate

    @objc(legacyView:drawRect:)
    func legacyView(_ legacyView: iTermLegacyView, draw dirtyRect: NSRect) {
        session?.textview?.draw(dirtyRect, in: legacyView)
    }

    // MARK: - PSMPUAFontProvider

    @objc(fontForPUACodePoint:)
    func font(forPUACodePoint codePoint: UTF32Char) -> NSFont? {
        return session?.textview?.fontTable.font(forPUACodePoint: codePoint)
    }

    // MARK: - iTermHotkeyNavigableSession

    @objc(sessionHotkeyDidNavigateToSession:)
    func sessionHotkeyDidNavigate(to shortcut: iTermShortcut?) {
        session?.reveal()
    }

    @objc func sessionHotkeyIsAlreadyFirstResponder() -> Bool {
        guard let textview = session?.textview,
              let window = textview.window else {
            return false
        }
        return NSApp.isActive &&
            NSApp.keyWindow === window &&
            window.firstResponder === textview
    }

    @objc func sessionHotkeyIsAlreadyActiveInNonkeyWindow() -> Bool {
        guard let session else { return false }
        if NSApp.isActive, let window = session.textview?.window, NSApp.keyWindow === window {
            return false
        }
        return session.delegate?.sessionIsActive(inSelectedTab: session) ?? false
    }

    // MARK: - SessionView & PTYTextView Geometry / Appearance

    @objc(sessionViewScrollViewWillResize:)
    func sessionViewScrollViewWillResize(_ proposedSize: NSSize) -> NSSize {
        guard let session,
              let view = session.view,
              let textview = session.textview else {
            return proposedSize
        }
        let splitsBeingDragged = session.delegate?.sessionBelongsToTmuxTabWhoseSplitsAreBeingDragged() ?? false
        guard session.isTmuxClient && !splitsBeingDragged else {
            return proposedSize
        }
        let idealSize = session.idealScrollViewSize(with: view.scrollview.scrollerStyle)
        return PTYSessionViewLayoutPolicy.clampedTmuxScrollViewSize(
            proposed: proposedSize,
            ideal: idealSize,
            charWidth: textview.charWidth,
            lineHeight: textview.lineHeight
        )
    }

    @objc func backingScaleFactor() -> CGFloat {
        guard let session else { return 1 }
        return session.delegate?.realParentWindow()?.window?.backingScaleFactor
            ?? session.view?.window?.backingScaleFactor
            ?? 0
    }

    @objc(safeFrameForWrapperViewFrame:)
    func safeFrameForWrapperViewFrame(_ proposed: NSRect) -> NSRect {
        guard let view = session?.view else {
            return proposed
        }
        return PTYSessionViewLayoutPolicy.safeWrapperFrame(
            proposed: proposed,
            minimumHeight: view.scrollview.contentSize.height
        )
    }

    @objc func sessionViewUseSeparateStatusBarsPerPane() -> Bool {
        guard let session else { return false }
        return PTYSessionViewLayoutPolicy.useSeparateStatusBarsPerPane(
            preferenceEnabled: iTermPreferences.bool(forKey: kPreferenceKeySeparateStatusBarsPerPane),
            isTmuxClient: session.isTmuxClient
        )
    }

    @objc func sessionViewDidChangeEffectiveAppearance() {
        guard let session else { return }
        session.sync()
        guard let profile = session.profile else { return }
        if iTermProfilePreferences.bool(forKey: KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE, inProfile: profile) {
            session.loadColors(fromProfile: profile)
        }
    }

    @objc func sessionViewStatusBarAdvancedConfigurationDictionary() -> [AnyHashable: Any] {
        guard let profile = session?.profile else { return [:] }
        let layout = iTermProfilePreferences.object(forKey: KEY_STATUS_BAR_LAYOUT, inProfile: profile) as? [AnyHashable: Any]
        return (layout?[iTermStatusBarLayoutKeyAdvancedConfiguration] as? [AnyHashable: Any]) ?? [:]
    }

    @objc func textViewPointsOnBottomToSuppressDrawing() -> CGFloat {
        guard let composer = session?.composerManager,
              composer.dropDownComposerViewIsVisible,
              composer.isAutoComposer,
              !composer.temporarilyHidden else {
            return 0
        }
        return composer.dropDownFrame.maxY
    }

    @objc func textViewLinesToSuppressDrawing() -> VT100GridRange {
        guard let session,
              let view = session.view,
              let textview = session.textview,
              session.composerManager.dropDownComposerViewIsVisible,
              session.composerManager.isAutoComposer,
              !session.composerManager.temporarilyHidden else {
            return VT100GridRangeMake(0, 0)
        }
        let rect = session.composerManager.dropDownFrame
        let textViewRect = textview.convert(rect, from: view)
        let topLeft = textview.coord(for: textViewRect.origin, allowRightMarginOverflow: false)
        let bottomRight = textview.coord(
            for: NSPoint(x: textViewRect.maxX - 1, y: textViewRect.maxY - 1),
            allowRightMarginOverflow: false
        )
        return VT100GridRangeMake(topLeft.y, bottomRight.y - topLeft.y + 1)
    }

    @objc func textViewCursorFrameInScreenCoords() -> NSRect {
        guard let session,
              let textview = session.textview else {
            return .zero
        }
        let cx = session.screen.cursorX() - 1
        let cy = session.screen.cursorY()
        let charWidth = textview.charWidth
        let lineHeight = textview.lineHeight
        let point = NSPoint(
            x: CGFloat(iTermPreferences.sideMargins()) + CGFloat(cx) * charWidth,
            y: CGFloat(session.screen.numberOfLines() - session.screen.height() + cy) * lineHeight
        )
        let windowPoint = textview.convert(point, to: nil)
        let origin = textview.window?.convertPoint(toScreen: windowPoint) ?? windowPoint
        return NSRect(x: origin.x, y: origin.y, width: charWidth, height: lineHeight)
    }

    @objc func textViewSelectionScrollAllowed() -> Bool {
        guard let session,
              let textview = session.textview,
              let profile = session.profile else {
            return true
        }
        let disabledInAltScreen = iTermProfilePreferences.bool(
            forKey: KEY_DRAG_TO_SCROLL_IN_ALTERNATE_SCREEN_MODE_DISABLED,
            inProfile: profile
        )
        return PTYSessionViewLayoutPolicy.selectionScrollAllowed(
            disabledInAltScreen: disabledInAltScreen,
            isAltScreen: session.screen.terminalSoftAlternateScreenMode(),
            isScrolledToBottom: textview.scrolledToBottom
        )
    }

    @objc(textViewSplitPaneWidthIsLocked:)
    func textViewSplitPaneWidthIsLocked(_ allowedPtr: UnsafeMutablePointer<ObjCBool>) -> Bool {
        guard let session, let view = session.view else {
            allowedPtr.pointee = false
            return false
        }
        let sessionCount = session.delegate?.sessions().count ?? 0
        var hasVerticalSplit = false
        if session.tmuxMode != TMUX_CLIENT && sessionCount > 1 {
            var splitView = PTYSplitView.cast(from: view.superview)
            while let current = splitView, !current.isVertical {
                splitView = PTYSplitView.cast(from: current.superview)
            }
            hasVerticalSplit = splitView?.isVertical ?? false
        }
        let allowed = PTYSessionViewLayoutPolicy.splitPaneWidthLockAllowed(
            tmuxMode: session.tmuxMode,
            sessionCount: sessionCount,
            hasVerticalSplitAncestor: hasVerticalSplit
        )
        allowedPtr.pointee = ObjCBool(allowed)
        return view.preferredWidth != nil
    }

    @objc func textViewToggleLockSplitPaneWidth() {
        guard let view = session?.view else { return }
        if view.preferredWidth != nil {
            view.preferredWidth = nil
        } else {
            view.preferredWidth = NSNumber(value: Double(view.frame.size.width))
        }
    }

    // MARK: - Wave 25 View Bridge Methods

    @objc func sessionViewFrameForLegacyView() -> NSRect {
        guard let session, let textview = session.textview else {
            return .zero
        }
        return PTYSessionViewLayoutPolicy.legacyViewFrame(
            bottomMarginHeight: textview.excess(),
            textViewWidth: textview.bounds.width,
            lineHeight: textview.lineHeight,
            screenHeight: session.screen.height()
        )
    }

    @objc func sessionViewShouldUpdateSubviewsFramesAutomatically() -> Bool {
        guard let session else { return true }
        session.composerManager.layout()
        return PTYSessionViewLayoutPolicy.shouldUpdateSubviewsFramesAutomatically(
            isTmuxClient: session.isTmuxClient,
            splitsBeingDragged: session.delegate?.sessionBelongsToTmuxTabWhoseSplitsAreBeingDragged() ?? false
        )
    }

    @objc func sessionViewDidChangeWindow() {
        guard let session else { return }
        session.invalidateBlend()
        session.updateMetalDriver()
        if !session.shell.ttySizeInitialized {
            if session.updateTTYSize() {
                session.shell.ttySizeInitialized = true
            }
        }
        if session.inScreenshotMode && session.view?.window == nil {
            iTermScreenshotPanel.closePanel(forSession: session)
        }
        session.swiftState.metalCoordinator.sessionViewDidChangeWindowAfterMetalDriverUpdate()
    }

    @objc func textViewRelativeFrame() -> CGRect {
        if iTermPreferences.perPaneBackgroundImage() {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        guard let session,
              let container = session.view?.window?.contentView,
              let metalView = session.view?.metalView,
              let metalSuperview = metalView.superview else {
            return .zero
        }
        let viewRect = metalSuperview.convert(metalView.frame, to: container)
        return PTYSessionViewLayoutPolicy.normalizedFlippedRelativeFrame(
            viewRect: viewRect,
            containerBounds: container.bounds
        )
    }

    @objc func textViewContainerRect() -> CGRect {
        guard let session, let view = session.view else {
            return .zero
        }
        if iTermPreferences.perPaneBackgroundImage() {
            return view.frame
        }
        guard let container = session.delegate?.sessionContainerView(session) else {
            return .zero
        }
        return view.insetRect(
            container.bounds,
            flipped: true,
            includeBottomStatusBar: !iTermPreferences.bool(forKey: kPreferenceKeySeparateStatusBarsPerPane)
        )
    }

    @objc func textViewExtraMargins() -> NSEdgeInsets {
        guard let view = session?.view else {
            return NSEdgeInsetsZero
        }
        var margins = view.extraMargins
        margins.bottom = view.scrollview.frame.origin.y
        return margins
    }

    @objc func textViewResizeFrameIfNeeded() -> Bool {
        guard let session, let textview = session.textview else {
            return false
        }
        let minimumHeight = session.view?.scrollview.contentSize.height ?? 0
        guard let newWrapperFrame = PTYSessionViewLayoutPolicy.resizedWrapperFrameIfNeeded(
            currentTextViewFrame: textview.frame,
            desiredHeight: textview.desiredHeight,
            topBottomMargins: CGFloat(iTermPreferences.topBottomMargins()),
            minimumWrapperHeight: minimumHeight
        ) else {
            return false
        }
        session.textViewWrapper?.frame = newWrapperFrame
        DLog("Post notification: row count changed (PTYSession)")
        NSAccessibility.post(element: textview, notification: .rowCountChanged)
        return true
    }

    @objc(textViewAddContextMenuItems:)
    func textViewAddContextMenuItems(_ menu: NSMenu) {
        guard let session,
              let title = PTYSessionViewLayoutPolicy.tmuxPauseMenuTitle(
                  isTmuxClient: session.isTmuxClient,
                  pauseModeEnabled: session.tmuxController?.gateway?.pauseModeEnabled ?? false,
                  isTmuxPaused: session.tmuxPaused
              ) else {
            return
        }
        menu.addItem(.separator())
        let item = menu.addItem(withTitle: title,
                                action: #selector(PTYSession.toggleTmuxPaused),
                                keyEquivalent: "")
        item.target = session
    }

    @objc(screenSizeDidChangeWithNewTopLineAt:)
    func screenSizeDidChange(withNewTopLineAt newTop: Int32) {
        guard let session, let textview = session.textview else {
            return
        }
        let userScroll = (session.view?.scrollview.verticalScroller as? PTYScroller)?.userScroll ?? false
        if PTYSessionViewLayoutPolicy.shouldScrollToNewTopLine(userScroll: userScroll, newTop: newTop) {
            let range = VT100GridRangeMake(newTop, textview.rangeOfVisibleLines.length)
            textview.scrollLineNumberRange(intoView: range)
        } else {
            textview.scrollEnd()
        }
        textview.updateNoteFrames()
        textview.updatePortholeFrames()
        session.genericScope.setValuesFrom([
            iTermVariableKeySessionColumns: NSNumber(value: session.screen.width()),
            iTermVariableKeySessionRows: NSNumber(value: session.screen.height())
        ])
        textview.setBadgeLabel(session.badgeLabel)
    }
}

extension PTYSession {
    @discardableResult
    @objc(setScreenSize:parent:)
    func setScreenSize(_ size: NSSize, parent: WindowControllerInterface?) -> Bool {
        modeHandler.mode = .default
        screen.delegate = self
        if iTermAdvancedSettingsModel.showLocationsInScrollbar() &&
            iTermAdvancedSettingsModel.showMarksInScrollbar() {
            screen.intervalTreeObserver = swiftState.displayCoordinator
        }

        if view == nil {
            let newView = SessionView(frame: NSRect(origin: .zero, size: size))
            view = newView
            attachMetalGlueDataSource(to: newView)
            swiftState.displayCoordinator.initializeMarksMinimap()
            newView.findDriverDelegate = self
        }

        let showScrollbar = parent?.scrollbarShouldBeVisible() ?? false
        view?.scrollview.hasVerticalRuler = showScrollbar

        let aSize = view?.scrollview.contentSize ?? .zero
        let wrapper = TextViewWrapper(frame: NSRect(origin: .zero, size: aSize))
        textViewWrapper = wrapper

        let vmargin = CGFloat(iTermPreferences.topBottomMargins())
        guard let tv = PTYTextView(frame: NSRect(x: 0, y: vmargin, width: aSize.width, height: aSize.height)) else {
            return false
        }
        textview = tv
        tv.colorMap = screen.colorMap
        tv.keyboardHandler.keyMapper = swiftState.inputModeCoordinator.keyMapper
        view?.setMainResponder(tv)
        view?.searchResultsMinimapViewDelegate = tv.findOnPageHelper
        attachMetalGlue(to: tv)
        tv.autoresizingMask = [.width, .height]
        if let profile {
            tv.setFontTable(
                FontTable.fontTable(forProfile: profile),
                horizontalSpacing: iTermProfilePreferences.double(forKey: KEY_HORIZONTAL_SPACING, inProfile: profile),
                verticalSpacing: iTermProfilePreferences.double(forKey: KEY_VERTICAL_SPACING, inProfile: profile)
            )
            transparency = (profile[KEY_TRANSPARENCY] as? NSNumber)?.floatValue ?? 0
            setTransparencyAffectsOnlyDefaultBackgroundColorFlag(
                (profile[KEY_TRANSPARENCY_AFFECTS_ONLY_DEFAULT_BACKGROUND_COLOR] as? NSNumber)?.boolValue ?? false
            )
        } else {
            transparency = 0
            setTransparencyAffectsOnlyDefaultBackgroundColorFlag(false)
        }

        wrapper.addSubview(tv)
        tv.frame = NSRect(x: 0, y: vmargin, width: aSize.width, height: aSize.height - vmargin)

        screen.performBlock(joinedThreads: { terminal, mutableState, _ in
            let unpauser = mutableState.pauseTokenExecution()
            DispatchQueue.main.async {
                DLog("unpause \(String(describing: terminal))")
                unpauser.unpause()
            }
            screen.terminalEnabled = true
            bindShellDelegateToTaskLifecycle()
            if let tty = shell.tty {
                genericScope.setValue(tty, forVariableNamed: iTermVariableKeySessionTTY)
            } else {
                genericScope.setValue(nil, forVariableNamed: iTermVariableKeySessionTTY)
            }
            genericScope.setValue(NSNumber(value: screen.terminalMouseMode.rawValue),
                                  forVariableNamed: iTermVariableKeySessionMouseReportingMode)

            let scrollerClass: AnyClass? = showScrollbar ? (view?.scrollview.verticalScroller.map { type(of: $0) }) : nil
            let contentSize = PTYScrollView.contentSize(
                forFrameSize: aSize,
                horizontalScrollerClass: nil,
                verticalScrollerClass: scrollerClass,
                borderType: view?.scrollview.borderType ?? .noBorder,
                controlSize: .regular,
                scrollerStyle: view?.scrollview.scrollerStyle ?? .overlay,
                rightExtra: desiredRightExtra()
            )
            let gridSize = PTYSessionViewLayoutPolicy.initialGridSize(
                contentSize: contentSize,
                sideMargins: CGFloat(iTermPreferences.sideMargins()),
                topBottomMargins: vmargin,
                charWidth: tv.charWidth,
                lineHeight: tv.lineHeight
            )
            screen.destructivelySetScreenWidth(gridSize.width,
                                               height: gridSize.height,
                                               mutableState: mutableState)
            genericScope.setValuesFrom([
                iTermVariableKeySessionColumns: NSNumber(value: gridSize.width),
                iTermVariableKeySessionRows: NSNumber(value: gridSize.height)
            ])
        })

        tv.dataSource = screen
        tv.delegate = self
        invalidateBlend()
        view?.scrollview.documentView = wrapper
        view?.scrollview.documentCursor = iTermMouseCursor(of: .iBeam)
        view?.scrollview.lineScroll = tv.lineHeight
        view?.scrollview.pageScroll = 2 * tv.lineHeight
        view?.scrollview.hasVerticalScroller = showScrollbar

        resetAntiIdleState()
        newOutput = false
        view?.updateScrollFrame()
        useTransparencyDidChange()
        updateMetalDriver()
        return true
    }

    @objc func setScrollViewDocumentView() {
        let shouldUpdateLayout = (view?.scrollview.documentView == nil && textViewWrapper != nil)
        view?.scrollview.documentView = textViewWrapper
        let contentSize = view?.scrollview.contentSize ?? .zero
        textViewWrapper?.frame = NSRect(origin: .zero, size: contentSize)
        textview?.refresh()
        if shouldUpdateLayout {
            DLog("Document view went from nil to \(String(describing: textViewWrapper)) so update layout")
            view?.updateLayout()
        }
    }
}

// MARK: - Wave 32 View Bridge Policies & Implementations

extension PTYSessionViewBridgeCoordinator {
    static func truncatedSelectionVariable(
        from maybeSelection: String?,
        maxBytes: Int
    ) -> (value: String, fullLength: Int) {
        let selection = maybeSelection ?? ""
        let fullLength = (selection as NSString).length
        let clampedMax = max(0, min(maxBytes, fullLength))
        let truncated = (selection as NSString).substring(to: clampedMax)
        return (value: truncated, fullLength: fullLength)
    }

    static func progressBarTransition(
        previous: VT100ScreenProgress,
        current: VT100ScreenProgress,
        hasTrigger: Bool
    ) -> (didChange: Bool, shouldFireTrigger: Bool, appeared: Bool) {
        guard previous != current else {
            return (didChange: false, shouldFireTrigger: false, appeared: false)
        }
        let wasVisible = VT100ScreenProgressIsVisible(previous)
        let isVisible = VT100ScreenProgressIsVisible(current)
        return (
            didChange: true,
            shouldFireTrigger: wasVisible != isVisible && hasTrigger,
            appeared: isVisible
        )
    }

    static func shouldAllowAutoComposer(
        preferenceEnabled: Bool,
        promptStateAllows: Bool
    ) -> Bool {
        preferenceEnabled && promptStateAllows
    }

    @objc(textViewSelectionDidChangeToTruncatedString:)
    func textViewSelectionDidChange(toTruncatedString maybeSelection: String?) {
        guard let session else { return }
        DLog("textViewSelectionDidChangeToTruncatedString: \(String(describing: maybeSelection))")
        let maxBytes = Int(iTermAdvancedSettingsModel.maximumBytesToProvideToPythonAPI())
        let result = Self.truncatedSelectionVariable(from: maybeSelection, maxBytes: maxBytes)
        session.genericScope.setValue(result.value, forVariableNamed: iTermVariableKeySessionSelection)
        session.genericScope.setValue(NSNumber(value: result.fullLength), forVariableNamed: iTermVariableKeySessionSelectionLength)
    }

    @objc func textViewDidRefresh() {
        guard let session,
              let textview = session.textview,
              textview.window?.firstResponder === textview else {
            return
        }
        let extractor = iTermTextExtractor(dataSource: session.screen)
        let coord = VT100GridCoordMake(
            session.screen.cursorX() - 1,
            session.screen.cursorY() + session.screen.numberOfScrollbackLines() - 1
        )
        let word = extractor.fastWord(at: coord)
        session.delegate?.realParentWindow()?.currentSessionWord(atCursorDidBecome: word)
    }

    @objc(textViewDidSelectRangeForFindOnPage:)
    func textViewDidSelectRangeForFindOnPage(_ range: VT100GridCoordRange) {
        guard let session, let state = session.currentCopyModeState() as? iTermCopyModeState else { return }
        state.coord = range.start
        state.start = range.end
        session.textview?.requestDelegateRedraw()
    }

    @objc func textViewOrComposerIsFirstResponder() -> Bool {
        guard let session, let textview = session.textview, let window = textview.window else {
            return false
        }
        return (window.firstResponder === textview || session.composerManagerDropDownIsFirstResponder) &&
            NSApp.isActive &&
            window.isKeyWindow
    }

    @objc(textViewCoordRangeForCommandAndOutputAtMark:)
    func textViewCoordRangeForCommandAndOutput(at mark: iTermMarkProtocol) -> VT100GridAbsCoordRange {
        guard let session else { return VT100GridAbsCoordRangeMake(-1, -1, -1, -1) }
        if let screenMark = mark as? VT100ScreenMarkReading {
            return session.screen.rangeOfCommandAndOutput(forMark: screenMark, includeSucessorDivider: true)
        }
        if let interval = mark.entry?.interval {
            return session.screen.absCoordRange(for: interval)
        }
        return VT100GridAbsCoordRangeMake(-1, -1, -1, -1)
    }

    @objc(textViewSaveArchive:)
    func textViewSaveArchive(_ location: iTermSavePanelItem) {
        guard let session,
              let term = session.delegate?.realParentWindow() as? PseudoTerminal else {
            return
        }
        session.saveArchive(toLocation: location, term: term)
    }

    @objc(sessionViewMouseEntered:)
    func sessionViewMouseEntered(_ event: NSEvent) {
        guard let session else { return }
        DLog("sessionViewMouseEntered")
        session.textview?.mouseEntered(with: event)
        session.textview?.requestDelegateRedraw()
        session.textview?.updateCursor(event)
    }

    @objc(sessionViewMouseExited:)
    func sessionViewMouseExited(_ event: NSEvent) {
        guard let session else { return }
        session.textview?.mouseExited(with: event)
        session.textview?.requestDelegateRedraw()
        session.textview?.updateCursor(event)
    }

    @objc func sessionViewScrollViewDidResize() {
        guard let session, let view = session.view else { return }
        DLog("sessionViewScrollViewDidResize to \(NSStringFromRect(view.scrollview.frame))")
        _ = session.updateTTYSize()
        if let wrapper = session.textViewWrapper {
            wrapper.frame = safeFrameForWrapperViewFrame(wrapper.frame)
        }
    }

    @objc(screenMiniaturizeWindow:)
    func screenMiniaturizeWindow(_ flag: Bool) {
        guard let session else { return }
        if flag {
            session.delegate?.parentWindow()?.windowPerformMiniaturize(nil)
        } else {
            session.delegate?.parentWindow()?.windowDeminiaturize(nil)
        }
    }

    @objc(screenRaise:)
    func screenRaise(_ flag: Bool) {
        guard let session else { return }
        if flag {
            session.delegate?.parentWindow()?.windowOrderFront(nil)
        } else {
            session.delegate?.parentWindow()?.windowOrderBack(nil)
        }
    }

    @objc(screenSetPreferredProxyIcon:)
    func screenSetPreferredProxyIcon(_ value: String?) {
        guard let session else { return }
        session.preferredProxyIcon = value.flatMap { URL(string: $0) }
        session.delegate?.sessionProxyIconDidChange(session)
    }

    @objc(screenDidClearFromAbsoluteLineToEnd:)
    func screenDidClearFromAbsoluteLineToEnd(_ absY: Int64) {
        guard let session else { return }
        let guid = session.screen.immutableState.mainThreadPoolGuid
        let converter: @convention(block) (IntervalTreeImmutableObject) -> VT100GridAbsCoordRange = { [weak session] obj in
            guard let session, let interval = obj.entry?.interval else {
                return VT100GridAbsCoordRangeMake(-1, -1, -1, -1)
            }
            let range = session.screen.coordRange(for: interval)
            return VT100GridAbsCoordRangeFromCoordRange(range, session.screen.totalScrollbackOverflow())
        }
        RCClearToEndNotification.post(guid: guid, absY: absY, intervalConverter: converter)
    }

    @objc func screenMouseModeDidChange() {
        guard let session else { return }
        session.textview?.updateCursor(nil)
        session.view?.updateTrackingAreas()
        session.genericScope.setValue(
            NSNumber(value: session.screen.terminalMouseMode.rawValue),
            forVariableNamed: iTermVariableKeySessionMouseReportingMode
        )
    }

    @objc func screenDidSynchronize() {
        guard let session, let view = session.view else { return }
        session.updateAutoComposerFrame()
        let transition = Self.progressBarTransition(
            previous: view.progress,
            current: session.screen.progress,
            hasTrigger: session.hasEventTriggerProgressBarChanged
        )
        if transition.didChange {
            view.progress = session.screen.progress
            session.delegate?.session(session, progressDidChange: session.screen.progress)
            if transition.shouldFireTrigger {
                session.fireProgressBarChangedTrigger(withAppeared: transition.appeared)
            }
        }
    }

    @objc(screenStartWrappedCommand:channel:)
    func screenStartWrappedCommand(_ command: String, channel uid: String) {
        guard let session else { return }
        DLog("command=\(command) uid=\(uid) tmux=\(session.isTmuxClient)")
        if session.isTmuxClient {
            return
        }
        session.startChannelClient(withCommand: command, uid: uid)
    }

    @objc(screenUpdateBlock:action:)
    func screenUpdateBlock(_ blockID: String, action: iTermUpdateBlockAction) {
        guard let session else { return }
        switch action {
        case .fold:
            session.textview?.foldBlock(blockID)
        case .unfold:
            session.textview?.unfoldBlock(blockID)
        @unknown default:
            break
        }
    }

    @objc func mainResponder() -> NSView? {
        guard let session else { return nil }
        if let promptOverlay = session.view?.codeReviewPromptOverlay,
           promptOverlay.window != nil,
           !promptOverlay.isHidden {
            return promptOverlay.promptResponder
        }
        if let diffOverlay = session.view?.diffWaitingPromptOverlay,
           diffOverlay.window != nil,
           !diffOverlay.isHidden {
            return diffOverlay.promptResponder
        }
        return session.textview
    }

    @objc func shouldShowAutoComposer() -> Bool {
        guard let session else { return false }
        let enabled = iTermPreferences.bool(forKey: kPreferenceAutoComposer)
        if !enabled {
            DLog("wantAutoComposer: Disabled by setting")
        }
        return Self.shouldAllowAutoComposer(
            preferenceEnabled: enabled,
            promptStateAllows: session.promptStateAllowsAutoComposerFlag
        )
    }
}
