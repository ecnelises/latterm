//
//  TerminalWindowSizeHelper.swift
//  iTerm2
//
//  Created by George Nachman on 7/28/25.
//

@objc(iTermTerminalWindowSizeHelper)
@MainActor
class TerminalWindowSizeHelper: NSObject {
    enum Measurement: CustomDebugStringConvertible {
        var debugDescription: String {
            switch self {
            case .cells(let n): return "\(n) cells"
            case .screenPercentage(let p): return "\(p)%"
            }
        }
        case cells(Int32)
        case screenPercentage(Double)  // 0…100

        var isValid: Bool {
            switch self {
            case .cells(-1): false
            case let .screenPercentage(x) where x < 0: false
            case .cells, .screenPercentage: true
            }
        }
    }
    // For top/left/bottom of screen windows, this is the desired size.
    // nil means "no preference" (use profile defaults or fallback).
    private var desiredRows: Measurement?
    private var desiredColumns: Measurement?

    struct SessionSize {
        var gridSize: VT100GridSize
        var pointSize: NSSize
        var desiredSize: (rows: Measurement, columns: Measurement)
    }

    typealias Profile = [AnyHashable: Any]
}

extension iTermWindowType {
    var percentageEligible: Bool {
        switch self {
        case .WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_BOTTOM_PERCENTAGE,
                .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE,
                .WINDOW_TYPE_NORMAL, .WINDOW_TYPE_NO_TITLE_BAR,
                .WINDOW_TYPE_COMPACT, .WINDOW_TYPE_CENTERED:
            true
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
                .WINDOW_TYPE_LION_FULL_SCREEN, .WINDOW_TYPE_BOTTOM_CELLS, .WINDOW_TYPE_TOP_CELLS,
                .WINDOW_TYPE_LEFT_CELLS, .WINDOW_TYPE_RIGHT_CELLS,
                .WINDOW_TYPE_ACCESSORY, .WINDOW_TYPE_MAXIMIZED,
                .WINDOW_TYPE_COMPACT_MAXIMIZED:
            false
        @unknown default:
            it_fatalError()
        }
    }
}

// API
@objc
@MainActor
extension TerminalWindowSizeHelper {
    override var description: String {
        standardDescription(
            with: ["desiredGridSize=\(desiredColumns.debugDescriptionOrNil) x \(desiredRows.debugDescriptionOrNil)"])
    }

    @objc(willLoadArrangement:)
    func willLoad(arrangement: [AnyHashable: Any]) {
        if let rows = arrangement[TERMINAL_ARRANGEMENT_DESIRED_ROWS] as? Int32, rows >= 0 {
            desiredRows = .cells(rows)
        } else if let percentage = arrangement[TERMINAL_ARRANGEMENT_DESIRED_SCREEN_HEIGHT_PERCENTAGE] as? Double {
            desiredRows = .screenPercentage(percentage)
        } else {
            desiredRows = nil
        }

        if let columns = arrangement[TERMINAL_ARRANGEMENT_DESIRED_COLUMNS] as? Int32, columns >= 0 {
            desiredColumns = .cells(columns)
        } else if let percentage = arrangement[TERMINAL_ARRANGEMENT_DESIRED_SCREEN_WIDTH_PERCENTAGE] as? Double {
            desiredColumns = .screenPercentage(percentage)
        } else {
            desiredColumns = nil
        }
    }

    @objc(populateInArrangement:)
    func populate(in arrangement: iTermEncoderAdapter) {
        switch desiredRows {
        case .none:
            arrangement.setObject(
                -1,
                forKey: TERMINAL_ARRANGEMENT_DESIRED_ROWS)
        case .cells(let cells):
            arrangement.setObject(
                cells,
                forKey: TERMINAL_ARRANGEMENT_DESIRED_ROWS)
        case .screenPercentage(let percentage):
            arrangement.setObject(
                percentage,
                forKey: TERMINAL_ARRANGEMENT_DESIRED_SCREEN_HEIGHT_PERCENTAGE)
        }
        switch desiredColumns {
        case .none:
            arrangement.setObject(
                -1,
                 forKey: TERMINAL_ARRANGEMENT_DESIRED_COLUMNS)
        case .cells(let cells):
            arrangement.setObject(
                cells,
                forKey: TERMINAL_ARRANGEMENT_DESIRED_COLUMNS)
        case .screenPercentage(let percentage):
            arrangement.setObject(
                percentage,
                forKey: TERMINAL_ARRANGEMENT_DESIRED_SCREEN_WIDTH_PERCENTAGE)
        }
    }

    @objc(widthForScreenVisibleSize:charWidth:decorationWidth:fallback:)
    func width(screenVisibleSize: NSSize,
               charWidth: CGFloat,
               decorationWidth: CGFloat,
               fallback: CGFloat) -> CGFloat {
        let hmargin = Double(iTermPreferences.sideMargins())
        let desiredPoints = switch desiredColumns {
        case .none:
            fallback
        case .cells(let cells):
            ceil(charWidth * CGFloat(cells)) + decorationWidth + 2.0 * hmargin
        case .screenPercentage(let percentage):
            screenVisibleSize.width * percentage / 100.0
        }
        return min(screenVisibleSize.width, desiredPoints)
    }


