//
//  PTYSessionDisplayCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 3) to isolate display cadence,
//  background drawing, interval-tree minimap/porthole tracking, tail find,
//  async filter queueing, and composer color updates.
//

import Cocoa

enum PTYSessionCadencePolicy {
    static func useAdaptiveFrameRate(useMetal: Bool,
                                     maximizeThroughput: Bool,
                                     softAlternateScreenMode: Bool,
                                     disableAdaptiveInInteractiveApps: Bool,
                                     defaultUseAdaptiveFrameRate: Bool) -> Bool {
        if useMetal {
            return maximizeThroughput && !softAlternateScreenMode
        }
        if disableAdaptiveInInteractiveApps && softAlternateScreenMode {
            return false
        }
        return defaultUseAdaptiveFrameRate
    }

    static func slowFrameRate(useMetal: Bool,
                              metalSlowFrameRate: Double,
                              legacySlowFrameRate: Double) -> Double {
        return useMetal ? metalSlowFrameRate : legacySlowFrameRate
    }

    static func metalMaxFrameRate(lowPowerMode: Bool, lowPowerModeFrameRate: Int) -> Int {
        return lowPowerMode ? lowPowerModeFrameRate : 0
    }
}

enum PTYSessionMarksMinimapPolicy {
    static func tracksObjectType(_ type: iTermIntervalTreeObjectType) -> Bool {
        switch type {
        case .successMark,
             .otherMark,
             .errorMark,
             .manualMark,
             .annotation,
             .unknown:
            return true
        case .porthole:
            return false
        @unknown default:
            return false
        }
    }

    static func shouldUpdateMarks(showLocationsInScrollbar: Bool,
                                  showMarksInScrollbar: Bool) -> Bool {
        return showLocationsInScrollbar && showMarksInScrollbar
    }
}

enum PTYSessionBackgroundImagePolicy {
    static func resolvedPath(_ rawPath: String?,
                             bundlePathLookup: (String) -> String?) -> String? {
        guard let rawPath, !rawPath.isEmpty else {
            return nil
        }
        let resolved: String?
        if (rawPath as NSString).isAbsolutePath {
            resolved = rawPath
        } else {
            resolved = bundlePathLookup(rawPath)
        }
        return resolved.map { ($0 as NSString).expandingTildeInPath }
    }

    static func effectiveBlend(hasEffectiveImage: Bool,
                               perPaneBackgroundImage: Bool,
                               hasSessionImage: Bool,
                               desiredBlend: CGFloat,
                               delegateBlend: CGFloat) -> CGFloat {
        guard hasEffectiveImage else {
            return 0
        }
        if perPaneBackgroundImage || hasSessionImage {
            return desiredBlend
        }
        return delegateBlend
    }

    static func minimalThemeAppearanceName(tabStyle: iTermPreferencesTabStyle,
                                           isBackgroundDark: Bool) -> NSAppearance.Name? {
        guard tabStyle == .TAB_STYLE_MINIMAL else {
            return nil
        }
        return isBackgroundDark ? .darkAqua : .aqua
    }

    static func alternateScreenAnnouncement(showAlternateScreen: Bool,
                                            announce: Bool) -> String? {
        guard announce else {
            return nil
        }
        return showAlternateScreen ? "Switching to alternate screen" : "Switching to main screen"
    }
}

struct PTYSessionFilterUpdateQueue {
    enum Item {
        case append(ScreenCharArray)
        case removeLastLine
    }

    private var items: [Item] = []

    var count: Int {
        return items.count
    }

    mutating func enqueueAppend(_ sca: ScreenCharArray) -> Bool {
        let wasEmpty = items.isEmpty
        items.append(.append(sca))
        return wasEmpty
    }

    mutating func enqueueRemoveLastLine() {
        items.append(.removeLastLine)
    }

    mutating func drain() -> [Item] {
        let drained = items
        items.removeAll(keepingCapacity: true)
        return drained
    }

    mutating func discardAll() {
        items.removeAll(keepingCapacity: false)
    }
}

@objc final class PTYSessionDisplayCoordinator: NSObject,
    iTermUpdateCadenceControllerDelegate,
    iTermBackgroundDrawingHelperDelegate,
    iTermIntervalTreeObserver,
    FilterDestination,
    TailFindControllerDelegate {

    private weak var session: PTYSession?
    private var filterUpdateQueue = PTYSessionFilterUpdateQueue()
    private var needsComposerColorUpdate = false
    private var screenshotBackgroundDrawingHelper: iTermBackgroundDrawingHelper?
    private var screenshotBackgroundDrawingDelegate: ScreenshotBackgroundDrawingDelegate?
    private var backgroundDrawingHelper: iTermBackgroundDrawingHelper?

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - iTermUpdateCadenceControllerDelegate

    @objc(updateCadenceControllerUpdateDisplay:)
    func updateCadenceControllerUpdateDisplay(_ controller: iTermUpdateCadenceController?) {
        DLog("Cadence controller requests display")
        session?.updateDisplayBecause("Cadence controller update")
    }

    @objc func updateCadenceControllerState() -> iTermUpdateCadenceState {
        var state = iTermUpdateCadenceState()
        guard let session else {
            return state
        }
        state.active = ObjCBool(session.active)
        state.idle = ObjCBool(session.isIdle)
        let visibleTab = session.delegate?.sessionBelongsToVisibleTab() ?? false
        let miniaturized = session.view?.window?.isMiniaturized ?? false
        state.visible = ObjCBool(visibleTab && !miniaturized)

        let useMetal = session.useMetal
        state.useAdaptiveFrameRate = ObjCBool(PTYSessionCadencePolicy.useAdaptiveFrameRate(
            useMetal: useMetal,
            maximizeThroughput: iTermPreferences.maximizeThroughput(),
            softAlternateScreenMode: session.screen.terminalSoftAlternateScreenMode,
            disableAdaptiveInInteractiveApps: iTermAdvancedSettingsModel.disableAdaptiveFrameRateInInteractiveApps(),
            defaultUseAdaptiveFrameRate: session.useAdaptiveFrameRateSetting
        ))
        state.adaptiveFrameRateThroughputThreshold = session.adaptiveFrameRateThroughputThreshold
        state.slowFrameRate = PTYSessionCadencePolicy.slowFrameRate(
            useMetal: useMetal,
            metalSlowFrameRate: iTermAdvancedSettingsModel.metalSlowFrameRate(),
            legacySlowFrameRate: iTermAdvancedSettingsModel.slowFrameRate()
        )
        state.liveResizing = ObjCBool(session.inLiveResize)
        let supportsHighFrameRate = session.textview?.window?.screen?.it_supportsHighFrameRates() ?? false
        state.proMotion = ObjCBool(ProcessInfo.it_hasARMProcessor && supportsHighFrameRate)
        state.estimatedThroughput = session.estimatedThroughput
        state.lowPowerMode = ObjCBool(iTermPowerManager.sharedInstance().isLowPowerModeEnabled)
        return state
    }

    @objc(cadenceControllerActiveStateDidChange:)
    func cadenceControllerActiveStateDidChange(_ active: Bool) {
        session?.delegate?.sessionUpdateMetalAllowed()
    }

    @objc(cadenceController:didChangeCadence:)
    func cadenceController(_ controller: iTermUpdateCadenceController?,
                           didChangeCadence state: iTermUpdateCadenceState) {
        guard let session else { return }
        let frameRate = PTYSessionCadencePolicy.metalMaxFrameRate(
            lowPowerMode: state.lowPowerMode.boolValue,
            lowPowerModeFrameRate: Int(iTermAdvancedSettingsModel.lowPowerModeFrameRate())
        )
        MainActor.assumeIsolated {
            session.view?.metalView?.maxFrameRate = frameRate
        }
    }

    @objc func updateCadenceControllerWindowHasSheet() -> Bool {
        return !(session?.view?.window?.sheets.isEmpty ?? true)
    }

    // MARK: - iTermBackgroundDrawingHelperDelegate

    @objc func backgroundDrawingHelperView() -> SessionView? {
        return session?.view
    }

    @objc func backgroundDrawingHelperImage() -> iTermImageWrapper? {
        return session?.effectiveBackgroundImage
    }

    @objc func backgroundDrawingHelperUseTransparency() -> Bool {
        return session?.textview?.useTransparency ?? false
    }

    @objc func backgroundDrawingHelperTransparency() -> CGFloat {
        return session?.textview?.transparency ?? 0
    }

    @objc func backgroundDrawingHelperBackgroundImageMode() -> iTermBackgroundImageMode {
        return session?.effectiveBackgroundImageMode ?? .stretch
    }

    @objc func backgroundDrawingHelperDefaultBackgroundColor() -> NSColor? {
        return session?.processedBackgroundColor
    }

    @objc func backgroundDrawingHelperBlending() -> CGFloat {
        return session?.effectiveBlend ?? 0
    }

    // MARK: - iTermIntervalTreeObserver

    @objc func intervalTreeDidReset() {
        iTermGCD.assertMainQueueSafe()
        guard PTYSessionMarksMinimapPolicy.shouldUpdateMarks(
            showLocationsInScrollbar: iTermAdvancedSettingsModel.showLocationsInScrollbar(),
            showMarksInScrollbar: iTermAdvancedSettingsModel.showMarksInScrollbar()
        ) else {
            return
        }
        initializeMarksMinimap()
    }

    @objc func initializeMarksMinimap() {
        guard let session,
              let marksMinimap = session.view?.marksMinimap else {
            return
        }
        marksMinimap.removeAllObjects()
        let count = Int(iTermIntervalTreeObjectType.unknown.rawValue)
        var sets = [Int: NSMutableIndexSet]()
        session.screen.enumerateObservableMarks { type, line, _ in
            let key = Int(type.rawValue)
            let set = sets[key] ?? NSMutableIndexSet()
            sets[key] = set
            set.add(line)
        }
        for index in 0..<count {
            marksMinimap.setLines(sets[index] ?? NSMutableIndexSet(), forType: index)
        }
    }

    @objc(intervalTreeDidAddObjectOfType:onLine:)
    func intervalTreeDidAddObject(of type: iTermIntervalTreeObjectType, onLine line: Int) {
        addMarkToMinimap(ofType: type, onLine: line)
    }

    private func addMarkToMinimap(ofType type: iTermIntervalTreeObjectType, onLine line: Int) {
        DLog("Add at \(line)")
        iTermGCD.assertMainQueueSafe()
        guard PTYSessionMarksMinimapPolicy.shouldUpdateMarks(
            showLocationsInScrollbar: iTermAdvancedSettingsModel.showLocationsInScrollbar(),
            showMarksInScrollbar: iTermAdvancedSettingsModel.showMarksInScrollbar()
        ) else {
            return
        }
        if PTYSessionMarksMinimapPolicy.tracksObjectType(type) {
            session?.view?.marksMinimap?.addObject(ofType: Int(type.rawValue), onLine: line)
        }
    }

    @objc(intervalTreeDidHideObject:ofType:onLine:)
    func intervalTreeDidHide(_ object: IntervalTreeImmutableObject,
                             of type: iTermIntervalTreeObjectType,
                             onLine line: Int) {
        DLog("Hide \(object)")
        if let portholeMark = PortholeMark.cast(from: object),
           let porthole = PortholeRegistry.instance[portholeMark.uniqueIdentifier] {
            session?.textview?.hidePorthole(porthole)
        }
        removeMarkFromMinimap(ofType: type, onLine: line)
    }

    @objc(intervalTreeDidUnhideObject:ofType:onLine:)
    func intervalTreeDidUnhideObject(_ object: IntervalTreeImmutableObject,
                                     of type: iTermIntervalTreeObjectType,
                                     onLine line: Int) {
        DLog("Unhide \(object)")
        if let portholeMark = PortholeMark.cast(from: object),
           let porthole = PortholeRegistry.instance[portholeMark.uniqueIdentifier] {
            session?.textview?.unhidePorthole(porthole)
        }
        addMarkToMinimap(ofType: type, onLine: line)
    }

    @objc(intervalTreeDidPermanentlyRemoveHiddenObject:ofType:)
    func intervalTreeDidPermanentlyRemoveHiddenObject(_ object: IntervalTreeImmutableObject,
                                                      of type: iTermIntervalTreeObjectType) {
        DLog("Permanently remove hidden \(object)")
        if type == .porthole, let portholeMark = PortholeMark.cast(from: object) {
            session?.textview?.forciblyRemovePorthole(uniqueIdentifier: portholeMark.uniqueIdentifier)
        }
    }

    @objc(intervalTreeDidRemoveObjectOfType:onLine:)
    func intervalTreeDidRemoveObject(of type: iTermIntervalTreeObjectType, onLine line: Int) {
        DLog("Remove at \(line)")
        if type == .porthole {
            session?.textview?.setNeedsPrunePortholes(true)
        }
        removeMarkFromMinimap(ofType: type, onLine: line)
    }

    private func removeMarkFromMinimap(ofType type: iTermIntervalTreeObjectType, onLine line: Int) {
        guard PTYSessionMarksMinimapPolicy.shouldUpdateMarks(
            showLocationsInScrollbar: iTermAdvancedSettingsModel.showLocationsInScrollbar(),
            showMarksInScrollbar: iTermAdvancedSettingsModel.showMarksInScrollbar()
        ) else {
            return
        }
        if PTYSessionMarksMinimapPolicy.tracksObjectType(type) {
            session?.view?.marksMinimap?.removeObject(ofType: Int(type.rawValue), fromLine: line)
        }
    }

    @objc func intervalTreeVisibleRangeDidChange() {
        iTermGCD.assertMainQueueSafe()
        updateMarksMinimapRangeOfVisibleLines()
    }

    @objc(intervalTreeDidMoveObjects:)
    func intervalTreeDidMove(_ objects: [IntervalTreeImmutableObject]) {
        session?.textview?.updatePortholeFrames()
    }

    @objc func updateMarksMinimapRangeOfVisibleLines() {
        guard let session,
              iTermAdvancedSettingsModel.showLocationsInScrollbar() else {
            return
        }
        session.view?.marksMinimap?.setFirstVisibleLine(
            Int(session.screen.totalScrollbackOverflow()),
            numberOfVisibleLines: Int(session.screen.numberOfLines())
        )
    }

    // MARK: - FilterDestination

    @objc func discardPendingFilterUpdates() {
        DLog("\(String(describing: session)): Discarding \(filterUpdateQueue.count) pending filter updates")
        filterUpdateQueue.discardAll()
    }

    @objc(filterDestinationAppendScreenCharArray:)
    func append(_ sca: ScreenCharArray) {
        let wasEmpty = filterUpdateQueue.enqueueAppend(sca)
        DLog("\(String(describing: session)): filterDestinationAppendScreenCharArray: Add <\(sca)> to pending filter update which now has \(filterUpdateQueue.count) entries")
        if wasEmpty {
            scheduleFilterUpdate()
        }
    }

    private func scheduleFilterUpdate() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let session = self.session else { return }
            DLog("\(session): scheduleFilterUpdate: Draining \(self.filterUpdateQueue.count) pending filter updates")
            session.screen.performBlock(joinedThreads: { _, mutableState, _ in
                let items = self.filterUpdateQueue.drain()
                for item in items {
                    switch item {
                    case .append(let sca):
                        DLog("\(session): Appending filter result line: \(sca)")
                        mutableState.appendScreenChars(
                            sca.line,
                            length: sca.length,
                            externalAttributeIndex: sca.eaIndex,
                            continuation: sca.continuation,
                            rtlFound: sca.metadata.rtlFound.boolValue,
                            lineAttribute: sca.metadata.lineAttribute
                        )
                    case .removeLastLine:
                        DLog("\(session): Removing last line from filter results")
                        mutableState.removeLastLine()
                    }
                }
            })
        }
    }

    @objc(filterDestinationRemoveLastLine)
    func removeLastLine() {
        DLog("\(String(describing: session)): filterDestinationRemoveLastLine")
        filterUpdateQueue.enqueueRemoveLastLine()
        scheduleFilterUpdate()
    }

    // MARK: - TailFindControllerDelegate

    func tailFindControllerBelongsToVisibleTab() -> Bool {
        return session?.delegate?.sessionBelongsToVisibleTab() ?? false
    }

    func tailFindControllerFindOnPageHelper() -> iTermFindOnPageHelper {
        it_assert(session?.textview?.findOnPageHelper != nil, "findOnPageHelper required for tail find")
        return session!.textview!.findOnPageHelper
    }

    func tailFindControllerRemoveSearchResults(inRange rangeSearched: VT100GridAbsCoordRange) {
        session?.textview?.removeSearchResults(in: rangeSearched)
    }

    func tailFindControllerAdd(searchResult: SearchResult) {
        session?.textview?.add(searchResult)
    }

    func tailFindControllerDoesNeedDisplay() {
        session?.textview?.requestDelegateRedraw()
    }

    func tailFindControllerDidFinish(atLocation location: LineBufferPosition?) {
        guard let session else { return }
        if let searchEngine = session.screen.searchEngine() {
            searchEngine.lastStartPosition = location ?? searchEngine.lastEndOfBufferPosition
        }
        session.view?.findDriver?.viewController?.countDidChange()
    }

    func tailFindControllerMainSearchEngine() -> iTermSearchEngine {
        it_assert(session?.screen.searchEngine() != nil, "searchEngine required for tail find")
        return session!.screen.searchEngine()!
    }

    func tailFindControllerPositionForTailSearchOfMainSearchEngine() -> LineBufferPosition {
        it_assert(session?.screen != nil, "screen required for tail find")
        return session!.screen.positionForTailSearchOfScreen()
    }

    func tailFindControllerDidBecomeIdle() {
        session?.clearTailFindController()
    }

    // MARK: - Composer Color Updates

    @objc(setNeedsComposerColorUpdate:)
    func setNeedsComposerColorUpdate(_ needed: Bool) {
        if needsComposerColorUpdate && needed {
            return
        }
        needsComposerColorUpdate = needed
        if needed {
            DispatchQueue.main.async { [weak self] in
                self?.updateComposerColors()
            }
        }
    }

    private func updateComposerColors() {
        guard let session, session.textview != nil else {
            return
        }
        setNeedsComposerColorUpdate(false)
        guard session.haveAutoComposer(),
              let userData = session.composerManager.prefixUserData as? [AnyHashable: Any],
              let promptText = userData[PTYSessionComposerPrefixUserDataKeyPrompt] as? [ScreenCharArray] else {
            return
        }
        let prompt = session.kernedAttributedString(forScreenChars: promptText,
                                                    elideDefaultBackgroundColor: true)
        session.composerManager.setPrefix(prompt, userData: session.composerManager.prefixUserData)
    }

    // MARK: - Screenshot Background Rendering

    @objc(screenshotBackgroundSliceForRect:ofTotalSize:)
    func screenshotBackgroundSlice(for sliceRect: NSRect, totalSize: NSSize) -> NSImage? {
        guard sliceRect.size.width > 0,
              sliceRect.size.height > 0,
              totalSize.width > 0,
              totalSize.height > 0,
              let session else {
            return nil
        }
        // Force the fill opaque: a screenshot has nothing behind it, so transparency
        // settings shouldn't leak into the saved file.
        let backgroundColor = session.processedBackgroundColor?.withAlphaComponent(1) ?? .black
        let localRect = NSRect(origin: .zero, size: sliceRect.size)
        let result = NSImage(size: sliceRect.size)
        result.lockFocus()
        defer { result.unlockFocus() }

        backgroundColor.set()
        localRect.fill(using: .copy)

        if let backgroundImage = session.effectiveBackgroundImage {
            if session.effectiveBackgroundImageMode == .tile {
                if let context = NSGraphicsContext.current {
                    context.saveGraphicsState()
                    context.patternPhase = NSPoint(x: -sliceRect.origin.x, y: -sliceRect.origin.y)
                    NSColor(patternImage: backgroundImage.image).set()
                    localRect.fill(using: .sourceOver)
                    context.restoreGraphicsState()
                }
                backgroundColor.withAlphaComponent(1.0 - session.effectiveBlend).set()
                localRect.fill(using: .sourceOver)
            } else {
                if screenshotBackgroundDrawingHelper == nil {
                    let delegate = ScreenshotBackgroundDrawingDelegate()
                    delegate.coordinator = self
                    screenshotBackgroundDrawingDelegate = delegate
                    let helper = iTermBackgroundDrawingHelper()
                    helper.delegate = delegate
                    screenshotBackgroundDrawingHelper = helper
                }
                let transform = NSAffineTransform()
                transform.translateX(by: -sliceRect.origin.x, yBy: -sliceRect.origin.y)
                transform.concat()
                let totalRect = NSRect(origin: .zero, size: totalSize)
                let scratch = NSView(frame: totalRect)
                screenshotBackgroundDrawingHelper?.drawBackgroundImage(
                    in: scratch,
                    container: scratch,
                    dirtyRect: sliceRect,
                    visibleRectInContainer: totalRect,
                    blendDefaultBackground: true,
                    flip: false,
                    virtualOffset: 0
                )
            }
        }
        return result
    }

    @objc func invalidateBackgroundDrawingHelper() {
        backgroundDrawingHelper?.invalidate()
    }

    @objc(drawBackgroundImageInView:viewRect:blendDefaultBackground:virtualOffset:)
    func drawBackgroundImage(
        in view: NSView,
        viewRect dirtyRect: NSRect,
        blendDefaultBackground: Bool,
        virtualOffset: CGFloat
    ) -> Bool {
        guard let session else {
            return false
        }
        if backgroundDrawingHelper == nil {
            let helper = iTermBackgroundDrawingHelper()
            helper.delegate = self
            backgroundDrawingHelper = helper
        }
        if iTermPreferences.perPaneBackgroundImage() {
            guard let sessionView = session.view else {
                return false
            }
            let contentRect = sessionView.contentRect()
            guard contentRect.size.width != 0 && contentRect.size.height != 0 else {
                return false
            }
            backgroundDrawingHelper?.drawBackgroundImage(
                in: view,
                container: sessionView,
                dirtyRect: dirtyRect,
                visibleRectInContainer: NSRect(origin: .zero, size: contentRect.size),
                blendDefaultBackground: blendDefaultBackground,
                flip: false,
                virtualOffset: virtualOffset
            )
        } else {
            let container = session.delegate?.sessionContainerView(session)
            var visibleRect = view.enclosingScrollView?.documentVisibleRect ?? .zero
            visibleRect.origin.y -= CGFloat(iTermPreferences.topBottomMargins())
            let clippedDirtyRect = NSIntersectionRect(dirtyRect, visibleRect)
            let includeBottomStatusBar = !iTermPreferences.bool(forKey: kPreferenceKeySeparateStatusBarsPerPane)
            let windowVisibleRect = session.view?.insetRect(
                container?.bounds ?? .zero,
                flipped: true,
                includeBottomStatusBar: includeBottomStatusBar
            ) ?? .zero
            if let container {
                backgroundDrawingHelper?.drawBackgroundImage(
                    in: view,
                    container: container,
                    dirtyRect: clippedDirtyRect,
                    visibleRectInContainer: windowVisibleRect,
                    blendDefaultBackground: blendDefaultBackground,
                    flip: true,
                    virtualOffset: virtualOffset
                )
            }
        }
        return true
    }

    // MARK: - Snapshots & Transparency (Wave 13)

    @objc static func clampedTransparency(_ transparency: Float) -> Float {
        min(transparency, 0.9)
    }

    static func centeredSnapshotRect(
        centerPoint: NSPoint,
        requestedSize: NSSize,
        boundsSize: NSSize
    ) -> NSRect {
        var rect = NSRect(
            x: min(max(0, centerPoint.x - requestedSize.width / 2), boundsSize.width),
            y: min(max(0, centerPoint.y - requestedSize.height / 2), boundsSize.height),
            width: min(boundsSize.width, requestedSize.width),
            height: min(boundsSize.height, requestedSize.height)
        )
        let xOverage = rect.maxX - boundsSize.width
        if xOverage > 0 {
            rect.origin.x -= xOverage
        }
        let yOverage = rect.maxY - boundsSize.height
        if yOverage > 0 {
            rect.origin.y -= yOverage
        }
        return rect
    }

    @objc func terminalContentSnapshot() -> NSImage? {
        guard let session else {
            return nil
        }
        // Intentionally skip refresh here; see PTYSession.m history.
        if let textview = session.textview {
            let range = textview.rangeOfVisibleLines
            if range.length > 0 {
                let bg = textview.colorMap.color(forKey: kColorMapBackground)
                if let rendered = textview.renderImage(
                    withLines: NSRange(location: Int(range.location), length: Int(range.length)),
                    includeMargins: true,
                    backgroundColor: bg,
                    showCursor: true
                ) {
                    return rendered
                }
            }
        }
        if session.view?.useMetal == true,
           let metalImage = session.view?.drawMetalFrameToImage() {
            return metalImage
        }
        return session.view?.snapshot()
    }

    @objc func screenshotPNGData() -> Data? {
        guard let image = terminalContentSnapshot() else {
            return nil
        }
        return iTermAnnotatedScreenshot.pngData(from: image)
    }

    @objc(snapshotCenteredOn:size:)
    func snapshotCentered(on coord: VT100GridAbsCoord, size: NSSize) -> NSImage? {
        guard let session,
              let textview = session.textview else {
            return nil
        }
        let overflow = session.screen.totalScrollbackOverflow()
        guard overflow <= coord.y else {
            return nil
        }
        let relativeCoord = VT100GridCoordMake(
            coord.x,
            Int32(coord.y - overflow)
        )
        let centerPoint = textview.point(for: relativeCoord)
        let rect = Self.centeredSnapshotRect(
            centerPoint: centerPoint,
            requestedSize: size,
            boundsSize: textview.bounds.size
        )
        return textview.snapshot(of: rect)
    }

    @objc(dragImageFromSnapshot:)
    static func dragImage(from image: NSImage) -> NSImage {
        let dragImage = NSImage(size: image.size)
        dragImage.lockFocus()
        image.draw(
            at: .zero,
            from: .zero,
            operation: .sourceOver,
            fraction: 0.5
        )
        dragImage.unlockFocus()
        return dragImage
    }

    // MARK: - Wave 21: Lines Shifted Notification

    static func linesShiftedUserInfo(
        absLine: Int64,
        delta: Int64,
        mark: iTermWidthSavingMark?,
        reason: iTermLinesShiftedReason,
        replacedRange: NSRange,
        converter: @escaping (VT100GridCoord) -> VT100GridCoord
    ) -> [AnyHashable: Any] {
        let block: @convention(block) (VT100GridCoord) -> VT100GridCoord = { coord in
            converter(coord)
        }
        var userInfo: [AnyHashable: Any] = [
            LinesShiftedNotification.absLineKey: NSNumber(value: absLine),
            LinesShiftedNotification.deltaKey: NSNumber(value: delta),
            LinesShiftedNotification.reasonKey: NSNumber(value: reason.rawValue),
            LinesShiftedNotification.replacedRangeKey: NSValue(range: replacedRange),
            LinesShiftedNotification.converterKey: block
        ]
        if let mark {
            userInfo[LinesShiftedNotification.markKey] = mark
        }
        return userInfo
    }

    @objc(postLinesShiftedAtAbsLine:by:mark:reason:replacedRange:converter:)
    func postLinesShifted(
        atAbsLine absLine: Int64,
        by delta: Int64,
        mark: iTermWidthSavingMark?,
        reason: iTermLinesShiftedReason,
        replacedRange: NSRange,
        converter: @escaping (VT100GridCoord) -> VT100GridCoord
    ) {
        guard let session else {
            return
        }
        let userInfo = Self.linesShiftedUserInfo(
            absLine: absLine,
            delta: delta,
            mark: mark,
            reason: reason,
            replacedRange: replacedRange,
            converter: converter
        )
        NotificationCenter.default.post(
            name: LinesShiftedNotification.name,
            object: session.screen.immutableState.mainThreadPoolGuid,
            userInfo: userInfo
        )
    }
}