    @objc(heightForScreenVisibleSize:lineHeight:decorationHeight:fallback:)
    func height(screenVisibleSize: NSSize,
                lineHeight: CGFloat,
                decorationHeight: CGFloat,
                fallback: CGFloat) -> CGFloat {
        let vmargin = Double(iTermPreferences.topBottomMargins())
        let desiredPoints = switch desiredRows {
        case .none:
            fallback
        case .cells(let cells):
            ceil(lineHeight * CGFloat(cells)) + decorationHeight + 2.0 * vmargin
        case .screenPercentage(let percentage):
            screenVisibleSize.height * percentage / 100.0
        }
        return min(screenVisibleSize.height, desiredPoints)
    }

    @objc(didEndLiveResizeVerticallyConstrained:)
    func didEndLiveResize(verticallyConstrained: Bool) {
        if verticallyConstrained {
            desiredRows = nil
        } else {
            desiredColumns = nil
        }
    }

    @nonobjc
    static func measurements(profile: Profile?) -> (rows: Measurement, columns: Measurement) {
        let windowTypeRawValue = iTermProfilePreferences.int(forKey: KEY_WINDOW_TYPE,
                                                             inProfile: profile ?? [:])
        let columnCells = iTermProfilePreferences.int(forKey: KEY_COLUMNS,
                                                       inProfile: profile ?? [:])
        let rowCells = iTermProfilePreferences.int(forKey: KEY_ROWS,
                                                    inProfile: profile ?? [:])
        let windowType = iTermWindowType(rawValue: windowTypeRawValue)
        guard windowType?.percentageEligible == true else {
            return (rows: .cells(rowCells), columns: .cells(columnCells))
        }
        let columns: Measurement = {
            if let widthPercentage = profile?[KEY_WIDTH_PERCENTAGE] as? Double {
                if widthPercentage < 0 {
                    return .cells(columnCells)
                }
                return .screenPercentage(widthPercentage)
            }
            if windowType == .WINDOW_TYPE_TOP_PERCENTAGE ||
                windowType == .WINDOW_TYPE_BOTTOM_PERCENTAGE {
                // Migration path for profiles predating the percentage feature. They should span
                // their attached edge.
                return .screenPercentage(100.0)
            }
            return .cells(columnCells)
        }()
        let rows: Measurement = {
            if let heightPercentage = profile?[KEY_HEIGHT_PERCENTAGE] as? Double {
                if heightPercentage < 0 {
                    return .cells(rowCells)
                }
                return .screenPercentage(heightPercentage)
            }
            if windowType == .WINDOW_TYPE_LEFT_PERCENTAGE ||
                windowType == .WINDOW_TYPE_RIGHT_PERCENTAGE {
                // Migration path for profiles predating the percentage feature. They should span
                // their attached edge.
                return .screenPercentage(100.0)
            }
            return .cells(rowCells)
        }()
        return (rows: rows,
                columns: columns)
    }

    @nonobjc
    private static func measurementToCells(measurement: Measurement,
                                           cellSize: CGFloat,
                                           screenSize: CGFloat) -> Int32 {
        DLog("Convert \(measurement) with cellSize \(cellSize) and screenSize \(screenSize)")
        switch measurement {
        case .screenPercentage(let percentage):
            return Int32(clamping: round(screenSize * percentage / (100 * max(1.0, cellSize))))
        case .cells(let count):
            return count
        }
    }

    static func preferredGridSize(cellSize: NSSize,
                                  profile: Profile?,
                                  screenSize: NSSize) -> VT100GridSize {
        let (rows, columns) = measurements(profile: profile)
        return VT100GridSize(width: measurementToCells(measurement: columns,
                                                       cellSize: cellSize.width,
                                                       screenSize: screenSize.width),
                             height: measurementToCells(measurement: rows,
                                                        cellSize: cellSize.height,
                                                        screenSize: screenSize.height)).safe
    }

    @objc(preferredSizeForCellSize:decorationSize:profile:screenSize:)
    func preferredSize(cellSize: NSSize,
                       decorationSize: NSSize,
                       profile: Profile?,
                       screenSize: NSSize) -> NSSize {
        let sessionSize = Self.preferredGridSize(cellSize: cellSize,
                                                 profile: profile,
                                                 screenSize: screenSize)
        let hmargin = Double(iTermPreferences.sideMargins())
        let vmargin = Double(iTermPreferences.topBottomMargins())

        return NSSize(
            width: hmargin * 2.0 + ceil(CGFloat(sessionSize.width) * cellSize.width) + decorationSize.width,
            height: vmargin * 2.0 + CGFloat(sessionSize.height) * cellSize.height + decorationSize.height)
    }

    @objc
    func fullScreenWindowFrameShouldBeShiftedDownBelowMenuBar(onScreen screen: NSScreen?,
                                                              forWindow window: NSWindow?) -> Bool {
        let wantToHideMenuBar = iTermPreferences.bool(forKey: kPreferenceKeyHideMenuBarInFullscreen)
        let canHideMenuBar = !iTermApplication.shared().isUIElement
        let menuBarIsHidden = !iTermMenuBarObserver.sharedInstance().menuBarVisible(on: screen)
        let canOverlapMenuBar = window is iTermPanel

        RLog("Checking if the fullscreen window frame should be shifted down below the menu bar. wantToHideMenuBar=\(wantToHideMenuBar), canHideMenuBar=\(canHideMenuBar), menuIsHidden=\(menuBarIsHidden), canOverlapMenuBar=\(canOverlapMenuBar)")
        if wantToHideMenuBar && canHideMenuBar {
            DLog("Nope");
            return false
        }
        if menuBarIsHidden {
            DLog("Nope")
            return false
        }
        if (canOverlapMenuBar && wantToHideMenuBar) {
            DLog("Nope")
            return false
        }

        DLog("Yep")
        return true
    }