private final class ScreenshotBackgroundDrawingDelegate: NSObject, iTermBackgroundDrawingHelperDelegate {
    weak var coordinator: PTYSessionDisplayCoordinator?

    func backgroundDrawingHelperView() -> SessionView? {
        coordinator?.backgroundDrawingHelperView()
    }

    func backgroundDrawingHelperImage() -> iTermImageWrapper? {
        coordinator?.backgroundDrawingHelperImage()
    }

    func backgroundDrawingHelperUseTransparency() -> Bool {
        false
    }

    func backgroundDrawingHelperTransparency() -> CGFloat {
        0
    }

    func backgroundDrawingHelperBackgroundImageMode() -> iTermBackgroundImageMode {
        coordinator?.backgroundDrawingHelperBackgroundImageMode() ?? .stretch
    }

    func backgroundDrawingHelperDefaultBackgroundColor() -> NSColor? {
        coordinator?.backgroundDrawingHelperDefaultBackgroundColor()
    }

    func backgroundDrawingHelperBlending() -> CGFloat {
        coordinator?.backgroundDrawingHelperBlending() ?? 0
    }
}

extension PTYSessionDisplayCoordinator {
    @objc func effectiveBlend() -> CGFloat {
        guard let session else { return 0 }
        return PTYSessionBackgroundImagePolicy.effectiveBlend(
            hasEffectiveImage: session.effectiveBackgroundImage != nil,
            perPaneBackgroundImage: iTermPreferences.perPaneBackgroundImage(),
            hasSessionImage: session.backgroundImage != nil,
            desiredBlend: session.desiredBlend,
            delegateBlend: session.delegate?.sessionBlend() ?? 0
        )
    }

    @objc(textViewBackgroundColorDidChangeFrom:to:)
    func textViewBackgroundColorDidChange(from before: NSColor?, to after: NSColor?) {
        guard let session else { return }
        DLog("\(Thread.callStackSymbols)")
        let darknessDidChange = (before?.isDark ?? false) != (after?.isDark ?? false)
        session.backgroundColorDidChangeJigglingIfNeeded(darknessDidChange)
        session.updateAutoComposerSeparatorVisibility()
        // Dispatch asynchronously so appearance updates and tmux reports don't run inside a side effect.
        DispatchQueue.main.async { [weak session] in
            guard let session else { return }
            session.updateAppearanceForMinimalTheme()
            session.sendTmuxPaneColors(foreground: false, background: true)
            if darknessDidChange {
                session.notifyTerminalOfDarknessChange()
            }
        }
    }

    @objc func screenDidReset() {
        guard let session else { return }
        session.cursorGuideSettingHasChanged = false
        session.textview?.highlightCursorLine = iTermProfilePreferences.bool(
            forColorKey: KEY_USE_CURSOR_GUIDE,
            dark: session.screen.colorMap.darkMode,
            profile: session.profile ?? [:]
        )
        session.cursorTypeOverride = nil
        session.textview?.requestDelegateRedraw()
        session.restoreColorsFromProfile()
        session.screen.trackCursorLineMovement = false
    }
}