    @objc
    func traditionalFullScreenFrame(forScreen screen: NSScreen?, forWindow window: NSWindow?) -> NSRect {
        let menuBarIsVisible = fullScreenWindowFrameShouldBeShiftedDownBelowMenuBar(
            onScreen: screen,
            forWindow: window)
        if menuBarIsVisible {
            DLog("Subtract menu bar from frame")
            return screen?.frameExceptMenuBar() ?? NSRect.zero
        } else {
            DLog("Do not subtract menu bar from frame")
            return screen?.frame ?? NSRect.zero
        }

    }
}

// Swift-only API
@MainActor
extension TerminalWindowSizeHelper {
    func sessionSize(profile: Profile,
                     existingViewSize: NSSize?,
                     desiredPointSize: NSSize?,
                     hasScrollbar: Bool,
                     scrollerStyle: NSScroller.Style,
                     rightExtra: CGFloat,
                     screenSize: NSSize) -> SessionSize {
        let forNewWindow = (existingViewSize == nil)
        let cellSize = Self.cellSize(profile: profile)
        var gridSize = gridSizeFromState(andProfile: profile,
                                         screenSize: screenSize,
                                         cellSize: cellSize,
                                         forNewWindow: forNewWindow)
        if desiredPointSize == nil, let existingViewSize {
            let contentSize = existingViewSize
            gridSize = Self.gridSize(forContentSize: contentSize,
                                     profile: profile)
        }
        if desiredPointSize == nil, let existingViewSize {
            gridSize = Self.gridSize(forContentSize: existingViewSize,
                                     cellSize: cellSize)
        }
        let sessionSize: NSSize
        if let desiredPointSize {
            sessionSize = desiredPointSize
            let contentSize = Self.scrollViewContentSize(frameSize: desiredPointSize,
                                                         hasScrollbar: hasScrollbar,
                                                         scrollerStyle: scrollerStyle,
                                                         rightExtra: rightExtra)
            gridSize = Self.gridSize(forContentSize: contentSize, cellSize: cellSize)
        } else {
            sessionSize = Self.sessionSize(gridSize: gridSize, cellSize: cellSize)
        }
        return SessionSize(gridSize: gridSize,
                           pointSize: sessionSize,
                           desiredSize: Self.measurements(profile: profile))
    }

    func updateDesiredSize(_ measurements: (rows: Measurement, columns: Measurement)) {
        if desiredRows == nil {
            desiredRows = measurements.rows
        }
        if desiredColumns == nil {
            desiredColumns = measurements.columns
        }
    }
}

// Private methods
@MainActor
private extension TerminalWindowSizeHelper {
    static func sessionSize(gridSize: VT100GridSize,
                            cellSize: NSSize) -> NSSize {
        let hmargin = Double(iTermPreferences.sideMargins())
        let vmargin = Double(iTermPreferences.topBottomMargins())
        return NSSize(
            width: ceil(CGFloat(gridSize.width) * cellSize.width) + hmargin * 2,
            height: CGFloat(gridSize.height) * cellSize.height + vmargin * 2)
    }

    static func scrollViewContentSize(frameSize: NSSize,
                                      hasScrollbar: Bool,
                                      scrollerStyle: NSScroller.Style,
                                      rightExtra: CGFloat) -> NSSize {
        return PTYScrollView.contentSize(forFrameSize: frameSize,
                                         horizontalScrollerClass: nil,
                                         verticalScrollerClass: hasScrollbar ? PTYScroller.self : nil,
                                         borderType: .noBorder,
                                         controlSize: .regular,
                                         scrollerStyle: scrollerStyle,
                                         rightExtra: rightExtra)
    }

    func gridSizeFromState(andProfile profile: Profile,
                           screenSize: NSSize,
                           cellSize: NSSize,
                           forNewWindow: Bool) -> VT100GridSize {
        var result = Self.preferredGridSize(cellSize: cellSize,
                                            profile: profile,
                                            screenSize: screenSize)
        if forNewWindow, let desiredRows, let desiredColumns {
            result = switch (desiredRows, desiredColumns) {
            case (.cells(let rows), .cells(let columns)):
                VT100GridSize(width: columns, height: rows).safe

            case (.screenPercentage(let heightPercentage), .screenPercentage(let widthPercentage)):
                VT100GridSize(
                    width: Int32(clamping: round(
                        screenSize.width * (widthPercentage / 100.0) / max(1.0, cellSize.width))),
                    height: Int32(clamping: round(
                        screenSize.height * (heightPercentage / 100.0) / max(1.0, cellSize.height)))).safe
            case (.cells(let rows), .screenPercentage(let widthPercentage)):
                VT100GridSize(
                    width: Int32(clamping: round(
                        screenSize.width * (widthPercentage / 100.0) / max(1.0, cellSize.width))),
                    height: rows).safe
            case (.screenPercentage(let heightPercentage), .cells(let columns)):
                VT100GridSize(
                    width: columns,
                    height: Int32(clamping: round(
                        screenSize.height * (heightPercentage / 100.0) / max(1.0, cellSize.height)))).safe
            }
            self.desiredRows = nil
            self.desiredColumns = nil
        }
        return result
    }

    static func cellSize(profile: Profile) -> NSSize {
        return PTYTextView.charSize(
            for: font(profile: profile),
            horizontalSpacing: iTermProfilePreferences.double(forKey: KEY_HORIZONTAL_SPACING, inProfile: profile),
            verticalSpacing: iTermProfilePreferences.double(forKey: KEY_VERTICAL_SPACING, inProfile: profile))
    }