extension PTYSession: PTYSessionBackgroundImageTarget {
    @objc(reallySetBackgroundImagePath:)
    func displayBackgroundImage(at imageFilePath: String?) {
        DLog("reallySetBackgroundImagePath:\(String(describing: imageFilePath))")
        let resolved = PTYSessionBackgroundImagePolicy.resolvedPath(imageFilePath) { relativePath in
            let bundle = Bundle(for: type(of: self))
            let found = bundle.path(forResource: relativePath, ofType: "")
            DLog("Not an absolute path. Use bundle-relative path of \(String(describing: found))")
            return found
        }
        if let resolved {
            backgroundImage = iTermSharedImageStore.sharedInstance().image(withContentsOfFile: resolved)
        } else {
            DLog("Clearing background image")
            backgroundImage = nil
        }
        textview?.requestDelegateRedraw()
        invalidateBlend()
    }

    @objc(loadColorsFromProfile:)
    func loadColors(fromProfile aDict: [AnyHashable: Any]) {
        let dark = MainActor.assumeIsolated { NSApp.effectiveAppearance.it_isDark }
        let snapshot = PTYSessionColorOverrides.profileColorsSnapshot(
            forProfile: aDict,
            previousProfile: profile,
            dark: dark
        )
        screen.setColorsFrom(snapshot.colorTable, harmonize: snapshot.harmonize)
        if snapshot.selectedTextColorChanged {
            textview?.updatePortholeColors(
                useSelectedTextColor: snapshot.willUseSelectedTextColor,
                deferUpdate: true
            )
        }
        sessionCursorGuideColor = snapshot.cursorGuideColor
        if !cursorGuideSettingHasChanged {
            textview?.highlightCursorLine = snapshot.useCursorGuide
        }
        let activePaneBorderChanged = (snapshot.useActivePaneBorder != sessionUseActivePaneBorder ||
                                       snapshot.activePaneBorderColor != sessionActivePaneBorderColor)
        sessionUseActivePaneBorder = snapshot.useActivePaneBorder
        sessionActivePaneBorderColor = snapshot.activePaneBorderColor
        if activePaneBorderChanged {
            // Changing colors doesn't lay out the view, so update the border explicitly.
            view?.updateActivePaneBorder()
        }
        setSmartCursorColor(snapshot.smartCursorColor)
        DLog("set min contrast to \(snapshot.minimumContrast) using key \(snapshot.minimumContrastKey)")
        setMinimumContrast(snapshot.minimumContrast)
    }

    @objc func updateViewBackgroundImage() {
        if iTermPreferences.perPaneBackgroundImage() {
            DLog("Update per-pane background image")
            view?.image = backgroundImage
            view?.imageMode = backgroundImageMode
            view?.setTerminalBackgroundColor(effectiveProcessedBackgroundColor)
            return
        }
        view?.image = nil
        view?.setTerminalBackgroundColor(processedBackgroundColor)
        invalidateBlend()
        delegate?.session(self,
                          setBackgroundImage: backgroundImage,
                          mode: backgroundImageMode,
                          backgroundColor: processedBackgroundColor)
    }

    @objc(setShowAlternateScreen:announce:)
    func setShowAlternateScreen(_ showAlternateScreen: Bool, announce: Bool) {
        if screen.showingAlternateScreen() == showAlternateScreen {
            return
        }
        if let message = PTYSessionBackgroundImagePolicy.alternateScreenAnnouncement(
            showAlternateScreen: showAlternateScreen,
            announce: announce
        ) {
            view?.showUnobtrusiveMessage(message)
        }
        screen.performBlock(joinedThreads: { terminal, _, _ in
            terminal?.toggleAlternateScreen()
        })
    }

    @objc func updateAppearanceForMinimalTheme() {
        let style = iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) ?? .TAB_STYLE_AUTOMATIC
        let isDark = effectiveUnprocessedBackgroundColor?.isDark ?? false
        let appearance = PTYSessionBackgroundImagePolicy.minimalThemeAppearanceName(
            tabStyle: style,
            isBackgroundDark: isDark
        ).flatMap(NSAppearance.init(named:))
        view?.appearance = appearance
        statusBarViewController?.view.appearance = appearance
    }

    @objc func notifyTerminalOfDarknessChange() {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.darknessDidChange()
        })
    }
}

// MARK: - Wave 29 Pure Policies & Swift Implementations

extension PTYSessionDisplayCoordinator {
    static func shouldUseDarkColorMap(
        isMinimalTabStyle: Bool,
        backgroundIsDark: Bool,
        appearanceIsDark: Bool
    ) -> Bool {
        isMinimalTabStyle ? backgroundIsDark : appearanceIsDark
    }

    @objc(textViewEdgeInsetsForContainerSize:innerFrame:)
    static func textViewEdgeInsets(
        containerSize: NSSize,
        innerFrame: NSRect
    ) -> NSEdgeInsets {
        NSEdgeInsets(
            top: containerSize.height - innerFrame.maxY,
            left: innerFrame.minX,
            bottom: innerFrame.minY,
            right: containerSize.width - innerFrame.maxX
        )
    }

    static func shouldResetNewOutputOnResignActive(
        hasNewOutput: Bool,
        isInSelectedTab: Bool,
        hasPostedNewOutputNotification: Bool
    ) -> Bool {
        hasNewOutput && isInSelectedTab && !hasPostedNewOutputNotification
    }
}

extension PTYSession {
    @objc(setNeedsDisplay:)
    func setNeedsDisplay(_ needsDisplay: Bool) {
        textViewWrapper?.needsDisplay = needsDisplay
    }

    @objc func shouldDrawBackgroundImageManually() -> Bool {
        NSView.iterm_takingSnapshot()
    }

    @objc(setSmartCursorColor:)
    func setSmartCursorColor(_ value: Bool) {
        textview?.useSmartCursorColor = value
    }

    @objc(setMinimumContrast:)
    func setMinimumContrast(_ value: Float) {
        textview?.setMinimumContrast(Double(value))
    }

    @objc func useTransparencyDidChange() {
        swiftState.displayCoordinator.performUseTransparencyDidChange()
    }

    @objc func invalidateBlend() {
        swiftState.displayCoordinator.performInvalidateBlend()
    }

    @objc(setTransparencyAffectsOnlyDefaultBackgroundColor:)
    func setTransparencyAffectsOnlyDefaultBackgroundColor(_ value: Bool) {
        textview?.setTransparencyAffectsOnlyDefaultBackgroundColor(value)
    }

    @objc func snapshot() -> NSImage? {
        DLog("Session \(self) calling refresh")
        _ = textview?.refresh()
        return view?.snapshot()
    }

    @objc func terminalContentSnapshot() -> NSImage? {
        swiftState.displayCoordinator.terminalContentSnapshot()
    }

    @objc(screenshotBackgroundSliceForRect:ofTotalSize:)
    func screenshotBackgroundSlice(for sliceRect: NSRect, ofTotalSize totalSize: NSSize) -> NSImage? {
        swiftState.displayCoordinator.screenshotBackgroundSlice(for: sliceRect, totalSize: totalSize)
    }

    @objc func screenshotPNGData() -> Data? {
        swiftState.displayCoordinator.screenshotPNGData()
    }

    @objc(snapshotCenteredOn:size:)
    func snapshotCentered(on coord: VT100GridAbsCoord, size: NSSize) -> NSImage? {
        swiftState.displayCoordinator.snapshotCentered(on: coord, size: size)
    }

    @objc func colorMapShouldBeInDarkMode() -> Bool {
        swiftState.displayCoordinator.performColorMapShouldBeInDarkMode()
    }

    @objc(backgroundColorDidChangeJigglingIfNeeded:)
    func backgroundColorDidChangeJigglingIfNeeded(_ canJiggle: Bool) {
        delegate?.sessionBackgroundColorDidChange(self)
        delegate?.sessionUpdateMetalAllowed()
        statusBarViewController?.updateColors()
        textViewWrapper?.needsDisplay = true
        view?.needsDisplay = true
        if canJiggle && isProfileInitialized {
            setNeedsJiggle(true)
        }
    }

    @objc(boundingFrameForWindowedRange:)
    func boundingFrame(for range: VT100GridWindowedRange) -> NSRect {
        guard let textview, let view else {
            return .zero
        }
        let visibleRect = textview.enclosingScrollView?.documentVisibleRect ?? .zero
        let gridRect = VT100GridWindowedRangeBoundingRect(range)
        let topLeft = textview.rect(for: VT100GridRectTopLeft(gridRect))
        let topRight = textview.rect(for: VT100GridRectTopRight(gridRect))
        let bottomLeft = textview.rect(for: VT100GridRectBottomLeft(gridRect))
        let bottomRight = textview.rect(for: VT100GridRectBottomRight(gridRect))
        let anchorRect = topLeft.union(topRight).union(bottomLeft).union(bottomRight)
        let visibleAnchorRect = anchorRect.intersection(visibleRect)
        return view.convert(visibleAnchorRect, from: textview)
    }

    @objc func requestRedraw() {
        swiftState.displayCoordinator.performRequestRedraw()
    }

    @objc(copyTextFromBlockWithID:)
    func copyTextFromBlock(withID blockID: String) {
        let absLine = screen.startAbsLine(forBlock: blockID)
        if absLine < 0 {
            return
        }
        textview?.copyBlock(blockID, includingAbsLine: absLine)
    }