    static func font(profile: Profile) -> NSFont {
        return ITAddressBookMgr.font(withDesc: iTermProfilePreferences.string(forKey: KEY_NORMAL_FONT,
                                                                              inProfile: profile),
                                     ligaturesEnabled: iTermProfilePreferences.bool(forKey: KEY_ASCII_LIGATURES,
                                                                                    inProfile: profile))
    }

    static func gridSize(forContentSize contentSize: NSSize,
                         profile: Profile) -> VT100GridSize {
        let cellSize = self.cellSize(profile: profile)
        return gridSize(forContentSize: contentSize, cellSize: cellSize)
    }

}

// Internal for testing.
@MainActor
extension TerminalWindowSizeHelper {
    @objc(minimumPaneSizeForProfile:scale:)
    static func minimumPaneSize(profile: Profile, scale: CGFloat) -> NSSize {
        let horizontal = iTermProfilePreferences.double(forKey: KEY_HORIZONTAL_SPACING, inProfile: profile)
        let vertical = iTermProfilePreferences.double(forKey: KEY_VERTICAL_SPACING, inProfile: profile)
        func measure(_ fontKey: String, _ ligaturesKey: String) -> NSSize {
            let font = ITAddressBookMgr.font(withDesc: profile[fontKey] as? String,
                                             ligaturesEnabled: iTermProfilePreferences.bool(forKey: ligaturesKey, inProfile: profile))
            return PTYTextView.charSize(for: font, horizontalSpacing: horizontal, verticalSpacing: vertical, scale: scale)
        }
        let ascii = measure(KEY_NORMAL_FONT, KEY_ASCII_LIGATURES)
        let nonASCII = measure(KEY_NON_ASCII_FONT, KEY_NON_ASCII_LIGATURES)
        return minimumPaneSize(cell: NSSize(width: max(ascii.width, nonASCII.width),
                                            height: max(ascii.height, nonASCII.height)))
    }

    // Match the split preflight to the minimum used by a live tab. Round once
    // after multiplying so fractional character advances survive on Retina.
    @objc(minimumPaneSizeForCell:)
    static func minimumPaneSize(cell: NSSize) -> NSSize {
        NSSize(width: ceil(cell.width * CGFloat(kVT100ScreenMinColumns)) + 2 * CGFloat(iTermPreferences.sideMargins()),
               height: cell.height * CGFloat(kVT100ScreenMinRows) + 2 * CGFloat(iTermPreferences.topBottomMargins()))
    }

    static func gridSize(forContentSize contentSize: NSSize,
                         cellSize: NSSize) -> VT100GridSize {
        let hmargin = Double(iTermPreferences.sideMargins())
        let vmargin = Double(iTermPreferences.topBottomMargins())
        // A cell is at least one point, as in the other sizing paths: a font that measures as zero
        // would otherwise give Int32.max columns. A session has at least one row and column.
        return VT100GridSize(
            width: max(1, Int32(clamping: (contentSize.width - hmargin * 2.0) / max(1.0, cellSize.width))),
            height: max(1, Int32(clamping: (contentSize.height - vmargin * 2.0) / max(1.0, cellSize.height))))
    }
}

extension VT100GridSize {
    var safe: VT100GridSize {
        var temp = self
        temp.width = max(1, min(Int32(iTermMaxInitialSessionSize), temp.width))
        temp.height = max(1, min(Int32(iTermMaxInitialSessionSize), temp.height))
        return temp
    }
}

@objc final class TerminalWindowFrameProposal: NSObject {
    @objc let ok: Bool
    @objc let frame: NSRect
    @objc let mustResizeTabs: Bool

    init(ok: Bool, frame: NSRect, mustResizeTabs: Bool) {
        self.ok = ok
        self.frame = frame
        self.mustResizeTabs = mustResizeTabs
        super.init()
    }
}

extension TerminalWindowSizeHelper {
    @objc(largestTabSizeInTabs:exclusion:)
    static func largestTabSize(in tabs: [PTYTab], exclusion: Int) -> NSSize {
        var maxTabSize = NSSize.zero
        for tab in tabs {
            switch exclusion {
            case 1:
                if tab.isTmuxTab { continue }
            case 2:
                if !tab.isTmuxTab { continue }
            default:
                break
            }
            let natural = tab.currentSize()
            maxTabSize.width = max(maxTabSize.width, natural.width)
            maxTabSize.height = max(maxTabSize.height, natural.height)

            let minimum = tab.minSize()
            maxTabSize.width = max(maxTabSize.width, minimum.width)
            maxTabSize.height = max(maxTabSize.height, minimum.height)
        }
        return maxTabSize
    }

    @objc(proposedWindowFrameForTabSize:decorationSize:preferredHeight:currentFrame:showToolbelt:toolbeltWidth:maxFrameSize:)
    static func proposedWindowFrame(tabSize: NSSize,
                                    decorationSize: NSSize,
                                    preferredHeight: NSNumber?,
                                    currentFrame: NSRect,
                                    showToolbelt: Bool,
                                    toolbeltWidth: CGFloat,
                                    maxFrameSize: NSSize) -> TerminalWindowFrameProposal {
        var winSize = NSSize(width: tabSize.width + decorationSize.width,
                             height: tabSize.height + decorationSize.height)
        if let preferredHeight, preferredHeight.doubleValue > winSize.height {
            winSize.height = preferredHeight.doubleValue
        }
        if showToolbelt {
            winSize.width += floor(toolbeltWidth)
        }
        guard maxFrameSize.width > 0 && maxFrameSize.height > 0 else {
            return TerminalWindowFrameProposal(ok: false, frame: currentFrame, mustResizeTabs: false)
        }
        let mustResizeTabs = winSize.width > maxFrameSize.width || winSize.height > maxFrameSize.height
        winSize.width = min(winSize.width, maxFrameSize.width)
        winSize.height = min(winSize.height, maxFrameSize.height)
        var frame = currentFrame
        let heightChange = winSize.height - currentFrame.size.height
        frame.size = winSize
        frame.origin.y -= heightChange
        return TerminalWindowFrameProposal(ok: true, frame: frame, mustResizeTabs: mustResizeTabs)
    }