    @objc func loadInitialColorTableAndResetCursorGuide() {
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.loadInitialColorTable()
        })
        resetCursorGuide()
        DispatchQueue.main.async { [weak self] in
            self?.markProfileInitialized()
        }
    }

    @objc func resetCursorGuide() {
        textview?.highlightCursorLine = iTermProfilePreferences.bool(
            forColorKey: KEY_USE_CURSOR_GUIDE,
            dark: NSApp.effectiveAppearance.it_isDark,
            profile: profile ?? [:]
        )
    }

    @objc(tabColorInProfile:)
    func tabColor(inProfile profile: [AnyHashable: Any]) -> NSColor? {
        PTYSessionProfileApplication.tabColor(inProfile: profile, dark: screen.colorMap.darkMode)
    }

    @objc(setColorsFromPresetNamed:)
    func setColorsFromPresetNamed(_ presetName: String) {
        PTYSessionProfileApplication.applyColors(fromPresetNamed: presetName, to: self)
    }

    @objc(amendedColorKey:)
    func amendedColorKey(_ baseKey: String) -> String {
        iTermAmendedColorKey(baseKey, profile ?? [:], NSApp.effectiveAppearance.it_isDark)
    }

    @objc(fontWithRelativeSize:from:)
    func font(withRelativeSize dir: Int32, from font: NSFont) -> NSFont {
        font.it_fontByAdding(toPointSize: CGFloat(dir))
    }

    @objc(setFontTable:horizontalSpacing:verticalSpacing:)
    func setFontTable(_ newFontTable: FontTable, horizontalSpacing: CGFloat, verticalSpacing: CGFloat) {
        applyFontTable(newFontTable, horizontalSpacing: horizontalSpacing, verticalSpacing: verticalSpacing)
    }

    @objc(changeFontSizeDirection:)
    func changeFontSizeDirection(_ dir: Int32) {
        applyFontSizeDirection(dir)
    }

    @objc(applicationDidResignActive:)
    func applicationDidResignActive(_ notification: Notification) {
        DLog("\(self)")
        if PTYSessionDisplayCoordinator.shouldResetNewOutputOnResignActive(
            hasNewOutput: newOutput,
            isInSelectedTab: delegate?.sessionIs(inSelectedTab: self) ?? false,
            hasPostedNewOutputNotification: havePostedNewOutputNotification
        ) {
            DLog("self.newOutput = NO")
            newOutput = false
        }
    }

    @objc(refreshTerminal:)
    func refreshTerminal(_ notification: Notification) {
        sync()
    }
}

// MARK: - Wave 32 Display Policies & Implementations

extension PTYSessionDisplayCoordinator {
    static func shouldUpdateMinimalAppearance(
        tabStyle: iTermPreferencesTabStyle,
        useSeparateColorsForLightAndDarkMode: Bool
    ) -> Bool {
        tabStyle == .TAB_STYLE_MINIMAL && useSeparateColorsForLightAndDarkMode
    }

    static func shouldJiggleOnForegroundColorChange(
        profileInitialized: Bool,
        beforeIsDark: Bool,
        afterIsDark: Bool
    ) -> Bool {
        profileInitialized && beforeIsDark != afterIsDark
    }

    func performUseTransparencyDidChange() {
        guard let session else { return }
        if session.view?.window != nil, session.delegate?.realParentWindow() != nil, session.textview != nil {
            session.delegate?.sessionTransparencyDidChange()
            performInvalidateBlend()
        }
    }

    func performInvalidateBlend() {
        guard let session else { return }
        session.textview?.requestDelegateRedraw()
        session.view?.needsDisplay = true
        if let textview = session.textview {
            session.view?.setTransparencyAlpha(textview.transparencyAlpha, blend: effectiveBlend())
        }
    }

    func performColorMapShouldBeInDarkMode() -> Bool {
        guard let session else { return false }
        let minimal = iTermPreferences.int(forKey: kPreferenceKeyTabStyle) == iTermPreferencesTabStyle.TAB_STYLE_MINIMAL.rawValue
        let appearanceIsDark = (session.view?.effectiveAppearance ?? NSApp.effectiveAppearance).it_isDark
        let bgIsDark: Bool
        if minimal {
            let color = iTermProfilePreferences.color(
                forKey: KEY_BACKGROUND_COLOR,
                dark: NSApp.effectiveAppearance.it_isDark,
                profile: session.profile ?? [:]
            )
            bgIsDark = color?.isDark ?? false
            DLog("dark=\(bgIsDark)")
        } else {
            bgIsDark = false
            DLog("Not minimal so fall back to view (\(String(describing: session.view?.effectiveAppearance)))/app (\(NSApp.effectiveAppearance)) appearance")
        }
        return Self.shouldUseDarkColorMap(
            isMinimalTabStyle: minimal,
            backgroundIsDark: bgIsDark,
            appearanceIsDark: appearanceIsDark
        )
    }

    func performRequestRedraw() {
        guard let session else { return }
        session.view?.requestRedraw()
        session.updateWrapperAlpha(forMetalEnabled: session.view?.useMetal ?? false)
    }

    @objc func handleEffectiveAppearanceChange() {
        guard let session else { return }
        DLog("System appearance changed to \(NSApp.effectiveAppearance)")
        let tabStyle = iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) ?? .TAB_STYLE_AUTOMATIC
        let separate = session.screen.colorMap.useSeparateColorsForLightAndDarkMode
        guard Self.shouldUpdateMinimalAppearance(tabStyle: tabStyle, useSeparateColorsForLightAndDarkMode: separate) else {
            return
        }
        DLog("Manually update view appearance")
        let desiredName: NSAppearance.Name = performColorMapShouldBeInDarkMode() ? .darkAqua : .aqua
        guard let desired = NSAppearance(named: desiredName), let view = session.view else {
            return
        }
        if desired.name == view.effectiveAppearance.name {
            view.updateForAppearanceChange()
        } else {
            view.appearance = desired
        }
    }

    @objc func textViewFontDidChange() {
        guard let session else { return }
        if session.isTmuxClient {
            session.notifyTmuxFontChange()
        }
        session.view?.updateScrollFrame()
        session.swiftState.metalCoordinator.updateMetalDriver()
        session.expireNonASCIIGlyphsOnMetalDriver()
    }

    @objc(textViewForegroundColorDidChangeFrom:to:)
    func textViewForegroundColorDidChange(from before: NSColor?, to after: NSColor?) {
        guard let session else { return }
        DLog("\(Thread.callStackSymbols)")
        if Self.shouldJiggleOnForegroundColorChange(
            profileInitialized: session.isProfileInitialized,
            beforeIsDark: before?.isDark ?? false,
            afterIsDark: after?.isDark ?? false
        ) {
            session.setNeedsJiggle(true)
        }
        session.updateComposerManagerFont()
        DispatchQueue.main.async { [weak session] in
            session?.sendTmuxPaneForegroundReport()
        }
    }

    @objc(textViewNeedsDisplayInRect:)
    func textViewNeedsDisplay(in rect: NSRect) {
        guard let session else { return }
        DLog("text view needs display in rect \(NSStringFromRect(rect))")
        if NSIsEmptyRect(rect) {
            performRequestRedraw()
            return
        }
        session.view?.requestRedraw(in: rect)
    }

    @objc func screenResetTailFind() {
        guard let session else { return }
        session.screen.savedFindContextAbsPos = 0
        session.screen.searchEngine()?.updateSnapshot()
        session.screen.searchEngine()?.invalidateLastStartPosition()
        session.existingTailFindController?.reset()
    }

    @objc(setBackgroundImageMode:)
    func setBackgroundImageMode(_ mode: iTermBackgroundImageMode) {
        guard let session else { return }
        invalidateBackgroundDrawingHelper()
        session.setBackgroundImagePathValue(session.backgroundImagePath)
        if iTermPreferences.perPaneBackgroundImage() {
            session.view?.imageMode = mode
        }
    }

    @objc(setTransparency:)
    func setTransparency(_ transparency: Float) {
        guard let session else { return }
        session.textview?.transparency = Double(Self.clampedTransparency(transparency))
        performUseTransparencyDidChange()
        performInvalidateBlend()
    }
}

// MARK: - Wave 37 PTYSession Display & Chrome Extensions

extension PTYSession {
    @objc(asciiBoundingRectForScale:context:)
    func asciiBoundingRect(forScale scale: CGFloat, context: CGContext) -> NSRect {
        guard let textview else { return .zero }
        return iTermCharacterSource.boundingRectForCharacters(
            in: NSRange(location: 32, length: 127 - 32),
            fontTable: textview.fontTable,
            scale: scale,
            useBoldFont: textview.useBoldFont,
            useItalicFont: textview.useItalicFont,
            usesNonAsciiFont: textview.useNonAsciiFont,
            context: context
        )
    }

    @objc func noteUserInput() {
        swiftState.activityAndCadenceCoordinator.noteUserInput()
        DLog("User input noted for \(self)")
    }

    @objc func enableOffscreenMarkAlertsIfNeeded() {
        DLog("enableOffscreenMarkAlertsIfNeeded \(self)")
        swiftState.alertCoordinator.enableOffscreenMarkAlertsIfNeeded()
    }

    @objc func closeComposer() -> Bool {
        swiftState.composerCoordinator.closeComposer()
    }

    @objc func updateAutoComposerFrame() {
        swiftState.composerCoordinator.updateAutoComposerFrame()
    }

    @objc func userInitiatedShowFindPanel() {
        swiftState.findCoordinator.userInitiatedShowFindPanel()
    }

    // Wave 37 Batch 3 computed readonly properties
    @objc var effectiveUnprocessedBackgroundColor: NSColor? {
        if let color = textview?.colorForMargins {
            return color
        }
        return screen.colorMap.color(forKey: kColorMapBackground)
    }

    @objc var effectiveProcessedBackgroundColor: NSColor? {
        guard let unprocessed = effectiveUnprocessedBackgroundColor else {
            return nil
        }
        return screen.colorMap.processedBackgroundColor(forBackgroundColor: unprocessed)
    }

    @objc var processedBackgroundColor: NSColor? {
        let unprocessed = screen.colorMap.color(forKey: kColorMapBackground)
        return screen.colorMap.processedBackgroundColor(forBackgroundColor: unprocessed)
    }

    @objc var effectiveBlend: CGFloat {
        swiftState.displayCoordinator.effectiveBlend()
    }

    @objc var desiredBlend: CGFloat {
        CGFloat(iTermProfilePreferences.float(forKey: KEY_BLEND, inProfile: profile ?? [:]))
    }

    @objc var shouldShowTabGraphic: Bool {
        swiftState.focusAndGraphicCoordinator.shouldShowTabGraphic()
    }

    @objc var tabGraphic: NSImage? {
        swiftState.focusAndGraphicCoordinator.tabGraphic()
    }

    @objc var shouldShowAutoComposer: Bool {
        swiftState.viewBridgeCoordinator.shouldShowAutoComposer()
    }

    @objc var alertOnMarksinOffscreenSessions: Bool {
        swiftState.alertCoordinator.alertOnMarksInOffscreenSessions
    }

    @objc var isProcessing: Bool {
        swiftState.activityAndCadenceCoordinator.isProcessing(lastOutput: lastOutputIgnoringOutputAfterResizingValue)
    }

    @objc var isIdle: Bool {
        swiftState.activityAndCadenceCoordinator.isIdle(lastOutput: lastOutputIgnoringOutputAfterResizingValue)
    }

    @objc var canProduceMetalFramecap: Bool {
        swiftState.metalCoordinator.canProduceMetalFramecap()
    }

    @objc var idleForMetal: Bool {
        swiftState.metalCoordinator.idleForMetal()
    }

    @objc var dragImage: NSImage? {
        guard let snap = snapshot() else { return nil }
        return PTYSessionDisplayCoordinator.dragImage(from: snap)
    }

    @objc var timeSinceScreenContentsLastChanged: TimeInterval {
        swiftState.activityAndCadenceCoordinator.timeSinceLastScreenContentsChange()
    }

    @objc var screenContentsLastChangedAt: TimeInterval {
        swiftState.activityAndCadenceCoordinator.lastScreenContentsChangeTime
    }

    @objc var cursorTypeOverride: NSNumber? {
        get { swiftState.terminalCursor.typeOverride }
        set {
            swiftState.terminalCursor.typeOverride = newValue
            textview?.setCursorType(cursorType())
        }
    }

    @objc var filter: String? {
        get { swiftState.findCoordinator.currentFilter }
        set { swiftState.findCoordinator.setFilter(newValue) }
    }

    @objc var asyncFilter: AsyncFilter? {
        swiftState.findCoordinator.asyncFilter
    }

    @objc var useMetal: Bool {
        get { swiftState.metalCoordinator.useMetal }
        set { swiftState.metalCoordinator.useMetal = newValue }
    }

    @objc var tmuxPane: Int32 {
        (genericScope.value(forVariableName: iTermVariableKeySessionTmuxWindowPane) as? NSNumber)?.int32Value ?? 0
    }

    @objc(setTmuxPane:)
    func setTmuxPane(_ windowPane: Int32) {
        genericScope.setValue(NSNumber(value: windowPane), forVariableNamed: iTermVariableKeySessionTmuxWindowPane)
        setTmuxModeValue(TMUX_CLIENT)
        shell.registerTmuxTask()
    }

    @objc var transparency: Float {
        get { Float(textview?.transparency ?? 0) }
        set { swiftState.displayCoordinator.setTransparency(newValue) }
    }

    @objc var useBoldFont: Bool {
        get { textview?.useBoldFont ?? false }
        set { textview?.useBoldFont = newValue }
    }

    @objc var thinStrokes: iTermThinStrokesSetting {
        get { textview?.thinStrokes ?? .never }
        set { textview?.thinStrokes = newValue }
    }

    @objc var asciiLigatures: Bool {
        get { textview?.asciiLigatures ?? false }
        set { textview?.asciiLigatures = newValue }
    }

    @objc var nonAsciiLigatures: Bool {
        get { textview?.nonAsciiLigatures ?? false }
        set { textview?.nonAsciiLigatures = newValue }
    }

    @objc var useItalicFont: Bool {
        get { textview?.useItalicFont ?? false }
        set { textview?.useItalicFont = newValue }
    }
}