    @objc(shouldLazyFitWindowFromCurrentSize:proposedSize:cellSize:)
    static func shouldLazyFitWindow(from currentSize: NSSize, proposedSize: NSSize, cellSize: NSSize) -> Bool {
        let dw = proposedSize.width - currentSize.width
        let dh = proposedSize.height - currentSize.height
        return (dw > 0 || -dw > cellSize.width) || (dh > 0 || -dh > cellSize.height)
    }

    @objc(firstTmuxTabCellSizeInTabs:)
    static func firstTmuxTabCellSize(in tabs: [PTYTab]) -> NSSize {
        for tab in tabs where tab.isTmuxTab {
            let profile = tab.tmuxController()?.profile(forWindow: tab.tmuxWindow()) ?? [:]
            return PTYTab.cellSize(forBookmark: profile)
        }
        return .zero
    }
}

// MARK: - Live Resize Snapping, Zoom & Clamping

@MainActor
extension TerminalWindowSizeHelper {
    struct ResizeSnapInputs {
        var proposedFrameSize: NSSize
        var currentWindowSize: NSSize
        var senderSize: NSSize
        var isOwnWindow: Bool
        var windowType: iTermWindowType
        var modifierFlags: NSEvent.ModifierFlags
        var disableSnap: Bool
        var accessibilityResizing: Bool
        var charSize: NSSize
        var horizontalMargins: CGFloat
        var verticalMargins: CGFloat
        var decorationSize: NSSize
        var internalDecorationSize: NSSize
        var minTabSize: NSSize
        var screenVisibleSize: NSSize
    }

    static func snapPolicy(
        windowType: iTermWindowType,
        proposedFrameSize: NSSize,
        currentWindowSize: NSSize,
        isOwnWindow: Bool,
        modifierFlags: NSEvent.ModifierFlags,
        disableSnap: Bool,
        accessibilityResizing: Bool,
        charSize: NSSize
    ) -> (snapWidth: Bool, snapHeight: Bool) {
        let mask: NSEvent.ModifierFlags = [.control, .option, .command, .shift]
        let controlOnly = modifierFlags.intersection(mask) == .control
        var snapWidth = !controlOnly
        var snapHeight = !controlOnly

        if !isOwnWindow || disableSnap || accessibilityResizing {
            snapWidth = false
            snapHeight = false
        }

        if (windowType == .WINDOW_TYPE_RIGHT_PERCENTAGE || windowType == .WINDOW_TYPE_LEFT_PERCENTAGE),
           proposedFrameSize.height == currentWindowSize.height {
            snapHeight = false
        }
        if (windowType == .WINDOW_TYPE_TOP_PERCENTAGE || windowType == .WINDOW_TYPE_BOTTOM_PERCENTAGE),
           proposedFrameSize.width == currentWindowSize.width {
            snapWidth = false
        }

        if charSize.width <= 0 {
            snapWidth = false
        }
        if charSize.height <= 0 {
            snapHeight = false
        }

        return (snapWidth, snapHeight)
    }

    static func snappedWindowSize(
        inputs: ResizeSnapInputs,
        contentSizeForTabSize: (NSSize) -> NSSize,
        tabSizeForContentSize: (NSSize) -> NSSize
    ) -> NSSize {
        let (snapWidth, snapHeight) = snapPolicy(
            windowType: inputs.windowType,
            proposedFrameSize: inputs.proposedFrameSize,
            currentWindowSize: inputs.currentWindowSize,
            isOwnWindow: inputs.isOwnWindow,
            modifierFlags: inputs.modifierFlags,
            disableSnap: inputs.disableSnap,
            accessibilityResizing: inputs.accessibilityResizing,
            charSize: inputs.charSize
        )

        var tabSize = NSSize(
            width: inputs.proposedFrameSize.width - inputs.decorationSize.width - inputs.internalDecorationSize.width,
            height: inputs.proposedFrameSize.height - inputs.decorationSize.height - inputs.internalDecorationSize.height
        )
        var contentSize = contentSizeForTabSize(tabSize)

        if snapWidth {
            let cols = trunc((contentSize.width - inputs.horizontalMargins) / inputs.charSize.width)
            contentSize.width = ceil(cols * inputs.charSize.width) + inputs.horizontalMargins
        }
        if snapHeight {
            let rows = trunc((contentSize.height - inputs.verticalMargins) / inputs.charSize.height)
            contentSize.height = rows * inputs.charSize.height + inputs.verticalMargins
        }

        tabSize = tabSizeForContentSize(contentSize)
        tabSize.width = max(tabSize.width, inputs.minTabSize.width)
        tabSize.height = max(tabSize.height, inputs.minTabSize.height)

        var result = NSSize(
            width: tabSize.width + inputs.decorationSize.width + inputs.internalDecorationSize.width,
            height: tabSize.height + inputs.decorationSize.height + inputs.internalDecorationSize.height
        )

        if snapWidth {
            let deltaX = floor(abs(inputs.senderSize.width - result.width))
            if deltaX < floor(inputs.charSize.width / 2) {
                result.width = inputs.senderSize.width
            }
        }
        if snapHeight {
            let deltaY = floor(abs(inputs.senderSize.height - result.height))
            if deltaY < floor(inputs.charSize.height / 2) {
                result.height = inputs.senderSize.height
            }
        }

        if snapWidth &&
            result.width + inputs.charSize.width > inputs.screenVisibleSize.width &&
            result.width < inputs.screenVisibleSize.width {
            let snappedMargin = inputs.screenVisibleSize.width - result.width
            let desiredMargin = inputs.screenVisibleSize.width - inputs.proposedFrameSize.width
            if desiredMargin <= ceil(snappedMargin / 2.0) {
                result.width = inputs.screenVisibleSize.width
            }
        }
        if snapHeight &&
            result.height + inputs.charSize.height > inputs.screenVisibleSize.height &&
            result.height < inputs.screenVisibleSize.height {
            let snappedMargin = inputs.screenVisibleSize.height - result.height
            let desiredMargin = inputs.screenVisibleSize.height - inputs.proposedFrameSize.height
            if desiredMargin <= ceil(snappedMargin / 2.0) {
                result.height = inputs.screenVisibleSize.height
            }
        }

        return result
    }

    @objc(snappedWindowSizeForProposedSize:currentWindowSize:senderSize:isOwnWindow:windowType:modifierFlags:accessibilityResizing:charSize:decorationSize:internalDecorationSize:hasScrollbar:scrollerStyle:rightExtra:tabs:screenVisibleSize:)
    static func snappedWindowSize(
        proposedSize: NSSize,
        currentWindowSize: NSSize,
        senderSize: NSSize,
        isOwnWindow: Bool,
        windowType: iTermWindowType,
        modifierFlags: NSEvent.ModifierFlags,
        accessibilityResizing: Bool,
        charSize: NSSize,
        decorationSize: NSSize,
        internalDecorationSize: NSSize,
        hasScrollbar: Bool,
        scrollerStyle: NSScroller.Style,
        rightExtra: CGFloat,
        tabs: [PTYTab],
        screenVisibleSize: NSSize
    ) -> NSSize {
        var minTabSize = NSSize.zero
        for tab in tabs {
            let tabMin = tab.minSize()
            minTabSize.width = max(minTabSize.width, tabMin.width)
            minTabSize.height = max(minTabSize.height, tabMin.height)
        }
        let inputs = ResizeSnapInputs(
            proposedFrameSize: proposedSize,
            currentWindowSize: currentWindowSize,
            senderSize: senderSize,
            isOwnWindow: isOwnWindow,
            windowType: windowType,
            modifierFlags: modifierFlags,
            disableSnap: iTermAdvancedSettingsModel.disableWindowSizeSnap(),
            accessibilityResizing: accessibilityResizing,
            charSize: charSize,
            horizontalMargins: CGFloat(iTermPreferences.sideMargins() * 2),
            verticalMargins: CGFloat(iTermPreferences.topBottomMargins() * 2),
            decorationSize: decorationSize,
            internalDecorationSize: internalDecorationSize,
            minTabSize: minTabSize,
            screenVisibleSize: screenVisibleSize
        )
        let scrollerClass: AnyClass? = hasScrollbar ? PTYScroller.self : nil
        return snappedWindowSize(
            inputs: inputs,
            contentSizeForTabSize: { tabSize in
                PTYScrollView.contentSize(
                    forFrameSize: tabSize,
                    horizontalScrollerClass: nil,
                    verticalScrollerClass: scrollerClass,
                    borderType: .noBorder,
                    controlSize: .regular,
                    scrollerStyle: scrollerStyle,
                    rightExtra: rightExtra
                )
            },
            tabSizeForContentSize: { contentSize in
                PTYScrollView.frameSize(
                    forContentSize: contentSize,
                    horizontalScrollerClass: nil,
                    verticalScrollerClass: scrollerClass,
                    borderType: .noBorder,
                    controlSize: .regular,
                    scrollerStyle: scrollerStyle,
                    rightExtra: rightExtra
                )
            }
        )
    }

    @objc(standardFrameForCurrentFrame:defaultFrame:inLionFullScreen:maximizeVerticallyPreference:isKeyDownEvent:shiftPressed:)
    static func standardFrame(
        currentFrame: NSRect,
        defaultFrame: NSRect,
        inLionFullScreen: Bool,
        maximizeVerticallyPreference: Bool,
        isKeyDownEvent: Bool,
        shiftPressed: Bool
    ) -> NSRect {
        let verticalOnly: Bool
        if inLionFullScreen {
            verticalOnly = false
        } else if isKeyDownEvent {
            verticalOnly = maximizeVerticallyPreference
        } else {
            verticalOnly = maximizeVerticallyPreference != shiftPressed
        }

        if verticalOnly {
            return NSRect(
                x: currentFrame.origin.x,
                y: defaultFrame.origin.y,
                width: currentFrame.size.width,
                height: defaultFrame.size.height
            )
        }
        return defaultFrame
    }

    @objc(updatedPercentageAfterLiveResizeForWindowType:currentPercentage:frameSize:edgeSpanningScreenSize:isMovingScreen:)
    func updatedPercentageAfterLiveResize(
        windowType: iTermWindowType,
        currentPercentage: iTermPercentage,
        frameSize: NSSize,
        edgeSpanningScreenSize: NSSize,
        isMovingScreen: Bool
    ) -> iTermPercentage {
        var percentage = currentPercentage
        switch windowType {
        case .WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_BOTTOM_PERCENTAGE:
            if !isMovingScreen {
                if edgeSpanningScreenSize.width > 0 {
                    percentage.width = 100 * frameSize.width / edgeSpanningScreenSize.width
                }
                if percentage.height >= 0 && edgeSpanningScreenSize.height > 0 {
                    percentage.height = 100 * frameSize.height / edgeSpanningScreenSize.height
                }
            }
            didEndLiveResize(verticallyConstrained: true)

        case .WINDOW_TYPE_TOP_CELLS, .WINDOW_TYPE_BOTTOM_CELLS:
            didEndLiveResize(verticallyConstrained: true)

        case .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE:
            if !isMovingScreen {
                if percentage.width >= 0 && edgeSpanningScreenSize.width > 0 {
                    percentage.width = 100 * frameSize.width / edgeSpanningScreenSize.width
                }
                if edgeSpanningScreenSize.height > 0 {
                    percentage.height = 100 * frameSize.height / edgeSpanningScreenSize.height
                }
            }
            didEndLiveResize(verticallyConstrained: false)

        case .WINDOW_TYPE_LEFT_CELLS, .WINDOW_TYPE_RIGHT_CELLS:
            didEndLiveResize(verticallyConstrained: false)

        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_CENTERED:
            break
        @unknown default:
            it_assert(false, "Unexpected window type \(windowType.rawValue)")
        }
        return percentage
    }

    @objc(clampedSessionGridSizeForRequestedRows:requestedColumns:currentRows:lineHeight:maxFrameSize:decorationSize:currentTabSize:)
    static func clampedSessionGridSize(
        requestedRows: Int32,
        requestedColumns: Int32,
        currentRows: Int32,
        lineHeight: CGFloat,
        maxFrameSize: NSSize,
        decorationSize: NSSize,
        currentTabSize: NSSize
    ) -> VT100GridSize {
        let width = max(Int32(20), requestedColumns)
        var height = max(Int32(2), requestedRows)
        if lineHeight > 0 {
            let maxTabHeight = maxFrameSize.height - decorationSize.height
            let maxGrowthHeight = maxTabHeight - currentTabSize.height
            let maxNewRows = Int32(clamping: Int(trunc(maxGrowthHeight / lineHeight)))
            let newRows = requestedRows - currentRows
            if newRows > maxNewRows {
                height -= (newRows - maxNewRows)
            }
        }
        return VT100GridSize(width: width, height: height)
    }

    @objc(tabBarVisibilityResizeDecisionWithWillShowTabBar:willHideTabBar:windowNeedsInitialSize:generallyPreserveWindowSize:preserveOnlyIfExcursion:wouldCauseExcursion:excursionPrevented:)
    static func tabBarVisibilityResizeDecision(
        willShowTabBar: Bool,
        willHideTabBar: Bool,
        windowNeedsInitialSize: Bool,
        generallyPreserveWindowSize: Bool,
        preserveOnlyIfExcursion: Bool,
        wouldCauseExcursion: Bool,
        excursionPrevented: Bool
    ) -> TabBarVisibilityResizeDecision {
        let preserveDueToShowing = generallyPreserveWindowSize && (!preserveOnlyIfExcursion || wouldCauseExcursion)
        let preserveDueToHiding = willHideTabBar && excursionPrevented
        let actuallyPreserve = preserveDueToHiding || preserveDueToShowing
        let shouldResizeWindow = windowNeedsInitialSize || !actuallyPreserve

        var nextExcursionPrevented = excursionPrevented
        if !shouldResizeWindow {
            if !windowNeedsInitialSize && wouldCauseExcursion && preserveDueToShowing && preserveOnlyIfExcursion {
                nextExcursionPrevented = true
            } else if preserveDueToHiding {
                nextExcursionPrevented = false
            }
        }
        return TabBarVisibilityResizeDecision(
            shouldResizeWindow: shouldResizeWindow,
            nextExcursionPrevented: nextExcursionPrevented
        )
    }

    @objc(wouldFrameCauseExcursion:currentFrame:screenVisibleFrame:)
    static func wouldFrameCauseExcursion(
        _ proposedFrame: NSRect,
        currentFrame: NSRect,
        screenVisibleFrame: NSRect
    ) -> Bool {
        if proposedFrame.origin.x.isNaN ||
            proposedFrame.origin.y.isNaN ||
            proposedFrame.size.width.isNaN ||
            proposedFrame.size.height.isNaN {
            return false
        }
        if !NSContainsRect(screenVisibleFrame, currentFrame) {
            return false
        }
        return !NSContainsRect(screenVisibleFrame, proposedFrame)
    }

    @objc(windowDecorationContentSizeWithTabBarFlashing:tabBarShouldBeVisible:tabPosition:tabBarVisibleInAccessory:tabBarHeight:usePreferredLeftTabBarWidth:leftTabBarPreferredWidth:leftTabBarWidth:drawWindowTitleInPlaceOfTabBar:titleBarTabBarHeight:divisionViewVisible:statusBarOutsideTabView:statusBarHeight:)
    static func windowDecorationContentSize(
        tabBarFlashing: Bool,
        tabBarShouldBeVisible: Bool,
        tabPosition: PSMTabPosition,
        tabBarVisibleInAccessory: Bool,
        tabBarHeight: CGFloat,
        usePreferredLeftTabBarWidth: Bool,
        leftTabBarPreferredWidth: CGFloat,
        leftTabBarWidth: CGFloat,
        drawWindowTitleInPlaceOfTabBar: Bool,
        titleBarTabBarHeight: CGFloat,
        divisionViewVisible: Bool,
        statusBarOutsideTabView: Bool,
        statusBarHeight: CGFloat
    ) -> NSSize {
        var decorationSize = NSSize.zero
        if !tabBarFlashing && tabBarShouldBeVisible {
            switch tabPosition {
            case .topTab, .bottomTab:
                if !tabBarVisibleInAccessory {
                    decorationSize.height += tabBarHeight
                }
            case .leftTab, .rightTab:
                decorationSize.width += usePreferredLeftTabBarWidth ? leftTabBarPreferredWidth : leftTabBarWidth
            @unknown default:
                break
            }
        } else if drawWindowTitleInPlaceOfTabBar {
            decorationSize.height += titleBarTabBarHeight
        }
        if divisionViewVisible {
            decorationSize.height += 1
        }
        if statusBarOutsideTabView {
            decorationSize.height += statusBarHeight
        }
        return decorationSize
    }

    // MARK: - Window Will Resize Decision (Wave 15)

    enum WindowWillResizeDecision: Equatable {
        case acceptProposed
        case blockWithSize(NSSize, recordResizeTime: Bool)
        case snap(recordResizeTime: Bool)
    }

    static func windowWillResizeDecision(
        currentWindowSize: NSSize,
        windowType: iTermWindowType,
        togglingLionFullScreen: Bool,
        lionFullScreen: Bool,
        hasScreen: Bool,
        isMovingScreen: Bool,
        resizingForTiling: Bool,
        sizeLocked: Bool,
        windowTypeSupportsSizeLock: Bool,
        hasCurrentTab: Bool,
        visibleFrameIgnoringHiddenDockSize: NSSize
    ) -> WindowWillResizeDecision {
        if togglingLionFullScreen || lionFullScreen || !hasScreen || isMovingScreen || resizingForTiling {
            return .acceptProposed
        }
        if windowType == .WINDOW_TYPE_MAXIMIZED || windowType == .WINDOW_TYPE_COMPACT_MAXIMIZED {
            return .blockWithSize(visibleFrameIgnoringHiddenDockSize, recordResizeTime: true)
        }
        if sizeLocked && windowTypeSupportsSizeLock {
            return .blockWithSize(currentWindowSize, recordResizeTime: true)
        }
        if !hasCurrentTab {
            return .acceptProposed
        }
        let isPercentage = (windowType == .WINDOW_TYPE_RIGHT_PERCENTAGE ||
                            windowType == .WINDOW_TYPE_LEFT_PERCENTAGE ||
                            windowType == .WINDOW_TYPE_TOP_PERCENTAGE ||
                            windowType == .WINDOW_TYPE_BOTTOM_PERCENTAGE)
        return .snap(recordResizeTime: isPercentage)
    }

    @objc(resolvedWindowWillResizeForProposedSize:currentWindowSize:senderSize:isOwnWindow:windowType:togglingLionFullScreen:lionFullScreen:hasScreen:isMovingScreen:resizingForTiling:sizeLocked:windowTypeSupportsSizeLock:hasCurrentTab:visibleFrameIgnoringHiddenDockSize:shouldRecordResizeTime:snapBlock:)
    static func resolvedWindowWillResize(
        proposedFrameSize: NSSize,
        currentWindowSize: NSSize,
        senderSize: NSSize,
        isOwnWindow: Bool,
        windowType: iTermWindowType,
        togglingLionFullScreen: Bool,
        lionFullScreen: Bool,
        hasScreen: Bool,
        isMovingScreen: Bool,
        resizingForTiling: Bool,
        sizeLocked: Bool,
        windowTypeSupportsSizeLock: Bool,
        hasCurrentTab: Bool,
        visibleFrameIgnoringHiddenDockSize: NSSize,
        shouldRecordResizeTime: UnsafeMutablePointer<ObjCBool>?,
        snapBlock: () -> NSSize
    ) -> NSSize {
        let decision = windowWillResizeDecision(
            currentWindowSize: currentWindowSize,
            windowType: windowType,
            togglingLionFullScreen: togglingLionFullScreen,
            lionFullScreen: lionFullScreen,
            hasScreen: hasScreen,
            isMovingScreen: isMovingScreen,
            resizingForTiling: resizingForTiling,
            sizeLocked: sizeLocked,
            windowTypeSupportsSizeLock: windowTypeSupportsSizeLock,
            hasCurrentTab: hasCurrentTab,
            visibleFrameIgnoringHiddenDockSize: visibleFrameIgnoringHiddenDockSize
        )
        switch decision {
        case .acceptProposed:
            shouldRecordResizeTime?.pointee = false
            return proposedFrameSize
        case .blockWithSize(let size, let record):
            shouldRecordResizeTime?.pointee = ObjCBool(record)
            return size
        case .snap(let record):
            shouldRecordResizeTime?.pointee = ObjCBool(record)
            return snapBlock()
        }
    }
}

@objc final class TabBarVisibilityResizeDecision: NSObject {
    @objc let shouldResizeWindow: Bool
    @objc let nextExcursionPrevented: Bool

    init(shouldResizeWindow: Bool, nextExcursionPrevented: Bool) {
        self.shouldResizeWindow = shouldResizeWindow
        self.nextExcursionPrevented = nextExcursionPrevented
        super.init()
    }
}
