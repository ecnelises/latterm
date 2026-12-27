//
//  PTYTextView.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/13/22.
//

import Foundation
import UniformTypeIdentifiers

// Posted when lines are shifted by fold/unfold. object is the session GUID (String).
// userInfo keys: absLineKey (NSNumber Int64), deltaKey (NSNumber Int64, positive=insert, negative=remove).
@objc(iTermLinesShiftedNotification) class LinesShiftedNotification: NSObject {
    @objc static let name = NSNotification.Name("iTermLinesWereShifted")
    @objc static let absLineKey = "absLine"
    @objc static let deltaKey = "delta"
    @objc static let markKey = "mark"
    @objc static let reasonKey = "reason"
    /// NSValue wrapping NSRange. The range of absolute lines that was replaced.
    @objc static let replacedRangeKey = "replacedRange"
    /// Block: (VT100GridCoord) -> VT100GridCoord. Converts a coord relative to
    /// the start of the replaced range from the old layout to the new layout.
    /// Returns (-1,-1) if the coord can't be converted.
    @objc static let converterKey = "converter"
}


extension VT100GridAbsCoordRange {
    func relativeRange(overflow: Int64) -> VT100GridCoordRange {
        return VT100GridCoordRangeFromAbsCoordRange(self, overflow)
    }
}

extension VT100GridCoordRange {
    var windowedWithDefaultWindow: VT100GridWindowedRange {
        return VT100GridWindowedRangeMake(self, 0, 0)
    }
}

extension PTYTextView: ExternalSearchResultsController {
    private var portholeWithSelection: Porthole? {
        return typedPortholes.first { $0.hasSelection }
    }

    @objc var anyPortholeHasSelection: Bool {
        return portholeWithSelection != nil
    }

    @objc func copyFromPortholeAsPlainText() {
        portholeWithSelection?.copy(as: .plainText)
    }

    @objc func copyFromPortholeAsAttributedString() {
        portholeWithSelection?.copy(as: .attributedString)
    }

    @objc func copyFromPortholeWithControlSequences() {
        portholeWithSelection?.copy(as: .controlSequences)
    }

    @objc(renderRange:type:filename:forceWide:)
    func render(range originalRange: VT100GridAbsCoordRange,
                type: String?,
                filename: String?,
                forceWide: Bool) {
        DLog("render(range:\(VT100GridAbsCoordRangeDescription(originalRange)), type:\(String(describing: type)), filename:\(String(describing: filename)))")
        guard let dataSource = dataSource else {
            DLog("nil datasource")
            return
        }
        var absRange = originalRange
        let overflow = dataSource.totalScrollbackOverflow()
        let width = dataSource.width()
        let relativeRange = absRange.relativeRange(overflow: overflow)
        absRange.start.x = 0
        if absRange.end.x > 0 {
            absRange.end.x = width
        }
        let text = self.text(inRange: absRange.relativeRange(overflow: overflow))
        let pwd = dataSource.workingDirectory(onLine: relativeRange.start.y)
        let baseDirectory = pwd.map { URL(fileURLWithPath: $0) }
        replaceWithPorthole(inRange: absRange,
                            text: text,
                            baseDirectory: baseDirectory,
                            type: type,
                            filename: filename,
                            forceWide: forceWide)
    }

    func text(inRange range: VT100GridCoordRange) -> String {
        DLog("text(inRange:\(VT100GridCoordRangeDescription(range))")
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let windowedRange = range.windowedWithDefaultWindow
        let text = extractor.content(in: windowedRange,
                                     attributeProvider: nil,
                                     nullPolicy: .kiTermTextExtractorNullPolicyMidlineAsSpaceIgnoreTerminal,
                                     pad: false,
                                     includeLastNewline: false,
                                     trimTrailingWhitespace: false,
                                     cappedAtSize: -1,
                                     truncateTail: false,
                                     continuationChars: nil,
                                     coords: nil,
                                     deduplicateDECDHL: true) as! String
        DLog("Return \(text)")
        return text
    }

    @objc(replaceWithPortholeInRange:havingText:baseDirectory:type:filename:forceWide:)
    func replaceWithPorthole(inRange absRange: VT100GridAbsCoordRange,
                             text: String,
                             baseDirectory: URL?,
                             type: String?,
                             filename: String?,
                             forceWide: Bool) {
        DLog("replaceWithPorthole(inRange:\(VT100GridAbsCoordRangeDescription(absRange)), text:\(String(describing: text)), baseDirectory:\(String(describing: baseDirectory)), type:\(String(describing: type)), filename:\(String(describing: filename))")

        guard dataSource != nil else {
            DLog("nil dataSource")
            return
        }
        let config = PortholeConfig(text: text,
                                    colorMap: colorMap,
                                    baseDirectory: baseDirectory,
                                    font: self.fontTable.asciiFont.font,
                                    type: type,
                                    filename: filename,
                                    useSelectedTextColor: delegate?.textViewShouldUseSelectedTextColor() ?? true,
                                    forceWide: iTermAdvancedSettingsModel.defaultWideMode() || forceWide)
        let porthole = makePorthole(for: config)
        replace(range: absRange, withPorthole: porthole)
    }

    private func replace(range absRange: VT100GridAbsCoordRange,
                         withPorthole porthole: Porthole) {
        DLog("replace(range:\(VT100GridAbsCoordRangeDescription(absRange)), withPorthole:\(porthole))")
        let hmargin = CGFloat(iTermPreferences.sideMargins())
        let desiredHeight = porthole.fit(toWidth: bounds.width - hmargin * 2)
        let relativeRange = VT100GridCoordRangeFromAbsCoordRange(absRange, dataSource.totalScrollbackOverflow())
        porthole.savedLines = (relativeRange.start.y ... relativeRange.end.y).map { i in
            dataSource.screenCharArray(forLine: i).copy() as! ScreenCharArray
        }
        dataSource.replace(absRange, with: porthole, ofHeight: Int32(ceil(desiredHeight / lineHeight)))
    }

    private func makePorthole(for config: PortholeConfig) -> Porthole {
        DLog("makePorthole(for:\(config)")
        return configuredPorthole(PortholeFactory.textViewPorthole(config: config))
    }

    private func configuredPorthole(_ porthole: Porthole) -> Porthole {
        DLog("configurePorthole(\(porthole))")
        if let textPorthole = porthole as? TextViewPorthole {
            textPorthole.changeLanguageCallback = { [weak self] language, porthole in
                guard let self = self else {
                    return
                }
                self.layoutPorthole(porthole)
            }
        }
        return porthole
    }

    private func layoutPorthole(_ porthole: Porthole) {
        DLog("layoutPorthole(\(porthole))")
        guard let dataSource = dataSource else {
            return
        }
        let hmargin = CGFloat(iTermPreferences.sideMargins())
        let desiredHeight = porthole.fit(toWidth: bounds.width - hmargin * 2)
        dataSource.changeHeight(of: porthole.mark, to: Int32(ceil(desiredHeight / lineHeight)))
    }

    @objc
    func addPorthole(_ objcPorthole: ObjCPorthole) {
        DLog("addPorthole(\(objcPorthole))")
        let porthole = objcPorthole as! Porthole
        portholes.add(porthole)
        addPortholeView(porthole)
    }

    @objc func hydratePorthole(_ mark: PortholeMarkReading) -> ObjCPorthole? {
        RLog("hydratePorthole(\(mark))")
        guard let interval = mark.entry?.interval,
              let absRange = dataSource?.absCoordRange(for: interval) else {
            return nil
        }
        guard let porthole = PortholeRegistry.instance.get(mark.uniqueIdentifier,
                                                           colorMap: colorMap,
                                                           useSelectedTextColor: delegate?.textViewShouldUseSelectedTextColor() ?? true,
                                                           font: self.fontTable.asciiFont.font) as? Porthole else {
            return nil
        }
        // If there were any annotations, fix their delegate pointer up.
        dataSource?.add(porthole.savedITOs, baseLine: absRange.start.y)
        return configuredPorthole(porthole)
    }

    private func addPortholeView(_ porthole: Porthole) {
        DLog("addPortholeView(\(porthole))")
        porthole.delegate = self
        // I'd rather add it to TextViewWrapper but doing so somehow causes TVW to be overreleased
        // and I can't figure out why.
        addSubview(porthole.view)
        updatePortholeFrame(porthole, force: true)
        NotificationCenter.default.post(name: NSNotification.Name.iTermPortholesDidChange, object: nil)
        requestDelegateRedraw()
        porthole.view.needsDisplay = true
        self.delegate?.textViewDidAddOrRemovePorthole()
    }

    // Continue owning the porthole but remove it from view.
    @objc
    func hidePorthole(_ objcPorthole: ObjCPorthole) {
        DLog("hidePorthole(\(objcPorthole))")
        let porthole = objcPorthole as! Porthole
        willRemoveSubview(porthole.view)
        if porthole.delegate === self {
            porthole.delegate = nil
        }
        Self.removePortholeViewWithoutAnimation(porthole.view)
        NotificationCenter.default.post(name: NSNotification.Name.iTermPortholesDidChange, object: nil)
        self.delegate?.textViewDidAddOrRemovePorthole()
    }

    // Reclaim a porthole that was hidden (e.g. folded) and whose fold was then
    // permanently removed without going through unfold (Clear Buffer, scrollback
    // overflow). prunePortholes deliberately skips hidden portholes since it
    // can't tell "will return via unfold" from "gone forever"; the destruction
    // site knows, and signals here.
    @objc(forciblyRemovePortholeWithUniqueIdentifier:)
    func forciblyRemovePorthole(uniqueIdentifier: String) {
        RLog("forciblyRemovePorthole(\(uniqueIdentifier))")
        // Drop the registry references unconditionally. This is the whole point
        // of the signal: break the doppelganger retain cycle (registry -> mark
        // doppelganger -> progenitor) so the progenitor mark carried in the
        // destroyed fold's savedITOs can deinit. It must run even when no view
        // was ever hydrated into `portholes` (e.g. a session restored with the
        // region already folded, then cleared before it was displayed), because
        // then there is nothing else that will ever free it.
        PortholeRegistry.instance.remove(uniqueIdentifier)
        guard let index = typedPortholes.firstIndex(where: { $0.uniqueIdentifier == uniqueIdentifier }) else {
            return
        }
        let porthole = typedPortholes[index]
        Self.removePortholeViewWithoutAnimation(porthole.view)
        portholes.removeObject(at: index)
    }

    // The porthole container is layer-backed, so a plain removeFromSuperview
    // plays Core Animation's implicit order-out fade. That looks wrong when a
    // porthole goes away as part of folding or clearing, where the surrounding
    // text disappears instantly. Suppress the implicit action so it matches.
    private static func removePortholeViewWithoutAnimation(_ view: NSView) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.removeFromSuperview()
        CATransaction.commit()
    }

    @objc
    func unhidePorthole(_ objcPorthole: ObjCPorthole) {
        DLog("unhidePorthole(\(objcPorthole))")
        let porthole = objcPorthole as! Porthole
        guard portholes.contains(porthole) else {
            RLog("Not unhiding porthole we don't own")
            return
        }
        guard porthole.view.superview != self else {
            DLog("Porthole is already shown; nothing to unhide")
            return
        }
        addPortholeView(porthole)
    }

    @objc
    func removePorthole(_ objcPorthole: ObjCPorthole) {
        RLog("removePorthole(\(objcPorthole))")
        let porthole = objcPorthole as! Porthole
        willRemoveSubview(porthole.view)
        if porthole.delegate === self {
            porthole.delegate = nil
        }
        portholes.remove(porthole)
        porthole.view.removeFromSuperview()
        if let mark = PortholeRegistry.instance.mark(for: porthole.uniqueIdentifier) {
            dataSource?.replace(mark, withLines: porthole.savedLines, savedITOs: porthole.savedITOs)
        }
        NotificationCenter.default.post(name: NSNotification.Name.iTermPortholesDidChange, object: nil)
        self.delegate?.textViewDidAddOrRemovePorthole()
    }

    @objc
    func updatePortholeFrames() {
        DLog("Begin updatePortholeFrames")
        for porthole in portholes {
            updatePortholeFrame(porthole as! Porthole, force: false)
        }
        DLog("End updatePortholeFrames")
    }

    @objc(stringForPortholeInRange:)
    func stringForPorthole(range: VT100GridCoordRange) -> String? {
        for obj in portholes {
            let porthole = obj as! Porthole
            guard let gridCoordRange = self.range(porthole: porthole) else {
                continue
            }
            if range.start.y < gridCoordRange.end.y && range.end.y > gridCoordRange.start.y {
                return porthole.savedLines.map {
                    $0.stringValue
                }.joined(separator: "\n")
            }
        }
        return nil
    }

    private func range(porthole: Porthole) -> VT100GridCoordRange? {
        DLog("range(porthole: \(porthole))")
        guard PortholeRegistry.instance.mark(for: porthole.uniqueIdentifier) != nil else {
            return nil
        }
        guard let dataSource = dataSource else {
            return nil
        }
        let gridCoordRange = dataSource.coordRange(of: porthole)
        guard gridCoordRange != VT100GridCoordRangeInvalid else {
            return nil
        }
        guard gridCoordRange.start.y <= gridCoordRange.end.y else {
            return nil
        }
        DLog("return \(VT100GridCoordRangeDescription(gridCoordRange))")
        return gridCoordRange
    }

    // If force is true, recalculate the height even if the textview's width hasn't changed since
    // the last time this method was called.
    private func updatePortholeFrame(_ objcPorthole: ObjCPorthole, force: Bool) {
        DLog("updatePortholeFrame(\(objcPorthole)")
        let porthole = objcPorthole as! Porthole
        guard let dataSource = dataSource else {
            DLog("nil datasource")
            return
        }
        guard let gridCoordRange = range(porthole: porthole) else {
            DLog("no range")
            return
        }
        let lineRange = gridCoordRange.start.y...gridCoordRange.end.y
        DLog("Update porthole with line range \(lineRange)")
        let hmargin = CGFloat(iTermPreferences.sideMargins())
        let vmargin = CGFloat(iTermPreferences.topBottomMargins())
        let cellWidth = dataSource.width()
        let innerMargin = porthole.outerMargin
        if lastPortholeWidth == cellWidth && !force {
            // Calculating porthole size is very slow because NSView is a catastrophe so avoid doing
            // it if the width is unchanged.
            let y = CGFloat(lineRange.lowerBound) * lineHeight + vmargin + innerMargin
            DLog("y=\(y) range=\(String(describing: VT100GridCoordRangeDescription(gridCoordRange ))) overflow=\(dataSource.scrollbackOverflow())")
            porthole.set(frame: NSRect(x: hmargin,
                                       y: y,
                                       width: bounds.width - hmargin * 2,
                                       height: CGFloat(lineRange.count) * lineHeight - innerMargin * 2))
        } else {
            lastPortholeWidth = cellWidth
            porthole.set(frame: NSRect(x: hmargin,
                                       y: CGFloat(lineRange.lowerBound) * lineHeight + vmargin + innerMargin,
                                       width: bounds.width - hmargin * 2,
                                       height: CGFloat(lineRange.count) * lineHeight - innerMargin * 2))
        }
        updateAlphaValue()
    }

    @objc
    var hasPortholes: Bool {
        return portholes.count > 0
    }

    // Because Swift can't cope with forward declarations and I don't want a dependency cycle.
    private var typedPortholes: [Porthole] {
        return portholes as! [Porthole]
    }

    @objc
    func removePortholeSelections() {
        DLog("removePortholeSelections")
        for porthole in typedPortholes {
            porthole.removeSelection()
        }
    }

    @objc
    func removePortholeHighlights() {
        for porthole in typedPortholes {
            porthole.removeHighlights()
        }
    }

    @objc(removePortholeHighlightsFrom:)
    func removePortholeHighlights(from externalSearchResult: ExternalSearchResult) {
        externalSearchResult.owner?.remove(externalSearchResult)
    }


    @objc
    func updatePortholeColors(useSelectedTextColor: Bool, deferUpdate: Bool) {
        DLog("updatePortholeColors(useSelectedTextColor: \(useSelectedTextColor))")
        for porthole in typedPortholes {
            porthole.updateColors(useSelectedTextColor: useSelectedTextColor,
                                  deferUpdate: deferUpdate)
        }
    }

    @objc
    func absRangeIntersectsPortholes(_ absRange: VT100GridAbsCoordRange) -> Bool {
        DLog("absRangeIntersectsPortholes(\(VT100GridAbsCoordRangeDescription(absRange)))")
        guard let dataSource = dataSource else {
            return false
        }
        let range = VT100GridCoordRangeFromAbsCoordRange(absRange, dataSource.totalScrollbackOverflow())
        for porthole in typedPortholes {
            let portholeRange = dataSource.coordRange(of: porthole)
            guard portholeRange != VT100GridCoordRangeInvalid else {
                continue
            }
            let lhs = portholeRange.start.y...portholeRange.end.y
            let rhs = range.start.y...range.end.y
            if lhs.overlaps(rhs) {
                return true
            }
        }
        return false
    }

    @objc(setNeedsPrunePortholes:)
    func setNeedsPrunePortholes(_ needs: Bool) {
        DLog("setNeedsPrunePortholes(\(needs))")
        if self.portholesNeedUpdatesJoiner == nil {
            self.portholesNeedUpdatesJoiner = IdempotentOperationJoiner.asyncJoiner(.main)
        }
        self.portholesNeedUpdatesJoiner.setNeedsUpdate { [weak self] in
            self?.prunePortholes()
        }
    }
    @objc
    func prunePortholes() {
        DLog("prunePortholes")
        let registry = PortholeRegistry.instance
        let indexes = typedPortholes.indexes { porthole in
            // Folded (and alt-screen-swapped) portholes are deliberately hidden:
            // their view is detached from the textview and their mark is retained
            // for restore. Never prune those; they come back via unhidePorthole.
            guard porthole.view.superview === self else {
                return false
            }
            // Otherwise a porthole should live only while its mark occupies a
            // valid location in the accessible interval tree. coordRange(of:)
            // returns invalid once the mark has been removed (Clear Buffer,
            // deletion, or scrolled into the dustbin). We key off this rather
            // than the registry mark being deallocated: the progenitor mark can
            // outlive its removal from the tree (it's retained via its
            // doppelganger), so waiting for dealloc would leave the view behind.
            let coordRange = dataSource?.coordRange(of: porthole) ?? VT100GridCoordRangeInvalid
            return coordRange == VT100GridCoordRangeInvalid
        }
        for i in indexes {
            let porthole = typedPortholes[i]
            Self.removePortholeViewWithoutAnimation(porthole.view)
            // Drop the registry's references too. Normally this happens when the
            // mark deinits, but that can be delayed indefinitely by the
            // doppelganger, which would leak the porthole and its saved lines.
            registry.remove(porthole.uniqueIdentifier)
        }
        portholes.removeObjects(at: indexes)
        DLog("done")
    }

    @objc
    func searchPortholes(for string: String, mode: iTermFindMode) -> [ExternalSearchResult] {
        var result = [ExternalSearchResult]()
        for porthole in typedPortholes {
            result.append(contentsOf: porthole.find(string, mode: mode))
        }
        return result
    }

    @objc(selectExternalSearchResult:multiple:scroll:)
    @discardableResult
    func select(externalSearchResult result: ExternalSearchResult,
                multiple: Bool,
                scroll: Bool) -> VT100GridCoordRange {
        let overflow = dataSource?.totalScrollbackOverflow() ?? 0
        let y = Int32(result.absLine - overflow)
        if let porthole = self.porthole(for: result),
           let rect = porthole.select(searchResult: result,
                                      multiple: multiple,
                                      returningRectRelativeTo: self,
                                      scroll: scroll) {
            if scroll {
                // This is necessary when there's a horizontally scrolling scrollview in the porthole
                // in order to make PTYScrollView move vertically.
                let line = Int32(rect.midY / lineHeight)
                self.scroll(toCenterLine: line)
                (enclosingScrollView?.verticalScroller as? PTYScroller)?.userScroll = true
            }
            return VT100GridCoordRange(
                start: VT100GridCoord(x: 0,
                                      y: y),
                end: VT100GridCoord(x: 0,
                                    y: y + Int32(floor(rect.height / lineHeight))))
        } else {
            return VT100GridCoordRange(start: VT100GridCoord(x: 0, y: y),
                                       end: VT100GridCoord(x: 0, y: y + result.numLines))
        }
    }

    @objc func externalSearchResults(for query: String, mode: iTermFindMode) -> [ExternalSearchResult] {
        return typedPortholes.flatMap { porthole in
            porthole.find(query, mode: mode)
        }
    }
    func snippet(from result: ExternalSearchResult,
                 matchAttributes: [NSAttributedString.Key : Any],
                 regularAttributes: [NSAttributedString.Key : Any]) -> NSAttributedString? {
        return porthole(for: result)?.snippet(for: result,
                                              matchAttributes: matchAttributes,
                                              regularAttributes: regularAttributes)
    }


    private func porthole(for result: ExternalSearchResult) -> Porthole? {
        guard let owner = result.owner else {
            return nil
        }
        guard let i = typedPortholes.firstIndex(where: { $0 === owner }) else {
            return nil
        }
        return typedPortholes[i]
    }

    // MARK: - Marks

    @objc(foldMarkAtWindowCoord:)
    func foldMark(at windowCoord: NSPoint) -> FoldMarkReading? {
        guard let dataSource = dataSource else {
            return nil
        }
        let locationInTextView = convert(windowCoord, from: nil)
        if Int(clamping: locationInTextView.x) >= iTermPreferences.sideMargins() + Int32(PTYTextViewMarginClickGraceWidth) {
            return nil
        }
        let coord = self.coord(for: locationInTextView, allowRightMarginOverflow: true)
        if coord.y < 0 {
            return nil
        }
        let marks = dataSource.foldMarks(in: VT100GridRange(location: coord.y, length: 1))
        return marks?.first
    }

    @objc(commandMarkAtWindowCoord:)
    func commandMark(at windowCoord: NSPoint) -> VT100ScreenMarkReading? {
        let locationInTextView = convert(windowCoord, from: nil)
        if Int(clamping: locationInTextView.x) >= iTermPreferences.sideMargins() {
            return nil
        }
        let coord = self.coord(for: locationInTextView, allowRightMarginOverflow: true)
        if coord.y < 0 {
            return nil
        }
        return dataSource?.commandMark(at: VT100GridCoord(x: 0, y: coord.y),
                                      mustHaveCommand: true,
                                      range: nil)
    }

    @objc(pathMarkAtWindowCoord:)
    func pathMark(at windowCoord: NSPoint) -> PathMarkReading? {
        let locationInTextView = convert(windowCoord, from: nil)
        if Int(clamping: locationInTextView.x) < iTermPreferences.sideMargins() {
            return nil
        }
        guard let dataSource = dataSource else {
            return nil
        }
        let coord = self.coord(for: locationInTextView, allowRightMarginOverflow: true)
        if coord.y < 0 {
            return nil
        }
        return dataSource.pathMark(at: coord)
    }

    // MARK: - Folding

    @objc(toggleFoldSelectionAbsoluteLines:)
    func toggleFold(nsrange: NSRange) {
        guard let range = Range<Int64>(nsrange) else {
            return
        }
        guard let dataSource else {
            return
        }
        // If we can remove folds in this range, do so and don't continue.
        if dataSource.removeFolds(in: nsrange, completion: nil) {
            requestDelegateRedraw()
            return
        }
        let promptLength = self.promptLength(at: range.lowerBound)
        fold(range: range, promptLength: Int(promptLength))
    }

    @objc(unfoldAbsoluteLineRange:)
    func unfold(nsrange: NSRange) {
        guard Range<Int64>(nsrange) != nil else {
            return
        }
        guard let dataSource else {
            return
        }
        // If we can remove folds in this range, do so and don't continue.
        if dataSource.removeFolds(in: nsrange, completion: nil) {
            requestDelegateRedraw()
            return
        }
    }

    @objc(foldRange:)
    func fold(nsrange: NSRange) {
        guard let range = Range<Int64>(nsrange) else {
            return
        }
        let promptLength = self.promptLength(at: range.lowerBound)
        fold(range: range, promptLength: Int(promptLength))
    }

    private func promptLength(at absY: Int64) -> Int32 {
        var result: Int32 = 0
        withRelativeCoord(VT100GridAbsCoord(x: 0, y: absY)) { coord in
            if let mark = dataSource?.commandMark(at: coord, mustHaveCommand: true, range: nil),
               mark.promptRange.start.y == absY {
                result = mark.promptRange.height
            }
        }
        return result

    }
    private func fold(range: Range<Int64>,
                      promptLength: Int) {
        guard let dataSource else {
            return
        }
        RLog("Fold")
        let overflow = dataSource.totalScrollbackOverflow()
        let absRange = VT100GridAbsCoordRange(start: VT100GridAbsCoord(x: 0,
                                                                       y: range.lowerBound),
                                              end: VT100GridAbsCoord(x: dataSource.width(),
                                                                     y: range.upperBound - 1))
        let firstLine = dataSource.screenCharArray(forLine: Int32(max(0, range.lowerBound - overflow)))
        let lastLine = dataSource.screenCharArray(forLine: Int32(max(0, range.upperBound - 1 - overflow)))
        let line = firstEllipsisLast(firstLine, lastLine, length: dataSource.width(), count: Int(absRange.end.y - absRange.start.y) - 1)

        let blockMarks = dataSource.blockMarkDictionary(onLine: absRange.start.y)
        dataSource.replace(absRange,
                           withLines: [line.clone()],
                           promptLength: promptLength,
                           blockMarks: blockMarks)
        requestDelegateRedraw()
        didFoldOrUnfold()
    }

    // Make a display line that summarizes a folded region as [first line prefix] [ellipsis] [last line prefix].
    private func firstEllipsisLast(_ first: ScreenCharArray,
                                   _ untrimmedLast: ScreenCharArray,
                                   length: Int32,
                                   count: Int) -> ScreenCharArray {
        if length <= 0 {
            return ScreenCharArray.emptyLine(ofLength: 0)
        }
        let n = untrimmedLast.number(ofLeadingEmptyCellsWhereSpaceIsEmpty: true)
        let last = untrimmedLast.subArray(from: n)
        let firstMaxLength = first.length - first.number(ofTrailingEmptyCellsWhereSpaceIsEmpty: true)
        let lastMaxLength = last.length - last.number(ofTrailingEmptyCellsWhereSpaceIsEmpty: true)

        var mid = " …\(count) line\(count > 1 ? "s" : "")… "
        if mid.utf16.count + 10 > length {
            mid = "…"
        }
        let midLength = Int32(mid.utf16.count)

        var firstLength = firstMaxLength
        var lastLength = lastMaxLength
        var overage = (firstLength + midLength + lastLength) - length
        while overage > 0 {
            if firstLength == lastLength {
                firstLength -= overage / 2
                lastLength -= (overage + 1) / 2  // round up if overage is odd so the total equals overage
            } else if firstLength > lastLength {
                firstLength -= min(firstLength - lastLength, overage)
            } else {
                lastLength -= (min(lastLength - firstLength, overage))
            }
            overage = (firstLength + midLength + lastLength) - length
        }
        let result = MutableScreenCharArray()

        // first
        result.append(first.paddedOrTruncated(toLength: UInt(firstLength)))

        // ellipsis
        result.append(mid, fg: screen_char_t(), bg: screen_char_t())

        // last
        result.append(last.paddedOrTruncated(toLength: UInt(lastLength)))

        // padding
        if overage < 0 {
            result.append(ScreenCharArray.emptyLine(ofLength: -overage))
        }

        var bg = screen_char_t()
        bg.backgroundColorMode = ColorModeAlternate.rawValue
        bg.backgroundColor = UInt32(ALTSEM_DEFAULT)
        result.setBackground(bg, in: NSRange(location: 0, length: Int(length)))

        var fg = screen_char_t()
        fg.foregroundColorMode = ColorModeAlternate.rawValue
        fg.foregroundColor = UInt32(ALTSEM_DEFAULT)
        fg.fgBlue = 0
        fg.fgGreen = 0
        fg.faint = 1
        fg.italic = 1
        result.setForeground(fg, in: NSRange(location: 0, length: Int(length)))
        result.setExternalAttributesIndex(first.eaIndex)

        var continuation = bg
        continuation.code = UInt16(EOL_HARD)
        result.continuation = continuation
        return result
    }

    @objc(unfoldMark:)
    func unfold(mark: FoldMarkReading) {
        unfold(mark: mark, completion: nil)
    }

    @objc(unfoldMark:completion:)
    func unfold(mark: FoldMarkReading, completion: ((Bool) -> ())?) {
        guard let interval = mark.entry?.interval else {
            completion?(false)
            return
        }
        guard let dataSource = dataSource else {
            completion?(false)
            return
        }
        RLog("Unfold")
        let coord = dataSource.absCoordRange(for: interval)
        dataSource.removeFolds(in: NSRange(location: Int(coord.start.y), length: 1),
                               completion: completion)
        requestDelegateRedraw()
        didFoldOrUnfold()
    }

    @objc(foldCommandMark:)
    func fold(commandMark: VT100ScreenMarkReading) {
        guard let dataSource = dataSource else {
            return
        }
        let range = dataSource.rangeOfCommandAndOutput(forMark: commandMark, includeSucessorDivider: false)
        fold(range: Range(range.start.y...range.end.y),
             promptLength: Int(commandMark.promptRange.height))
    }
}

extension Array {
    func indexes(where closure: (Element) throws -> Bool) rethrows -> IndexSet {
        var indexSet = IndexSet()
        for (i, element) in enumerated() {
            if try closure(element) {
                indexSet.insert(i)
            }
        }
        return indexSet
    }
}
extension PTYTextView: PortholeDelegate {
    func portholeDidAcquireSelection(_ porthole: Porthole) {
        DLog("portholeDidAcquireSelection")
        selection.clear()
        for other in typedPortholes {
            if porthole === other {
                continue
            }
            other.removeSelection()
        }
    }

    func portholeWantsFirstResponder(_ porthole: Porthole) {
        // Clicking inside a porthole should activate its split pane. The porthole's text view
        // refuses first responder, so make this text view first responder on its behalf.
        DLog("portholeWantsFirstResponder")
        window?.makeFirstResponder(self)
    }

    func portholeRemove(_ porthole: Porthole) {
        DLog("portholeRemove")
        removePorthole(porthole)
    }

    func portholeResize(_ porthole: Porthole) {
        layoutPorthole(porthole)
    }

    func portholeAbsLine(_ porthole: Porthole) -> Int64 {
        guard let dataSource = dataSource else {
            return -1
        }
        let range = dataSource.coordRange(of: porthole)
        if range == VT100GridCoordRangeInvalid {
            return -1
        }
        let absRange = VT100GridAbsCoordRangeFromCoordRange(
            range,
            dataSource.totalScrollbackOverflow())
        return absRange.start.y
    }

    func portholeHeight(_ porthole: Porthole) -> Int32 {
        guard let dataSource = dataSource else {
            return -1
        }
        let range = dataSource.coordRange(of: porthole)
        if range == VT100GridCoordRangeInvalid {
            return -1
        }
        return range.end.y - range.start.y + 1
    }
}

extension VT100GridCoordRange: Equatable {
    public static func == (lhs: VT100GridCoordRange, rhs: VT100GridCoordRange) -> Bool {
        return VT100GridCoordRangeEqualsCoordRange(lhs, rhs)
    }
}

extension PTYTextView: NSViewContentSelectionInfo {
    func clampedRelativeCoord(_ absCoord: VT100GridAbsCoord) -> VT100GridCoord {
        var result = VT100GridCoordMake(0, 0)
        withRelativeCoord(absCoord) { relative in
            result = relative
        }
        return result
    }

    func rect(for range: VT100GridAbsCoordRange) -> NSRect {
        let width = dataSource?.width() ?? 1
        let relativeStart = clampedRelativeCoord(range.start)
        let relativeEnd = clampedRelativeCoord(range.end)
        var coords = [relativeStart, relativeEnd]
        if relativeStart.y != relativeEnd.y {
            coords.append(VT100GridCoord(x: width - 1, y: relativeStart.y))
            coords.append(VT100GridCoord(x: 0, y: relativeEnd.y))
        }
        let rects = coords.map { rect(for: $0) }
        return rects.reduce(into: rects.first!) { partialResult, rect in
            partialResult = partialResult.union(rect)
        }
    }

    public var selectionAnchorRect: NSRect {
        guard let dataSource else {
            return .null
        }
        let temp = rangeOfVisibleLines
        let offset = dataSource.totalScrollbackOverflow()
        let visibleAbsRange = VT100GridAbsCoordRangeMake(0,
                                                         Int64(temp.location) + offset,
                                                         0,
                                                         Int64(temp.location) + Int64(temp.length) + offset)
        let visibleAbsLines = (visibleAbsRange.start.y)..<(visibleAbsRange.end.y)
        // Internal geometry: use raw allSubSelections. During an in-progress bidi
        // character drag the live range holds visual columns, which is exactly what a
        // pixel rect wants; logicalSubSelections would decompose it into logical runs.
        // (In practice this is only ever read against a committed selection, where the
        // two are identical, but the rule is: logical for external consumers, raw for
        // geometry.)
        for subselection in selection.allSubSelections {
            let absRange = subselection.absRange
            let selRange = absRange.coordRange.start.y..<(absRange.coordRange.end.y + 1)
            if visibleAbsLines.overlaps(selRange) {
                let visibleSelectedAbsRange = VT100GridAbsCoordRangeIntersection(absRange.coordRange,
                                                                                 visibleAbsRange,
                                                                                 dataSource.width())
                if visibleSelectedAbsRange.start.x >= 0 {
                    let hull = rect(for: visibleSelectedAbsRange)
                    if absRange.columnWindow.location >= 0 && absRange.columnWindow.length > 0 {
                        var columnRect = rect(
                            for: VT100GridAbsCoordRange(
                                start: VT100GridAbsCoord(
                                    x: absRange.columnWindow.location,
                                    y: offset),
                                end: VT100GridAbsCoord(
                                    x: absRange.columnWindow.location + absRange.columnWindow.length,
                                    y: offset)))
                        columnRect.origin.y = hull.origin.y
                        columnRect.size.height = hull.size.height
                        return columnRect.intersection(hull)
                    }
                    return hull
                }
            }
        }
        let cursorCoord = VT100GridCoord(x: dataSource.cursorX() - 1,
                                         y: dataSource.numberOfScrollbackLines() + dataSource.cursorY() - 1)
        let cursorAbsCoord = VT100GridAbsCoordFromCoord(cursorCoord, offset)
        if visibleAbsLines.contains(cursorAbsCoord.y) {
            return rect(for: cursorCoord)
        }
        return .null
     }
}

extension PTYTextView {
    @objc(swiftValidateMenuItem:)
    func swiftValidate(menuItem item: NSMenuItem) -> Bool {
        if item.action == #selector(downloadFiles(_:)) {
            return !ConductorRegistry.instance.isEmpty
        } else if item.action == #selector(saveArchive(_:)) {
            return true
        } else if item.action == #selector(toggleBufferInput(_:)) {
            item.state = (delegate?.textViewIsBufferingInput() ?? false) ? .on : .off
            return true
        } else if item.action == #selector(foldAll(_:)) {
            guard let dataSource else { return false }
            if dataSource.terminalSoftAlternateScreenMode() {
                return false
            }
            let cursorLine = dataSource.lineNumberOfCursor()
            // Disabled if cursor on first visible line
            if cursorLine <= 0 {
                return false
            }
            // Disabled if all lines above cursor are already folds. But only
            // check for smallish ranges to avoid this taking too long. If you
            // want to fold 100 folds go for it I guess.
            if cursorLine < 100 {
                let rangeAbove = VT100GridRange(location: 0, length: cursorLine)
                if dataSource.folds(in: rangeAbove).count == cursorLine {
                    return false
                }
            }
            return true
        }
        return false
    }

    @IBAction func downloadFiles(_ sender: Any) {
        let panel = iTermOpenPanel()
        panel.includeLocalhost = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.beginSSH(window: window) { response in
            guard response == .OK else {
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting(panel.items.map { $0.urlPromise.maybeValue }.compactMap { $0 as? URL })
        }
    }
}

@objc
extension PTYTextView {
    @IBAction
    @objc(saveArchive:)
    func saveArchive(_ sender: Any) {
        if let window = self.window {
            let savePanel = iTermModernSavePanel()
            savePanel.defaultFilename = ((delegate?.textViewVariablesScope().value(forVariableName: iTermVariableKeySessionName) as? String) ?? "Latterm Session") + ".itermarchive"
            savePanel.preferredSSHIdentity = .localhost
            savePanel.allowedContentTypes = [ UTType(filenameExtension: "itermarchive")! ]
            Task {
                let response = await savePanel.beginSheetModal(for: window)
                if response == .OK,
                   let item = savePanel.item {
                    delegate?.textViewSaveArchive(item)
                }
            }
        }
    }
}

// MARK: - Menu Validation, Drag/Drop, Paste Formatting & Indicators

extension PTYTextView {
    struct DragOperationDecision: Equatable {
        var operation: NSDragOperation
        var validItemCount: Int?
    }

    struct IndicatorInputs {
        var isMaximized: Bool
        var sendsBroadcasts: Bool
        var receivesBroadcasts: Bool
        var hasCoprocess: Bool
        var alertOnNextMark: Bool
        var suppressingAllOutput: Bool
        var isZoomedIn: Bool
        var copyMode: Bool
        var debugLogging: Bool
        var isFiltered: Bool
        var inPinnedHotkeyWindow: Bool
        var hasChannelParent: Bool
        var isBufferingInput: Bool
        var showRememberedAlerts: Bool
        var isInScreenshotMode: Bool
        var secureKeyboardEntryEnabled: Bool
        var secureKeyboardEntryByUserDefault: Bool
        var allowSecureKeyboardEntryIndicator: Bool
    }

    static func timestampsMenuItemState(for mode: iTermTimestampsMode) -> NSControl.StateValue {
        switch mode {
        case .overlap, .adjacent:
            return .on
        case .off:
            return .off
        case .hover:
            return .mixed
        @unknown default:
            return .off
        }
    }

    static func pasteboardHasPasteableContent(
        hasString: Bool,
        hasUTF8PlainText: Bool,
        hasNonTextContent: Bool
    ) -> Bool {
        hasString || hasUTF8PlainText || hasNonTextContent
    }

    static func canMovePane(
        hasActiveMoveSession: Bool,
        isLocked: Bool,
        windowIsLayoutLocked: Bool
    ) -> Bool {
        !hasActiveMoveSession && !isLocked && !windowIsLayoutLocked
    }

    static func dragOperationDecision(
        optionPressed: Bool,
        pasteOK: Bool,
        uploadOK: Bool,
        sourceMask: NSDragOperation,
        escapedFilenameCount: () -> Int,
        unescapedFilenameCount: () -> Int
    ) -> DragOperationDecision {
        if !optionPressed && pasteOK && !sourceMask.intersection([.generic, .copy, .link]).isEmpty {
            let escapedCount = escapedFilenameCount()
            let count = escapedCount > 0 ? escapedCount : 1
            let operation: NSDragOperation
            if sourceMask.contains(.generic) {
                operation = .generic
            } else if sourceMask.contains(.link) {
                operation = .link
            } else {
                operation = .copy
            }
            return DragOperationDecision(operation: operation, validItemCount: count)
        } else if optionPressed && uploadOK && sourceMask.contains(.copy) {
            return DragOperationDecision(operation: .copy, validItemCount: unescapedFilenameCount())
        } else {
            return DragOperationDecision(operation: [], validItemCount: nil)
        }
    }

    static func resolvedFilenamesForDrop(
        _ filenames: [String],
        cdToDirectory: Bool,
        isDirectory: (String) -> Bool
    ) -> [String]? {
        if cdToDirectory {
            if filenames.count > 1 {
                return nil
            }
            return filenames.map { filename in
                let resolved = (filename as NSString).resolvingSymlinksInPath
                if isDirectory(resolved) {
                    return filename
                }
                return (filename as NSString).deletingLastPathComponent
            }
        }
        return filenames
    }

    static func formattedFileDropPaste(
        filenames: [String],
        cdToDirectory: Bool
    ) -> (text: String, withoutBracketing: Bool) {
        if cdToDirectory {
            return ("cd " + filenames.joined(separator: " ") + "\r", true)
        }
        return (filenames.joined(separator: " ") + " ", false)
    }

    static func indicatorVisibilityEntries(_ inputs: IndicatorInputs) -> [(String, Bool)] {
        let secureUser = inputs.secureKeyboardEntryEnabled &&
            inputs.secureKeyboardEntryByUserDefault &&
            inputs.allowSecureKeyboardEntryIndicator
        let secureForced = inputs.secureKeyboardEntryEnabled &&
            !inputs.secureKeyboardEntryByUserDefault &&
            inputs.allowSecureKeyboardEntryIndicator
        return [
            (kiTermIndicatorMaximized, inputs.isMaximized),
            (kItermIndicatorBroadcastInput, inputs.sendsBroadcasts),
            (kItermIndicatorBroadcastInputReceiver, inputs.receivesBroadcasts && !inputs.sendsBroadcasts),
            (kiTermIndicatorCoprocess, inputs.hasCoprocess),
            (kiTermIndicatorAlert, inputs.alertOnNextMark),
            (kiTermIndicatorAllOutputSuppressed, inputs.suppressingAllOutput),
            (kiTermIndicatorZoomedIn, inputs.isZoomedIn),
            (kiTermIndicatorCopyMode, inputs.copyMode),
            (kiTermIndicatorDebugLogging, inputs.debugLogging),
            (kiTermIndicatorFilter, inputs.isFiltered),
            (kiTermIndicatorPinned, inputs.inPinnedHotkeyWindow),
            (kiTermIndicatorChannel, inputs.hasChannelParent),
            (kiTermIndicatorBufferingInput, inputs.isBufferingInput),
            (kiTermIndicatorShowRememberedAlerts, inputs.showRememberedAlerts),
            (kiTermIndicatorScreenshotMode, inputs.isInScreenshotMode),
            (kiTermIndicatorSecureKeyboardEntry_User, secureUser),
            (kiTermIndicatorSecureKeyboardEntry_Forced, secureForced)
        ]
    }

    @objc(swiftValidateAllMenuItem:)
    func swiftValidateAll(menuItem item: NSMenuItem) -> Bool {
        if enclosingScrollView?.isHidden == true {
            return false
        }
        guard let action = item.action else {
            return arcValidate(item) || swiftValidate(menuItem: item)
        }
        let actionName = NSStringFromSelector(action)
        switch actionName {
        case "paste:":
            let pboard = NSPasteboard.general
            let hasString = pboard.string(forType: .string) != nil
            let utf8Type = NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier)
            let hasUTF8 = (pboard.pasteboardItems ?? []).contains { $0.string(forType: utf8Type) != nil }
            let hasNonText = iTermNonTextPasteHelper.pasteboardHasNonTextContent()
            return Self.pasteboardHasPasteableContent(
                hasString: hasString,
                hasUTF8PlainText: hasUTF8,
                hasNonTextContent: hasNonText
            )

        case "pasteOptions:":
            return (NSPasteboard.general.pasteboardItems?.count ?? 0) > 0

        case "cut:":
            return false

        case "showHideNotes:":
            item.state = hasAnyAnnotations() ? .on : .off
            return true

        case "toggleShowTimestamps:":
            let mode = delegate?.textviewTimestampsMode() ?? .off
            item.state = Self.timestampsMenuItemState(for: mode)
            return true

        case "saveDocumentAs:":
            return isAnyCharSelected()

        case "selectAll:":
            return true

        case "print:":
            if item.tag == 1 {
                return selection?.hasSelection ?? false
            }
            return true

        case "performFindPanelAction:":
            if item.tag == Int(NSFindPanelAction.showFindPanel.rawValue) {
                return true
            }
            if item.tag == Int(NSFindPanelAction.setFindString.rawValue) {
                return selection?.hasSelection ?? false
            }
            return arcValidate(item) || swiftValidate(menuItem: item)

        case "copy:", "copyWithStyles:", "copyWithControlSequences:":
            return canCopy

        case "pasteSelection:":
            let promise = iTermController.sharedInstance()?.lastSelectionPromise
            return promise != nil && promise?.maybeError == nil

        case "selectOutputOfLastCommand:":
            return delegate?.textViewCanSelectOutputOfLastCommand() ?? false

        case "selectCurrentCommand:":
            return delegate?.textViewCanSelectCurrentCommand() ?? false

        case "nextWorkgroupPeer:", "previousWorkgroupPeer:":
            return delegate?.textViewCanCycleWorkgroupPeer() ?? false

        case "pasteBase64Encoded:":
            return NSPasteboard.general.hasReadableFirstFile()

        case "bury:":
            return delegate?.textViewCanBury() ?? false

        case "terminalStateToggleAlternateScreen:",
             "terminalStateToggleFocusReporting:",
             "terminalStateToggleMouseReporting:",
             "terminalStateTogglePasteBracketing:",
             "terminalStateToggleApplicationCursor:",
             "terminalStateToggleApplicationKeypad:",
             "terminalToggleKeyboardMode:",
             "terminalStateToggleLiteralMode:":
            item.state = (delegate?.textViewTerminalState(for: item) ?? false) ? .on : .off
            return delegate?.textViewCanToggleTerminalState(for: item) ?? false

        case "terminalStateSetEmulationLevel:":
            if let level = delegate?.textViewTerminalStateEmulationLevel().rawValue {
                item.state = (Int(level) == item.tag) ? .on : .off
            } else {
                item.state = .off
            }
            return true

        case "terminalStateReset:":
            return true

        case "revealContentNavigationShortcuts:":
            return (findOnPageHelper?.searchResults.count ?? 0) > 0

        case "movePane:":
            return Self.canMovePane(
                hasActiveMoveSession: MovePaneController.sharedInstance().session != nil,
                isLocked: delegate?.textViewIsLocked() ?? false,
                windowIsLayoutLocked: delegate?.textViewWindowIsLayoutLocked() ?? false
            )

        default:
            if actionName.hasPrefix("contextMenuAction") {
                return true
            }
            return arcValidate(item) || swiftValidate(menuItem: item)
        }
    }

    @objc(swiftDragOperationForSender:numberOfValidItems:)
    func swiftDragOperation(
        for sender: NSDraggingInfo,
        numberOfValidItems: UnsafeMutablePointer<Int32>?
    ) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        let types = pb.types ?? []
        let dropPoint = convert(sender.draggingLocation, from: nil)
        let dropLine: Int32 = lineHeight > 0 ? Int32(dropPoint.y / lineHeight) : 0
        let dropScpPath = dataSource?.scpPath(forFile: "", onLine: dropLine)
        let uploadOK = types.contains(.fileURL) && dropScpPath != nil
        let pasteOK = pb.availableType(from: [.fileURL, .string]) != nil
        let optionPressed = NSEvent.modifierFlags.contains(.option)

        let decision = Self.dragOperationDecision(
            optionPressed: optionPressed,
            pasteOK: pasteOK,
            uploadOK: uploadOK,
            sourceMask: sender.draggingSourceOperationMask,
            escapedFilenameCount: {
                (pb.filenamesOnPasteboard(withShellEscaping: true, forPaste: true) ?? []).count
            },
            unescapedFilenameCount: {
                (pb.filenamesOnPasteboard(withShellEscaping: false, forPaste: true) ?? []).count
            }
        )
        if let validCount = decision.validItemCount {
            numberOfValidItems?.pointee = Int32(validCount)
        }
        return decision.operation
    }

    @objc(swiftPasteValuesOnPasteboard:cdToDirectory:)
    func swiftPasteValues(on pasteboard: NSPasteboard, cdToDirectory: Bool) -> Bool {
        let types = pasteboard.types ?? []
        if types.contains(.fileURL) {
            let filenames = (pasteboard.filenamesOnPasteboard(withShellEscaping: true, forPaste: true) as? [String]) ?? []
            if !filenames.isEmpty {
                guard let resolved = Self.resolvedFilenamesForDrop(
                    filenames,
                    cdToDirectory: cdToDirectory,
                    isDirectory: { FileManager.default.itemIsDirectory($0) }
                ) else {
                    return false
                }
                if !resolved.isEmpty && (delegate?.textViewPasteFiles(resolved) ?? false) {
                    return true
                }
                let formatted = Self.formattedFileDropPaste(filenames: resolved, cdToDirectory: cdToDirectory)
                if formatted.withoutBracketing {
                    delegate?.pasteStringWithoutBracketing(formatted.text)
                } else {
                    delegate?.paste(formatted.text)
                }
                return true
            }
        }
        if types.contains(.string),
           let string = pasteboard.string(forType: .string),
           !string.isEmpty {
            delegate?.paste(string)
            return true
        }
        return false
    }

    @objc(swiftConfigureIndicatorsHelper:rightMargin:isDark:debugLogging:showRememberedAlerts:)
    func swiftConfigureIndicatorsHelper(
        _ helper: iTermIndicatorsHelper?,
        rightMargin: CGFloat,
        isDark: Bool,
        debugLogging: Bool,
        showRememberedAlerts: Bool
    ) -> NSRect {
        let secureController = iTermSecureKeyboardEntryController.sharedInstance()
        let inputs = IndicatorInputs(
            isMaximized: delegate?.textViewIsMaximized() ?? false,
            sendsBroadcasts: delegate?.textViewSessionIsBroadcastingInput(false) ?? false,
            receivesBroadcasts: delegate?.textViewSessionIsBroadcastingInput(true) ?? false,
            hasCoprocess: delegate?.textViewHasCoprocess() ?? false,
            alertOnNextMark: delegate?.alertOnNextMark() ?? false,
            suppressingAllOutput: delegate?.textViewSuppressingAllOutput() ?? false,
            isZoomedIn: delegate?.textViewIsZoomedIn() ?? false,
            copyMode: delegate?.textViewCopyMode() ?? false,
            debugLogging: debugLogging,
            isFiltered: delegate?.textViewIsFiltered() ?? false,
            inPinnedHotkeyWindow: delegate?.textViewInPinnedHotkeyWindow() ?? false,
            hasChannelParent: delegate?.textViewSessionHasChannelParent() ?? false,
            isBufferingInput: delegate?.textViewIsBufferingInput() ?? false,
            showRememberedAlerts: showRememberedAlerts,
            isInScreenshotMode: delegate?.textViewIsInScreenshotMode() ?? false,
            secureKeyboardEntryEnabled: secureController.isEnabled,
            secureKeyboardEntryByUserDefault: secureController.enabledByUserDefault,
            allowSecureKeyboardEntryIndicator: iTermAdvancedSettingsModel.showSecureKeyboardEntryIndicator()
        )
        for (identifier, visible) in Self.indicatorVisibilityEntries(inputs) {
            helper?.setIndicator(identifier, visible: visible, darkBackground: isDark)
        }
        helper?.configurationDidComplete()
        var rect = visibleRect
        rect.size.width -= rightMargin
        return rect
    }
}

// MARK: - Terminal Buttons

extension PTYTextView {
    static func cachedMarkButton(
        in buttons: [TerminalButton],
        for mark: VT100ScreenMarkReading,
        ofClass desiredClass: AnyClass
    ) -> TerminalMarkButton? {
        for genericButton in buttons {
            guard let button = genericButton as? TerminalMarkButton,
                  button.isKind(of: desiredClass) else {
                continue
            }
            if button.screenMark === mark || button.screenMark.guid == mark.guid {
                return button
            }
        }
        return nil
    }

    static func resolvedButtonAbsCoord(
        hasMark: Bool,
        transientAbsY: Int,
        isMarkButton: Bool,
        markButtonDx: Int32,
        shouldFloat: Bool,
        dataSourceWidth: Int32,
        markCoordRange: VT100GridAbsCoordRange?,
        visibleRange: NSRange,
        intervalStart: VT100GridAbsCoord?
    ) -> VT100GridAbsCoord {
        if !hasMark && transientAbsY >= 0 {
            // -1 means go in the right margin
            return VT100GridAbsCoordMake(-1, Int64(transientAbsY))
        }
        if isMarkButton && shouldFloat {
            guard visibleRange.location != NSNotFound,
                  let range = markCoordRange else {
                return VT100GridAbsCoordMake(-1, -1)
            }
            let markRange = NSRange(
                location: Int(range.start.y),
                length: Int(range.end.y - range.start.y + 1)
            )
            let intersectionRange = NSIntersectionRange(markRange, visibleRange)
            return VT100GridAbsCoordMake(
                dataSourceWidth + markButtonDx,
                Int64(intersectionRange.location)
            )
        }
        guard let start = intervalStart else {
            return VT100GridAbsCoordMake(-1, -1)
        }
        if isMarkButton {
            return VT100GridAbsCoordMake(dataSourceWidth + markButtonDx, start.y - 1)
        }
        return start
    }

    @objc(swiftCachedTerminalButtonIn:forMark:ofClass:)
    static func swiftCachedTerminalButton(
        in buttons: [TerminalButton],
        for mark: VT100ScreenMarkReading,
        ofClass desiredClass: AnyClass
    ) -> TerminalMarkButton? {
        cachedMarkButton(in: buttons, for: mark, ofClass: desiredClass)
    }

    @objc(swiftAbsCoordForButton:)
    func swiftAbsCoord(for button: TerminalButton) -> VT100GridAbsCoord {
        let markButton = button as? TerminalMarkButton
        let mark = button.mark
        let width = dataSource?.width() ?? 0
        let markCoordRange: VT100GridAbsCoordRange?
        if let markButton, markButton.shouldFloat, let mark {
            markCoordRange = delegate?.textViewCoordRangeForCommandAndOutput(at: mark)
        } else {
            markCoordRange = nil
        }
        let intervalStart: VT100GridAbsCoord?
        if let interval = mark?.entry?.interval {
            intervalStart = dataSource?.absCoordRange(for: interval).start
        } else {
            intervalStart = nil
        }
        return Self.resolvedButtonAbsCoord(
            hasMark: mark != nil,
            transientAbsY: button.transientAbsY,
            isMarkButton: markButton != nil,
            markButtonDx: markButton?.dx ?? 0,
            shouldFloat: markButton?.shouldFloat ?? false,
            dataSourceWidth: width,
            markCoordRange: markCoordRange,
            visibleRange: visibleAbsoluteRange(),
            intervalStart: intervalStart
        )
    }

    @objc(swiftTerminalButtonsWithExisting:hoverFoldButton:hoverCopyButton:)
    func swiftTerminalButtons(
        existing: [TerminalButton],
        hoverFoldButton: TerminalButton?,
        hoverCopyButton: TerminalButton?
    ) -> [TerminalButton] {
        var updated: [TerminalButton] = []
        if let hoverFoldButton {
            updated.append(hoverFoldButton)
        }
        if let hoverCopyButton {
            updated.append(hoverCopyButton)
        }

        let places = dataSource?.buttons(in: rangeOfVisibleLines) ?? []
        for place in places {
            if let match = existing.first(where: { $0.id == place.id }),
               VT100GridAbsCoordEquals(swiftAbsCoord(for: match), place.coord),
               match.matchesMark(place.mark) {
                updated.append(match)
                continue
            }
            if let blockID = place.mark.copyBlockID {
                if let button = TerminalCopyButton(
                    id: place.id,
                    blockID: blockID,
                    mark: place.mark,
                    absY: nil,
                    tooltip: "Copy Block to clipboard"
                ) {
                    button.action = { [weak self] (locationInWindow: NSPoint) in
                        guard let self, let window = self.window else { return }
                        self.swiftCopyBlock(
                            blockID,
                            absLine: -1,
                            screenCoordinate: window.convertPoint(toScreen: locationInWindow)
                        )
                    }
                    updated.append(button)
                }
            } else if place.mark.code != 0 {
                let code = place.mark.code
                if let icon = place.mark.icon,
                   let button = TerminalCustomButton(
                    id: place.id,
                    code: code,
                    icon: icon,
                    mark: place.mark,
                    absY: nil,
                    valid: place.mark.valid
                ) {
                    button.action = { [weak self] (_: NSPoint) in
                        self?.delegate?.textViewSendCustomButtonCode(code)
                    }
                    updated.append(button)
                }
            } else if let channelUID = place.mark.channelUID {
                if let button = TerminalRevealChannelButton(place: place) {
                    button.action = { [weak self] (_: NSPoint) in
                        self?.delegate?.textViewRevealChannel(withUID: channelUID)
                    }
                    updated.append(button)
                }
            }
        }

        let height = dataSource?.height() ?? 0
        let firstLine = rangeOfVisibleLines.location
        if height > 1 {
            for i in firstLine..<(firstLine + height - 1) {
                let markLine = i + 1
                guard let mark = dataSource?.screenMark(onLine: markLine),
                      mark.lineStyle,
                      mark.hasNonEmptyCommand else {
                    continue
                }
                updated.append(contentsOf: swiftCommandButtons(
                    for: mark,
                    line: markLine,
                    shouldFloat: false,
                    offByOne: true,
                    existing: existing
                ))
            }
        }
        return updated
    }

    @objc(swiftCommandButtonsForMark:line:shouldFloat:offByOne:existing:)
    func swiftCommandButtons(
        for mark: VT100ScreenMarkReading,
        line markLine: Int32,
        shouldFloat: Bool,
        offByOne: Bool,
        existing: [TerminalButton]
    ) -> [TerminalButton] {
        let width = dataSource?.width() ?? 0
        let offset = dataSource?.totalScrollbackOverflow() ?? 0
        let absLine = Int64(markLine) + offset
        var updated: [TerminalButton] = []
        // Start 3 cells from right edge to leave room for pill padding.
        var x = width - 3

        func addButton<T: TerminalMarkButton>(
            _ type: T.Type,
            make: (Int32) -> T?,
            action: @escaping (NSPoint, VT100ScreenMarkReading) -> Void
        ) {
            if let cached = Self.cachedMarkButton(in: existing, for: mark, ofClass: type) {
                cached.shouldFloat = shouldFloat
                updated.append(cached)
            } else if let button = make(x - width) {
                button.shouldFloat = shouldFloat
                button.action = { [weak mark] locationInWindow in
                    guard let mark else { return }
                    action(locationInWindow, mark)
                }
                updated.append(button)
            }
            x -= 3
        }

        addButton(
            TerminalCopyCommandButton.self,
            make: { dx in TerminalCopyCommandButton(mark: mark, dx: dx) },
            action: { [weak self] locationInWindow, mark in
                self?.swiftPopCommandCopyMenu(at: locationInWindow, for: mark)
            }
        )
        addButton(
            TerminalBookmarkButton.self,
            make: { dx in TerminalBookmarkButton(mark: mark, dx: dx) },
            action: { [weak self] _, mark in
                if let command = mark.firstLineOfCommand, !command.isEmpty {
                    self?.swiftToggleBookmark(for: mark)
                }
            }
        )
        addButton(
            TerminalShareButton.self,
            make: { dx in TerminalShareButton(mark: mark, dx: dx) },
            action: { [weak self] locationInWindow, mark in
                self?.swiftPopShareMenu(at: locationInWindow, absLine: absLine, for: mark)
            }
        )
        addButton(
            TerminalCommandInfoButton.self,
            make: { dx in TerminalCommandInfoButton(mark: mark, dx: dx) },
            action: { [weak self] locationInWindow, mark in
                self?.presentCommandInfo(
                    forMark: mark,
                    absoluteLineNumber: absLine,
                    date: mark.startDate,
                    point: locationInWindow
                )
            }
        )
        let foldLine = markLine - (offByOne ? 0 : 1)
        if let fold = dataSource?.foldMarks(in: VT100GridRangeMake(foldLine, 1)).first {
            addButton(
                TerminalUnfoldButton.self,
                make: { dx in TerminalUnfoldButton(mark: mark, dx: dx) },
                action: { [weak self] _, _ in
                    self?.unfold(mark: fold)
                }
            )
        } else {
            addButton(
                TerminalFoldButton.self,
                make: { dx in TerminalFoldButton(mark: mark, dx: dx) },
                action: { [weak self] _, mark in
                    self?.fold(commandMark: mark)
                }
            )
        }
        return updated
    }

    @objc(swiftPopCommandCopyMenuAt:forMark:)
    func swiftPopCommandCopyMenu(at locationInWindow: NSPoint, for mark: VT100ScreenMarkReading?) {
        guard let mark else { return }
        let menu = SimpleContextMenu()
        if let command = mark.fullCommand, !command.isEmpty {
            menu.addItem(title: "Copy Command") { [weak self] in
                guard let self, let window = self.window else { return }
                _ = self.copy(command)
                ToastWindowController.showToast(
                    withMessage: "Command Copied",
                    duration: 1,
                    topLeftScreenCoordinate: window.convertPoint(toScreen: locationInWindow),
                    pointSize: 12
                )
            }
            menu.addItem(title: "Copy Output") { [weak self] in
                guard let self else { return }
                let promise = self.promisedOutput(forMark: mark, progress: nil)
                promise.wait().whenFirst({ [weak self] string in
                    guard let self, let window = self.window else { return }
                    _ = self.copy(string as String)
                    ToastWindowController.showToast(
                        withMessage: "Output Copied",
                        duration: 1,
                        topLeftScreenCoordinate: window.convertPoint(toScreen: locationInWindow),
                        pointSize: 12
                    )
                }, second: { error in
                    DLog("\(error)")
                })
            }
        }
        if let event = NSApp.currentEvent {
            menu.show(in: self, for: event)
        }
    }

    @objc(swiftPopShareMenuAt:absLine:forMark:)
    func swiftPopShareMenu(at locationInWindow: NSPoint, absLine: Int64, for mark: VT100ScreenMarkReading?) {
        guard let mark,
              let promisedContent = promisedAttributedStringForCommandAndOutput(ofMark: mark) else {
            return
        }
        let commandURL = CommandURLBuilderObjC.url(mark: mark, absLine: absLine, dataSource: dataSource)
        let provider = CommandShareMenuProvider(
            mark: mark,
            promisedContent: promisedContent,
            defaultBackgroundColor: defaultBackgroundColor,
            commandURL: commandURL
        )
        provider.pop(locationInWindow: locationInWindow, view: self)
    }

    @objc(swiftToggleBookmarkForMark:)
    func swiftToggleBookmark(for mark: VT100ScreenMarkReading?) {
        guard let mark else { return }
        if mark.name != nil {
            delegate?.textViewRemoveBookmark(forMark: mark)
        } else if let window {
            BookmarkDialogViewController.show(window: window) { [weak self] name in
                self?.delegate?.textViewSaveScrollPosition(forMark: mark, withName: name)
            }
        }
    }

    @objc(swiftCopyBlock:absLine:screenCoordinate:)
    func swiftCopyBlock(_ block: String, absLine: Int64, screenCoordinate: NSPoint) {
        if copyBlock(block, includingAbsLine: absLine) {
            ToastWindowController.showToast(
                withMessage: "Copied",
                duration: 1,
                topLeftScreenCoordinate: screenCoordinate,
                pointSize: 12
            )
        }
    }
}

// MARK: - Accessibility Announcements

extension PTYTextView {
    static func accessibilityAnnouncementLineRange(
        oldAbsY: Int64,
        absCursorY: Int64,
        maxLines: Int64 = 256
    ) -> ClosedRange<Int64>? {
        let lastAbsY = absCursorY - 1
        guard oldAbsY <= lastAbsY else {
            return nil
        }
        let firstAbsY = max(oldAbsY, lastAbsY - maxLines + 1)
        return firstAbsY...lastAbsY
    }

    @objc(swiftAccessibilityAnnounce:target:)
    static func swiftAccessibilityAnnounce(_ text: String, target: Any) {
        let trimmed = text.trimmingCharacters(in: NSCharacterSet.it_accessibilityTrim())
        guard !trimmed.isEmpty else {
            return
        }
        let info: [NSAccessibility.NotificationUserInfoKey: Any] = [
            .announcement: trimmed,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ]
        NSAccessibility.post(element: target, notification: .announcementRequested, userInfo: info)
    }

    @objc(swiftAccessibilityStringForScreenLine:length:)
    static func swiftAccessibilityString(
        forScreenLine line: UnsafePointer<screen_char_t>?,
        length: Int32
    ) -> String {
        guard let line, length > 0 else {
            return ""
        }
        var result = ""
        result.reserveCapacity(Int(length))
        for i in 0..<Int(length) {
            var ch = line[i]
            if ch.image != 0 ||
                ch.code == 0 ||
                (ch.code >= ITERM2_PRIVATE_BEGIN && ch.code <= ITERM2_PRIVATE_END) {
                result.append(" ")
            } else {
                result.append(ScreenCharToStr(&ch) ?? " ")
            }
        }
        return result
    }

    @objc(swiftAccessibilityAnnouncementLinesForTrimmedLines:firstAbsoluteLine:oldAbsoluteCursorY:oldCursorLineString:)
    static func swiftAccessibilityAnnouncementLines(
        forTrimmedLines trimmedLines: [String],
        firstAbsoluteLine: Int64,
        oldAbsoluteCursorY: Int64,
        oldCursorLineString: String?
    ) -> [String] {
        let trimSet = NSCharacterSet.it_accessibilityTrim() ?? .whitespacesAndNewlines
        let oldTrimmed = (oldCursorLineString ?? "").trimmingCharacters(in: trimSet)
        var lines = trimmedLines
        let cmdIndex = oldAbsoluteCursorY - firstAbsoluteLine
        if cmdIndex >= 0 && cmdIndex < Int64(lines.count) && !oldTrimmed.isEmpty {
            if lines[Int(cmdIndex)] == oldTrimmed {
                lines[Int(cmdIndex)] = ""
            }
        }
        return lines.filter { !$0.isEmpty }
    }

    @objc(swiftAccessibilityAnnounceNewOutputAfterSettleWithPendingStartAbsY:pendingCursorLineString:)
    func swiftAccessibilityAnnounceNewOutputAfterSettle(
        pendingStartAbsY: NSNumber?,
        pendingCursorLineString: String?
    ) {
        guard let pendingStartAbsY, let dataSource else {
            return
        }
        let overflow = dataSource.totalScrollbackOverflow()
        let absCursorY = Int64(dataSource.cursorY()) - 1 + Int64(dataSource.numberOfScrollbackLines()) + overflow
        let oldAbsY = pendingStartAbsY.int64Value
        let range = Self.accessibilityAnnouncementLineRange(oldAbsY: oldAbsY, absCursorY: absCursorY)
        let firstAbsY: Int64
        var trimmedLines: [String] = []
        if let range {
            firstAbsY = range.lowerBound
            trimmedLines.reserveCapacity(range.count)
            for absLine in range {
                let relativeIndex = Int32(absLine - overflow)
                trimmedLines.append(accessibilityTrimmedStringForLine(at: relativeIndex) ?? "")
            }
        } else {
            firstAbsY = oldAbsY
        }
        let outputLines = Self.swiftAccessibilityAnnouncementLines(
            forTrimmedLines: trimmedLines,
            firstAbsoluteLine: firstAbsY,
            oldAbsoluteCursorY: oldAbsY,
            oldCursorLineString: pendingCursorLineString
        )
        if !outputLines.isEmpty {
            Self.swiftAccessibilityAnnounce(outputLines.joined(separator: "\n"), target: NSApp as Any)
        }
        accessibilityClearPendingOutputState()
        accessibilityPostSettleContentRefresh()
    }
}

@objc
extension PTYTextView {
    @IBAction
    @objc(toggleBufferInput:)
    func toggleBufferInput(_ sender: Any) {
        delegate?.textViewToggleBufferInput()
    }
}

// MARK: - Accessibility Deletion Detection

extension PTYTextView {
    /// Returns a located string for the current cursor line.
    /// Each character's grid coordinate is tracked for proper position-based comparison.
    @objc
    func accessibilityLocatedStringForCursorLine() -> iTermLocatedString {
        let result = iTermLocatedString()
        guard let dataSource else {
            return result
        }

        let cursorY = dataSource.cursorY()  // 1-based
        let lineIndex = dataSource.numberOfScrollbackLines() + cursorY - 1
        guard lineIndex >= 0, lineIndex < dataSource.numberOfLines() else {
            return result
        }
        let screenCharArray = dataSource.screenCharArray(forLine: lineIndex)
        let line = screenCharArray.line
        let length = Int(screenCharArray.length)
        let privateRange = unichar(ITERM2_PRIVATE_BEGIN)...unichar(ITERM2_PRIVATE_END)

        for x in 0..<length {
            var theChar = line[x]
            let coord = VT100GridCoordMake(Int32(x), cursorY - 1)

            if theChar.code == 0 || privateRange.contains(theChar.code) {
                // Nulls and private chars become spaces
                result.appendString(" ", at: coord)
            } else if theChar.image != 0 {
                // Skip images
                continue
            } else {
                let string = ScreenCharToStr(&theChar) ?? " "
                result.appendString(string, at: coord)
            }
        }

        return result
    }

    /// Detects text deletion by comparing old and new cursor line content.
    /// Returns the deleted text to announce, or nil if no deletion detected.
    @objc
    func accessibilityDetectDeletion(oldCursorX: Int32,
                                     newCursorX: Int32,
                                     oldLocatedString: iTermLocatedString,
                                     newLocatedString: iTermLocatedString) -> String? {
        // Grid coordinates use 0-based x values
        let oldGridX = oldCursorX - 1
        let newGridX = newCursorX - 1

        let oldCoords = oldLocatedString.gridCoords
        let oldString = oldLocatedString.string
        let newCoords = newLocatedString.gridCoords
        let newString = newLocatedString.string

        if newCursorX < oldCursorX {
            // Case A: Cursor moved left (backspace, word-delete, Ctrl+U)
            // Find characters in the old string with x in [newGridX, oldGridX)
            let oldRange = oldCoords.rangeOfIndices(xFrom: newGridX, to: oldGridX)
            if oldRange.location != NSNotFound && oldRange.length > 0 {
                let oldSub = (oldString as NSString).substring(with: oldRange)
                // Check if the text at those positions actually changed
                let newRange = newCoords.rangeOfIndices(xFrom: newGridX, to: oldGridX)
                let newSub = (newRange.location != NSNotFound && newRange.length > 0)
                    ? (newString as NSString).substring(with: newRange)
                    : ""
                if oldSub != newSub {
                    return oldSub
                }
            }
        } else if newCursorX == oldCursorX && oldString != newString {
            // Case B: Cursor stayed, line content changed (forward-delete, Ctrl+K)
            // Find characters at and after cursor position in both strings
            let oldStartIdx = oldCoords.indexOfFirstCoord(xGreaterOrEqual: newGridX)
            let newStartIdx = newCoords.indexOfFirstCoord(xGreaterOrEqual: newGridX)

            let oldAfter: String
            if oldStartIdx != NSNotFound {
                oldAfter = (oldString as NSString).substring(from: oldStartIdx)
            } else {
                oldAfter = ""
            }

            let newAfter: String
            if newStartIdx != NSNotFound {
                newAfter = (newString as NSString).substring(from: newStartIdx)
            } else {
                newAfter = ""
            }

            let whitespace = CharacterSet.whitespaces
            let oldTrimmed = oldAfter.trimmingCharacters(in: whitespace)
            let newTrimmed = newAfter.trimmingCharacters(in: whitespace)

            if !oldTrimmed.isEmpty && newTrimmed.isEmpty {
                // Kill to end (Ctrl+K): all text after cursor gone
                return oldTrimmed
            } else if !oldTrimmed.isEmpty && !oldAfter.hasPrefix(newAfter) {
                // Forward delete or other deletion: find what was removed
                // For single character forward delete, announce the first character
                if oldStartIdx != NSNotFound && oldStartIdx < oldString.count {
                    // Get the character(s) at the cursor position from old string
                    let cursorCoord = oldCoords.coord(at: oldStartIdx)
                    let charRange = oldCoords.rangeOfIndices(xFrom: cursorCoord.x, to: cursorCoord.x + 1)
                    if charRange.location != NSNotFound && charRange.length > 0 {
                        return (oldString as NSString).substring(with: charRange)
                    }
                }
            }
        }

        return nil
    }
}

// MARK: - Fold All

extension PTYTextView {
    @IBAction
    @objc(foldAll:)
    func foldAll(_ sender: Any) {
        foldAllAboveCursor()
    }

    @objc
    func foldAllAboveCursor() {
        guard let dataSource else { return }

        let cursorLine = dataSource.lineNumberOfCursor()
        guard cursorLine > 0 else { return }

        // Skip consecutive folds starting at line 0
        var startLine: Int32 = 0
        while startLine < cursorLine {
            let lineRange = VT100GridRange(location: startLine, length: 1)
            if (dataSource.folds(in: lineRange)?.count ?? 0) == 0 {
                break
            }
            startLine += 1
        }

        // If all lines are folds, nothing to do
        guard startLine < cursorLine else { return }

        // Range is from first non-fold line to cursorLine - 1
        let overflow = dataSource.totalScrollbackOverflow()
        let absStart = Int64(startLine) + overflow
        let absEnd = Int64(cursorLine) + overflow
        let range = absStart..<absEnd

        let placeholder = createFoldAllPlaceholder(range: range, dataSource: dataSource)
        let promptLength = self.promptLength(at: absStart)

        foldAllWithPlaceholder(range: range, promptLength: Int(promptLength), placeholder: placeholder)
    }

    private func createFoldAllPlaceholder(range: Range<Int64>, dataSource: PTYTextViewDataSource) -> ScreenCharArray {
        let width = dataSource.width()

        // Find first and last command marks with commands
        let (firstMark, lastMark) = findFirstAndLastCommandMarks(in: range, dataSource: dataSource)

        // Build placeholder text
        var parts: [String] = []

        // Localized compact date from first command's start date
        if let startDate = firstMark?.startDate {
            let formatter = DateFormatter()
            formatter.locale = Locale.current
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            parts.append(formatter.string(from: startDate))
            parts.append("—")  // em dash
        }

        // First command (truncated)
        if let cmd = firstMark?.firstLineOfCommand, !cmd.isEmpty {
            parts.append(String(cmd.prefix(20)))
        }

        // Line count
        let lineCount = Int(range.upperBound - range.lowerBound)
        parts.append("…\(lineCount) line\(lineCount > 1 ? "s" : "")…")

        // Last command if different
        if let lastCmd = lastMark?.firstLineOfCommand,
           !lastCmd.isEmpty,
           lastMark !== firstMark {
            parts.append(String(lastCmd.prefix(20)))
        }

        let text = parts.joined(separator: " ")
        return createStyledPlaceholderLine(text: text, width: width)
    }

    private func findFirstAndLastCommandMarks(
        in range: Range<Int64>,
        dataSource: PTYTextViewDataSource
    ) -> (first: VT100ScreenMarkReading?, last: VT100ScreenMarkReading?) {
        let absRange = NSRange(location: Int(range.lowerBound), length: Int(range.upperBound - range.lowerBound))
        return (dataSource.firstCommandMarkWithCommand(in: absRange),
                dataSource.lastCommandMarkWithCommand(in: absRange))
    }

    private func createStyledPlaceholderLine(text: String, width: Int32) -> ScreenCharArray {
        let result = MutableScreenCharArray()
        result.append(text, fg: screen_char_t(), bg: screen_char_t())

        // Pad to width
        let currentLength = Int32(result.lengthExcludingTrailingWhitespaceAndNulls)
        if currentLength < width {
            result.append(ScreenCharArray.emptyLine(ofLength: width - currentLength))
        }

        // Apply faint italic styling (same as existing fold style)
        var bg = screen_char_t()
        bg.backgroundColorMode = ColorModeAlternate.rawValue
        bg.backgroundColor = UInt32(ALTSEM_DEFAULT)
        result.setBackground(bg, in: NSRange(location: 0, length: Int(width)))

        var fg = screen_char_t()
        fg.foregroundColorMode = ColorModeAlternate.rawValue
        fg.foregroundColor = UInt32(ALTSEM_DEFAULT)
        fg.faint = 1
        fg.italic = 1
        result.setForeground(fg, in: NSRange(location: 0, length: Int(width)))

        var continuation = bg
        continuation.code = UInt16(EOL_HARD)
        result.continuation = continuation
        return result
    }

    private func foldAllWithPlaceholder(range: Range<Int64>, promptLength: Int, placeholder: ScreenCharArray) {
        guard let dataSource else { return }

        let absRange = VT100GridAbsCoordRange(
            start: VT100GridAbsCoord(x: 0, y: range.lowerBound),
            end: VT100GridAbsCoord(x: dataSource.width(), y: range.upperBound - 1)
        )

        let blockMarks = dataSource.blockMarkDictionary(onLine: range.lowerBound)
        dataSource.replace(absRange,
                           withLines: [placeholder.clone()],
                           promptLength: promptLength,
                           blockMarks: blockMarks)
        requestDelegateRedraw()
        didFoldOrUnfold()
    }
}

// MARK: - Wave 14: Text Input, Dragging, Find Panel & Button Hover

extension PTYTextView {
    static func clampedAbsCoordRange(
        _ absRange: VT100GridAbsCoordRange,
        overflow: Int64,
        numberOfLines: Int32,
        width: Int32
    ) -> VT100GridAbsCoordRange? {
        guard width > 0, numberOfLines > 0 else {
            return nil
        }
        var clamped = absRange
        if clamped.start.y - overflow >= Int64(numberOfLines) || clamped.end.y < overflow {
            return nil
        }
        if clamped.start.y < overflow {
            clamped.start.y = overflow
            clamped.start.x = 0
        }
        if clamped.end.y - overflow >= Int64(numberOfLines) {
            clamped.end.y = overflow + Int64(numberOfLines) - 1
            clamped.end.x = width
        }
        return clamped
    }

    static func markedTextOverlapRange(
        proposedRange: NSRange,
        markedRange: NSRange
    ) -> (overlap: NSRange, substringRange: NSRange)? {
        let overlap = NSIntersectionRange(proposedRange, markedRange)
        guard overlap.length > 0, overlap.location >= markedRange.location else {
            return nil
        }
        let substringRange = NSRange(
            location: overlap.location - markedRange.location,
            length: overlap.length
        )
        return (overlap, substringRange)
    }

    static func adjustedImageDragPoint(
        dragPoint: NSPoint,
        clickedCellCoord: VT100GridCoord,
        positionInImage: VT100GridCoord,
        cellSize: NSSize,
        sideMargins: CGFloat
    ) -> NSPoint {
        let imageCellOrigin = VT100GridCoordMake(
            clickedCellCoord.x - positionInImage.x,
            clickedCellCoord.y - positionInImage.y
        )
        let imageTopLeft = NSPoint(
            x: CGFloat(imageCellOrigin.x) * cellSize.width + sideMargins,
            y: CGFloat(imageCellOrigin.y) * cellSize.height
        )
        let offset = NSPoint(
            x: dragPoint.x - imageTopLeft.x,
            y: dragPoint.y - imageTopLeft.y
        )
        return NSPoint(
            x: dragPoint.x - offset.x,
            y: dragPoint.y - offset.y
        )
    }

    static func dragTextPreview(for text: String) -> (preview: String, cellCount: Int) {
        let nsText = text as NSString
        if nsText.length > 15 {
            let prefix = nsText.substring(with: NSRange(location: 0, length: 12))
            return ("\(prefix)…", 15)
        }
        return (nsText.substring(with: NSRange(location: 0, length: nsText.length)), nsText.length)
    }

    static func findPanelString(selectedText: String?, mode: iTermFindMode) -> String? {
        guard let selectedText else {
            return nil
        }
        switch mode {
        case .smartCaseSensitivity, .caseSensitiveSubstring, .caseInsensitiveSubstring:
            return selectedText
        case .caseSensitiveRegex, .caseInsensitiveRegex:
            return (selectedText as NSString).escapingForRegex()
        @unknown default:
            return selectedText
        }
    }

    @objc(swiftScreenTextInNSRange:)
    func swiftScreenText(in range: NSRange) -> String? {
        guard let dataSource else {
            return nil
        }
        let width = dataSource.width()
        guard width > 0, range.length > 0 else {
            return nil
        }
        let overflow = dataSource.totalScrollbackOverflow()
        let numberOfLines = dataSource.numberOfLines()
        let rawAbsRange = absCoordRange(for: range)
        guard let absRange = Self.clampedAbsCoordRange(
            rawAbsRange,
            overflow: overflow,
            numberOfLines: numberOfLines,
            width: width
        ) else {
            return nil
        }

        var valid: ObjCBool = false
        let windowedRange = VT100GridWindowedRangeFromAbsWindowedRangeSafe(
            VT100GridAbsWindowedRangeMake(absRange, 0, 0),
            overflow,
            &valid
        )
        guard valid.boolValue else {
            return nil
        }

        let startLine = windowedRange.coordRange.start.y
        let endLine = windowedRange.coordRange.end.y
        let startX = windowedRange.coordRange.start.x
        let endX = windowedRange.coordRange.end.x
        var result = ""
        let extractor = iTermTextExtractor(dataSource: dataSource)

        for line in startLine...endLine {
            let lineStartX = (line == startLine) ? startX : 0
            let lineEndX = (line == endLine) ? endX : width
            guard lineEndX > lineStartX else {
                continue
            }
            let lineRange = VT100GridCoordRangeMake(lineStartX, line, lineEndX, line)
            let content = extractor.content(
                in: VT100GridWindowedRangeMake(lineRange, 0, 0),
                attributeProvider: nil,
                nullPolicy: .kiTermTextExtractorNullPolicyTreatAsSpace,
                pad: true,
                includeLastNewline: false,
                trimTrailingWhitespace: false,
                cappedAtSize: -1,
                truncateTail: true,
                continuationChars: nil,
                coords: nil,
                deduplicateDECDHL: false
            )
            if let str = content as? String {
                result.append(str)
            }
        }
        return result
    }

    @objc(swiftAttributedSubstringForProposedRange:actualRange:)
    func swiftAttributedSubstring(
        forProposedRange proposedRange: NSRange,
        actualRange: NSRangePointer?
    ) -> NSAttributedString? {
        DLog("attributedSubstringForProposedRange:\(NSStringFromRange(proposedRange))")
        if let markedText = inputCompositionText(), markedText.length > 0 {
            let mRange = markedRange()
            if let overlap = Self.markedTextOverlapRange(proposedRange: proposedRange, markedRange: mRange) {
                actualRange?.pointee = overlap.overlap
                return markedText.attributedSubstring(from: overlap.substringRange)
            }
        }

        guard let rawText = swiftScreenText(in: proposedRange) else {
            actualRange?.pointee = NSRange(location: NSNotFound, length: 0)
            return nil
        }

        let mutable = NSMutableString(string: rawText)
        if mutable.length > proposedRange.length {
            mutable.deleteCharacters(in: NSRange(location: proposedRange.length, length: mutable.length - proposedRange.length))
        }
        if mutable.length == 0 {
            actualRange?.pointee = NSRange(location: NSNotFound, length: 0)
            return nil
        }
        actualRange?.pointee = NSRange(location: proposedRange.location, length: mutable.length)
        return NSAttributedString(string: mutable as String)
    }

    @objc(swiftDragImage:forEvent:)
    func swiftDragImage(_ imageInfo: iTermImageInfoReading, for theEvent: NSEvent) {
        let cellSize = NSSize(width: charWidth, height: lineHeight)
        guard let icon = imageInfo.image(withCellSize: cellSize, scale: 1),
              imageInfo.data != nil else {
            return
        }
        NSApp.preventWindowOrdering()

        var dragPoint = convert(theEvent.locationInWindow, from: nil)
        let sideMargins = CGFloat(iTermPreferences.sideMargins())
        if charWidth > 0, lineHeight > 0, let dataSource {
            let coord = VT100GridCoordMake(
                Int32((dragPoint.x - sideMargins) / charWidth),
                Int32(dragPoint.y / lineHeight)
            )
            let sca = dataSource.screenCharArray(forLine: coord.y)
            let theLine = sca.line
            if coord.x >= 0,
               coord.x < dataSource.width() {
                let cell = theLine[Int(coord.x)]
                if cell.image != 0 && cell.virtualPlaceholder == 0 && cell.code == imageInfo.code {
                    let pos = GetPositionOfImageInChar(cell)
                    dragPoint = Self.adjustedImageDragPoint(
                        dragPoint: dragPoint,
                        clickedCellCoord: coord,
                        positionInImage: pos,
                        cellSize: cellSize,
                        sideMargins: sideMargins
                    )
                }
            }
        }

        guard let pbItem = imageInfo.pasteboardItem else {
            return
        }
        let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
        dragItem.setDraggingFrame(
            NSRect(x: dragPoint.x, y: dragPoint.y, width: icon.size.width, height: icon.size.height),
            contents: icon
        )
        let draggingSession = beginDraggingSession(with: [dragItem], event: theEvent, source: self)
        draggingSession.animatesToStartingPositionsOnCancelOrFail = true
        draggingSession.draggingFormation = NSDraggingFormation.none
    }

    @objc(swiftDragText:forEvent:)
    func swiftDragText(_ aString: String, for theEvent: NSEvent) {
        let (tmpString, length) = Self.dragTextPreview(for: aString)
        let imageSize = NSSize(width: charWidth * Double(length), height: lineHeight)
        let anImage = NSImage(size: imageSize)
        anImage.lockFocus()
        (tmpString as NSString).draw(
            in: NSRect(x: 0, y: 0, width: imageSize.width, height: imageSize.height),
            withAttributes: nil
        )
        anImage.unlockFocus()

        NSApp.preventWindowOrdering()
        var dragPoint = convert(theEvent.locationInWindow, from: nil)
        dragPoint.x -= imageSize.width / 2

        let pbItem = NSPasteboardItem()
        pbItem.setString(aString, forType: NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier))
        let dragItem = NSDraggingItem(pasteboardWriter: pbItem)
        dragItem.setDraggingFrame(
            NSRect(x: dragPoint.x, y: dragPoint.y, width: anImage.size.width, height: anImage.size.height),
            contents: anImage
        )
        let draggingSession = beginDraggingSession(with: [dragItem], event: theEvent, source: self)
        draggingSession.animatesToStartingPositionsOnCancelOrFail = true
        draggingSession.draggingFormation = NSDraggingFormation.none
    }

    @objc(swiftPerformFindPanelAction:)
    func swiftPerformFindPanelAction(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem,
              let action = NSFindPanelAction(rawValue: UInt(menuItem.tag)) else {
            return
        }
        switch action {
        case .showFindPanel:
            delegate?.textViewShowFindPanel()
        case .selectAll:
            convertMatchesToSelections()
        case .next, .replace, .previous, .replaceAll, .replaceAndFind, .selectAllInSelection, .replaceAllInSelection:
            return
        case .setFindString:
            if let text = Self.findPanelString(
                selectedText: selectedTextWithTrailingWhitespace(),
                mode: iTermFindDriver.mode()
            ) {
                iTermFindPasteboard.sharedInstance().setStringValueUnconditionally(text)
                iTermFindPasteboard.sharedInstance().updateObservers(delegate, internallyGenerated: true)
            }
        @unknown default:
            return
        }
    }

    @objc(swiftUpdateButtonHover:pressed:)
    func swiftUpdateButtonHover(_ locationInWindow: NSPoint, pressed: Bool) {
        let point = convert(locationInWindow, from: nil)
        DLog("updateHover location=\(NSStringFromPoint(locationInWindow)) pressed=\(pressed)")
        var changed = false
        let buttons = terminalButtons ?? []
        var buttonUnderMouse: TerminalButton?
        for button in buttons {
            if NSPointInRect(point, button.desiredFrame) {
                buttonUnderMouse = button
                break
            }
        }
        if buttonUnderMouse == nil {
            buttonUnderMouse = buttonInPillContainer(at: point)
        }

        for button in buttons {
            if button === buttonUnderMouse {
                DLog("mouse is over \(button)")
                if pressed {
                    changed = button.mouseDownInside() || changed
                } else if button.pressed {
                    DLog("button was pressed")
                    button.mouseUp(locationInWindow: locationInWindow)
                    changed = true
                }
            } else {
                if pressed {
                    changed = button.mouseDownOutside() || changed
                } else if button.pressed {
                    DLog("button was pressed")
                    button.mouseUp(locationInWindow: locationInWindow)
                    changed = true
                }
            }
        }
        if updateSuppressedTopRightIndicatorsForMouse(at: point, overButton: buttonUnderMouse != nil) {
            changed = true
        }
        if changed {
            requestDelegateRedraw()
        }
    }
}

// MARK: - Wave 23: Cursor Animation, Debug Overlay, Margin Color, Accessibility, Selection/Copy, Cursor Placement & Drag-Drop

extension PTYTextView {
    // MARK: Cluster 1: Cursor Smear & Slide Animation

    static func shouldAnimateCursorMovement(
        previousFrame: NSRect,
        cursorFrame: NSRect,
        visibleRect: NSRect
    ) -> Bool {
        previousFrame.size.width > 0 &&
            cursorFrame.size.width > 0 &&
            !NSEqualRects(cursorFrame, previousFrame) &&
            NSEqualRects(previousFrame, NSIntersectionRect(previousFrame, visibleRect)) &&
            NSEqualRects(cursorFrame, NSIntersectionRect(cursorFrame, visibleRect))
    }

    enum CursorAnimationKind: Equatable {
        case smoothSlide
        case smear
        case none
    }

    static func cursorAnimationKind(
        smoothSlideEnabled: Bool,
        cursorSupportsSmoothSlide: Bool,
        shouldSmoothSlide: Bool,
        smearPreferred: Bool,
        smearGateOpen: Bool
    ) -> CursorAnimationKind {
        if smoothSlideEnabled && cursorSupportsSmoothSlide && shouldSmoothSlide {
            return .smoothSlide
        }
        if smearPreferred && smearGateOpen {
            return .smear
        }
        return .none
    }

    @objc(swiftSmearCursorIfNeededWithDrawingHelper:legacyView:startedLegacyAnimation:)
    func swiftSmearCursorIfNeeded(
        drawingHelper: iTermTextDrawingHelper,
        legacyView: NSView?,
        startedLegacyAnimation: UnsafeMutablePointer<ObjCBool>?
    ) {
        startedLegacyAnimation?.pointee = false

        // Don't start a new animation while capturing the screenshot for the current one.
        if cursorSlideAnimator.capturingScreenshot {
            return
        }

        let smearPreferred = animateMovement
        let smoothSlideEnabled = cursorSmoothSlide
        let isLegacyPath = (legacyView != nil)

        if !smearPreferred && !smoothSlideEnabled {
            DLog("No cursor animation enabled")
            return
        }
        if !drawingHelper.cursorIsSolidRectangle {
            DLog("Cursor not a solid rectangle")
            previousCursorFrame = .zero
            return
        }
        let cursorFrame = drawingHelper.cursorFrameForSolidRectangle
        let documentVisibleRect = adjustedDocumentVisibleRect(includingTopMargin: true)
        if Self.shouldAnimateCursorMovement(
            previousFrame: previousCursorFrame,
            cursorFrame: cursorFrame,
            visibleRect: documentVisibleRect
        ) {
            var from = previousCursorFrame
            var to = cursorFrame
            from.origin.y -= documentVisibleRect.origin.y
            to.origin.y -= documentVisibleRect.origin.y

            let kind = Self.cursorAnimationKind(
                smoothSlideEnabled: smoothSlideEnabled,
                cursorSupportsSmoothSlide: drawingHelper.cursorSupportsSmoothSlide,
                shouldSmoothSlide: shouldSmoothSlide(from: from, to: to),
                smearPreferred: smearPreferred,
                smearGateOpen: smearGateIsOpen()
            )
            switch kind {
            case .smoothSlide:
                DLog("Using smooth slide animation")
                if isLegacyPath, let legacyView {
                    cursorSlideAnimator.beginLegacyAnimation(
                        from: from,
                        to: to,
                        color: drawingHelper.cursorColor,
                        in: legacyView
                    )
                    startedLegacyAnimation?.pointee = true
                } else {
                    cursorSlideAnimator.beginMetalAnimation(from: from, to: to)
                }
            case .smear:
                delegate?.textViewSmearCursor(from: from, to: to, color: drawingHelper.cursorColor)
            case .none:
                break
            }
        }
        previousCursorFrame = cursorFrame
    }

    // MARK: Cluster 2: Debug Prompt-Mark Overlay

    static func debugRowOutlineRects(
        for range: VT100GridCoordRange,
        width: Int32,
        cellSize: NSSize,
        sideMargin: CGFloat
    ) -> [NSRect] {
        guard range.start.y >= 0, range.end.y >= 0, range.start.y <= range.end.y else {
            return []
        }
        var result: [NSRect] = []
        for y in range.start.y...range.end.y {
            let x0 = (y == range.start.y) ? range.start.x : 0
            let x1 = (y == range.end.y) ? range.end.x : width
            if x1 <= x0 {
                continue
            }
            let r = NSRect(
                x: sideMargin + CGFloat(x0) * cellSize.width,
                y: CGFloat(y) * cellSize.height,
                width: CGFloat(x1 - x0) * cellSize.width,
                height: cellSize.height
            )
            result.append(r.insetBy(dx: 1.0, dy: 1.0))
        }
        return result
    }

    @objc(swiftDrawDebugPromptMarkOverlayInRect:virtualOffset:)
    func swiftDrawDebugPromptMarkOverlay(in rect: NSRect, virtualOffset: CGFloat) {
        guard let dataSource else {
            return
        }
        let visible = drawingHelper.coordRange(for: rect)
        if visible.start.y > visible.end.y {
            return
        }
        let overflow = dataSource.totalScrollbackOverflow()
        var drawnGuids = Set<String>()

        for line in visible.start.y...visible.end.y {
            guard let mark = dataSource.screenMark(onLine: line), mark.isPrompt else {
                continue
            }
            let guid = mark.guid
            if !guid.isEmpty {
                if drawnGuids.contains(guid) {
                    continue
                }
                drawnGuids.insert(guid)
            }

            let prompt = mark.promptRange
            if prompt.start.y >= 0 && prompt.end.y >= 0 && prompt.start.x >= 0 &&
                !VT100GridAbsCoordEquals(prompt.start, prompt.end) {
                swiftDrawDebugRects(
                    forAbsCoordRange: prompt,
                    color: .systemBlue,
                    overflow: overflow,
                    virtualOffset: virtualOffset
                )
            }

            let cmd = mark.commandRange
            if cmd.start.y >= 0 && cmd.end.y >= 0 && cmd.start.x >= 0 {
                swiftDrawDebugRects(
                    forAbsCoordRange: cmd,
                    color: .systemGreen,
                    overflow: overflow,
                    virtualOffset: virtualOffset
                )
            }

            for rcRange in mark.excludedSubranges ?? [] {
                if rcRange.start.status != .valid || rcRange.end.status != .valid {
                    continue
                }
                swiftDrawDebugRects(
                    forAbsCoordRange: rcRange.absRange,
                    color: .systemRed,
                    overflow: overflow,
                    virtualOffset: virtualOffset
                )
            }
        }
    }

    @objc(swiftDrawDebugRectsForAbsCoordRange:color:overflow:virtualOffset:)
    func swiftDrawDebugRects(
        forAbsCoordRange absRange: VT100GridAbsCoordRange,
        color: NSColor,
        overflow: Int64,
        virtualOffset: CGFloat
    ) {
        guard let dataSource else {
            return
        }
        let range = VT100GridCoordRangeFromAbsCoordRange(absRange, overflow)
        let rects = Self.debugRowOutlineRects(
            for: range,
            width: dataSource.width(),
            cellSize: drawingHelper.cellSize,
            sideMargin: CGFloat(iTermPreferences.sideMargins())
        )
        if rects.isEmpty {
            return
        }
        color.set()
        for inset in rects {
            iTermFrameRectWithWidthUsingOperation(inset, 2.0, .sourceOver, virtualOffset)
        }
    }

    // MARK: Cluster 3: Dominant Margin Color, Visible Blocks & Scrollback Overflow

    static func backgroundColorsEqual(_ a: screen_char_t, _ b: screen_char_t) -> Bool {
        guard a.backgroundColorMode == b.backgroundColorMode else {
            return false
        }
        if a.backgroundColorMode != ColorMode24bit.rawValue {
            return a.backgroundColor == b.backgroundColor
        }
        return a.backgroundColor == b.backgroundColor &&
            a.bgGreen == b.bgGreen &&
            a.bgBlue == b.bgBlue
    }

    static func dominantBackgroundColor(
        in values: UnsafePointer<screen_char_t>,
        count numValues: Int,
        threshold minFraction: Double
    ) -> screen_char_t? {
        guard numValues > 0 else {
            return nil
        }
        // Boyer-Moore majority vote: find a candidate occurring > 50% of the time.
        var candidate = screen_char_t()
        var counter = 0
        for i in 0..<numValues {
            if counter == 0 {
                candidate = values[i]
                counter = 1
                continue
            }
            if backgroundColorsEqual(candidate, values[i]) {
                counter += 1
            } else {
                counter -= 1
            }
        }
        // Second pass: confirm required fraction dominance.
        var freq = 0
        for i in 0..<numValues {
            if backgroundColorsEqual(candidate, values[i]) {
                freq += 1
            }
        }
        let threshold = Int(ceil(Double(numValues) * minFraction))
        return freq >= threshold ? candidate : nil
    }

    static func scrollbackOverflowScrollAdjustment(
        visibleRect: NSRect,
        verticalLineScroll: CGFloat,
        scrollbackOverflow: Int
    ) -> (scrollRect: NSRect, canSkipRedraw: Bool) {
        var scrollRect = visibleRect
        scrollRect.origin.y -= verticalLineScroll * CGFloat(scrollbackOverflow)
        if scrollRect.origin.y < 0 {
            scrollRect.origin.y = 0
            return (scrollRect, false)
        }
        return (scrollRect, true)
    }

    @objc(swiftFindDominantBackgroundColorInCharacters:count:threshold:dominantColor:)
    func swiftFindDominantBackgroundColor(
        in values: UnsafePointer<screen_char_t>,
        count: Int32,
        threshold: Double,
        dominantColor: UnsafeMutablePointer<screen_char_t>
    ) -> Bool {
        if let dominant = Self.dominantBackgroundColor(in: values, count: Int(count), threshold: threshold) {
            dominantColor.pointee = dominant
            return true
        }
        return false
    }

    @objc func swiftDesiredMarginColor() -> VT100MarginColor {
        guard let dataSource,
              let widthBuffer = marginColorWidthBuffer,
              let valuesBuffer = marginColorTwiceHeightBuffer else {
            return VT100MarginColor(enabled: false, bgColorCode: 0, bgGreen: 0, bgBlue: 0, bgColorMode: ColorMode(rawValue: 0))
        }
        let width = Int(dataSource.width())
        let height = Int(dataSource.height())
        widthBuffer.length = MemoryLayout<screen_char_t>.stride * (width + 1)
        valuesBuffer.length = MemoryLayout<screen_char_t>.stride * height * 2

        let buffer = widthBuffer.mutableBytes.assumingMemoryBound(to: screen_char_t.self)
        let values = valuesBuffer.mutableBytes.assumingMemoryBound(to: screen_char_t.self)
        let visibleLines = visibleRelativeRange()
        var numValues = 0
        if width > 0 {
            for i in 0..<visibleLines.length {
                let line = Int32(visibleLines.location + i)
                if let chars = dataSource.getLineAt(line, withBuffer: buffer), numValues + 1 < height * 2 {
                    values[numValues] = chars[0]
                    numValues += 1
                    values[numValues] = chars[width - 1]
                    numValues += 1
                }
            }
        }
        if let dominant = Self.dominantBackgroundColor(in: values, count: numValues, threshold: 0.8) {
            return VT100MarginColor(
                enabled: true,
                bgColorCode: Int32(dominant.backgroundColor),
                bgGreen: Int32(dominant.bgGreen),
                bgBlue: Int32(dominant.bgBlue),
                bgColorMode: ColorMode(rawValue: dominant.backgroundColorMode)
            )
        }
        return VT100MarginColor(enabled: false, bgColorCode: 0, bgGreen: 0, bgBlue: 0, bgColorMode: ColorMode(rawValue: 0))
    }

    @objc func swiftSearchForVisibleBlocks() {
        let hadVisibleBlock = haveVisibleBlockState
        var found = false
        let visibleLines = visibleRelativeRange()
        for i in 0..<visibleLines.length {
            let attrs = dataSource?.externalAttributeIndex(forLine: Int32(visibleLines.location + i))?.attributes
            if attrs?[0]?.blockIDList != nil {
                found = true
            }
        }
        haveVisibleBlockState = found
        if hadVisibleBlock != found {
            DLog("Have visible blocks did change")
            delegate?.textViewHaveVisibleBlocksDidChange()
        }
    }

    @objc(swiftHandleScrollbackOverflow:userScroll:)
    func swiftHandleScrollbackOverflow(_ scrollbackOverflow: Int32, userScroll: Bool) {
        selection.scrollbackOverflowDidChange()
        oldSelectionState?.scrollbackOverflowDidChange()

        var canSkipRedraw = false
        if userScroll {
            let lineScroll = enclosingScrollView?.verticalLineScroll ?? 0
            let adjustment = Self.scrollbackOverflowScrollAdjustment(
                visibleRect: visibleRect,
                verticalLineScroll: lineScroll,
                scrollbackOverflow: Int(scrollbackOverflow)
            )
            canSkipRedraw = adjustment.canSkipRedraw
            let previous = enclosingScrollView?.documentVisibleRect ?? .zero
            scrollToVisible(adjustment.scrollRect)
            DLog("handleScrollbackOverflow:\(scrollbackOverflow) visibleRect \(NSStringFromRect(previous)) -> \(NSStringFromRect(adjustment.scrollRect))")
        }

        if !canSkipRedraw {
            requestDelegateRedraw()
        }

        updateNoteFrames()
        updatePortholeFrames()
        findOnPageHelper.overflowAdjustmentDidChange()
        NSAccessibility.post(element: self, notification: .rowCountChanged)
    }

    // MARK: Cluster 4: Accessibility Refresh

    struct AccessibilityRefreshDecision: Equatable {
        let cursorMovedDown: Bool
        let shouldCancelPendingOutput: Bool
        let shouldSchedulePendingOutput: Bool
        let outputAnnouncementPending: Bool
        let shouldPostValueChanged: Bool
        let shouldPostSelectedTextChanged: Bool
        let shouldPostRowColChanged: Bool
        let cursorPositionChanged: Bool
    }

    static func accessibilityRefreshDecision(
        announcedDeletion: Bool,
        oldAbsY: Int64,
        previousRefreshAbsY: Int64,
        absCursorY: Int64,
        oldCursorX: Int32,
        newCursorX: Int32,
        hadPendingOutput: Bool
    ) -> AccessibilityRefreshDecision {
        let cursorMovedDown = !announcedDeletion && previousRefreshAbsY > 0 && absCursorY > previousRefreshAbsY
        var outputPending = hadPendingOutput
        let shouldCancel = outputPending && previousRefreshAbsY > 0 && absCursorY < previousRefreshAbsY
        if shouldCancel {
            outputPending = false
        }
        let shouldSchedule = cursorMovedDown && oldAbsY > 0
        if shouldSchedule {
            outputPending = true
        }
        let cursorPositionChanged = (newCursorX != oldCursorX) || (absCursorY != oldAbsY)
        return AccessibilityRefreshDecision(
            cursorMovedDown: cursorMovedDown,
            shouldCancelPendingOutput: shouldCancel,
            shouldSchedulePendingOutput: shouldSchedule,
            outputAnnouncementPending: outputPending,
            shouldPostValueChanged: !announcedDeletion && !outputPending,
            shouldPostSelectedTextChanged: cursorPositionChanged && !announcedDeletion && !outputPending,
            shouldPostRowColChanged: cursorPositionChanged && !announcedDeletion,
            cursorPositionChanged: cursorPositionChanged
        )
    }

    @objc func swiftRefreshAccessibility() {
        guard let dataSource else {
            return
        }
        let absCursorY = Int64(dataSource.cursorY() - 1) +
            Int64(dataSource.numberOfScrollbackLines()) +
            dataSource.totalScrollbackOverflow()
        let oldAbsY = lastAccessibilityAbsoluteCursorY

        var announcedDeletion = false
        let newCursorX = dataSource.cursorX()
        var newLocatedString: iTermLocatedString?

        if let oldLocated = lastAccessibilityCursorLineLocatedString, oldAbsY == absCursorY {
            let currentLocated = accessibilityLocatedStringForCursorLine()
            newLocatedString = currentLocated
            if let deletedText = accessibilityDetectDeletion(
                oldCursorX: lastAccessibilityCursorX,
                newCursorX: newCursorX,
                oldLocatedString: oldLocated,
                newLocatedString: currentLocated
            ) {
                accessibilityAnnounceDeletedText(deletedText)
                announcedDeletion = true
            }
        }

        let decision = Self.accessibilityRefreshDecision(
            announcedDeletion: announcedDeletion,
            oldAbsY: oldAbsY,
            previousRefreshAbsY: accessibilityPreviousRefreshAbsY,
            absCursorY: absCursorY,
            oldCursorX: lastAccessibilityCursorX,
            newCursorX: newCursorX,
            hadPendingOutput: accessibilityPendingOutputStartAbsY != nil
        )

        if decision.shouldCancelPendingOutput {
            NSObject.cancelPreviousPerformRequests(
                withTarget: self,
                selector: #selector(accessibilityAnnounceNewOutputAfterSettle),
                object: nil
            )
            accessibilityClearPendingOutputState()
        }

        if decision.shouldSchedulePendingOutput {
            if accessibilityPendingOutputStartAbsY == nil {
                accessibilityPendingOutputStartAbsY = NSNumber(value: oldAbsY)
                accessibilityPendingOutputCursorLineString = lastAccessibilityCursorLineLocatedString?.string
            }
            NSObject.cancelPreviousPerformRequests(
                withTarget: self,
                selector: #selector(accessibilityAnnounceNewOutputAfterSettle),
                object: nil
            )
            perform(#selector(accessibilityAnnounceNewOutputAfterSettle), with: nil, afterDelay: 0.15)
        }

        if decision.shouldPostValueChanged {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }

        if decision.cursorPositionChanged {
            if decision.shouldPostSelectedTextChanged {
                NSAccessibility.post(element: self, notification: .selectedTextChanged)
            }
            if decision.shouldPostRowColChanged {
                NSAccessibility.post(element: self, notification: .selectedRowsChanged)
                NSAccessibility.post(element: self, notification: .selectedColumnsChanged)
            }
            lastAccessibilityCursorX = newCursorX
            lastAccessibilityAbsoluteCursorY = absCursorY
            accessibilityUpdateUAZoomFocusForCurrentCursor()
        }

        lastAccessibilityCursorLineLocatedString = newLocatedString ?? accessibilityLocatedStringForCursorLine()
        accessibilityPreviousRefreshAbsY = absCursorY
    }

    // MARK: Cluster 5: Selection Null-Trimming, Endpoint Movement & Copy

    static func shouldTrimCell(code: unichar, isComplex: Bool, isImage: Bool, trimSpaces: Bool) -> Bool {
        if isComplex || isImage {
            return false
        }
        return code == 0 ||
            code == unichar(DWL_SPACER) ||
            (trimSpaces && (code == unichar(0x20) || code == unichar(0x09) || code == unichar(TAB_FILLER)))
    }

    struct SelectionEndpointAdjustment: Equatable {
        let x: Int32
        let y: Int32
        let completingPreviousLine: Bool
        let shouldConvertVisualToLogical: Bool
    }

    static func adjustedSelectionEndpoint(
        x: Int32,
        y: Int32,
        locationInTextView: NSPoint,
        sideMargins: CGFloat,
        liveRangeStartY: Int32,
        width: Int32,
        numberOfLines: Int32,
        liveRangeIsVisual: Bool
    ) -> SelectionEndpointAdjustment {
        var newX = x
        var newY = y
        var completingPreviousLine = false
        if locationInTextView.y == 0 {
            newX = 0
            newY = 0
        } else if locationInTextView.x < sideMargins && liveRangeStartY < newY {
            completingPreviousLine = true
            newX = width
            newY -= 1
        }
        if newY >= numberOfLines {
            newY = numberOfLines - 1
        }
        let shouldConvert = !completingPreviousLine &&
            newY >= 0 && newY < numberOfLines &&
            !liveRangeIsVisual &&
            newX >= 0 && newX < width
        return SelectionEndpointAdjustment(
            x: newX,
            y: newY,
            completingPreviousLine: completingPreviousLine,
            shouldConvertVisualToLogical: shouldConvert
        )
    }

    static func shouldDisallowCopyEmptyString(disallowSetting: Bool, length: Int) -> Bool {
        disallowSetting && length == 0
    }

    @objc(swiftRangeByTrimmingNullsFromRange:trimSpaces:)
    func swiftRangeByTrimmingNulls(from range: VT100GridCoordRange, trimSpaces: Bool) -> VT100GridCoordRange {
        guard let dataSource else {
            return range
        }
        var result = range
        let width = dataSource.width()
        var lineY = result.start.y
        var line = dataSource.screenCharArray(forLine: lineY).line

        while !VT100GridCoordEquals(result.start, range.end) {
            if lineY != result.start.y {
                lineY = result.start.y
                line = dataSource.screenCharArray(forLine: lineY).line
            }
            let cell = line[Int(result.start.x)]
            if Self.shouldTrimCell(
                code: cell.code,
                isComplex: cell.complexChar != 0,
                isImage: cell.image != 0,
                trimSpaces: trimSpaces
            ) {
                result.start.x += 1
                if result.start.x == width {
                    result.start.x = 0
                    result.start.y += 1
                }
            } else {
                break
            }
        }

        while !VT100GridCoordEquals(result.end, result.start) {
            var x = result.end.x - 1
            var y = result.end.y
            if x < 0 {
                x = width - 1
                y = result.end.y - 1
            }
            if lineY != y {
                lineY = y
                line = dataSource.screenCharArray(forLine: y).line
            }
            let cell = line[Int(x)]
            if Self.shouldTrimCell(
                code: cell.code,
                isComplex: cell.complexChar != 0,
                isImage: cell.image != 0,
                trimSpaces: trimSpaces
            ) {
                result.end = VT100GridCoordMake(x, y)
            } else {
                break
            }
        }

        return result
    }

    @objc(swiftMoveSelectionEndpointToX:Y:locationInTextView:)
    func swiftMoveSelectionEndpoint(toX x: Int32, y: Int32, locationInTextView: NSPoint) -> Bool {
        guard selection.live, let dataSource else {
            return false
        }
        let width = dataSource.width()
        let numberOfLines = dataSource.numberOfLines()
        let liveRange = selection.liveRange
        let adjustment = Self.adjustedSelectionEndpoint(
            x: x,
            y: y,
            locationInTextView: locationInTextView,
            sideMargins: CGFloat(iTermPreferences.sideMargins()),
            liveRangeStartY: Int32(liveRange.coordRange.start.y),
            width: width,
            numberOfLines: numberOfLines,
            liveRangeIsVisual: selection.liveRangeIsVisual
        )
        var targetX = adjustment.x
        let targetY = adjustment.y
        if adjustment.shouldConvertVisualToLogical {
            targetX = logicalCoord(forVisualCoord: VT100GridCoordMake(targetX, targetY)).x
        }
        let hasColumnWindow = liveRange.columnWindow.location > 0 || liveRange.columnWindow.length < width
        if hasColumnWindow && !VT100GridRangeContains(liveRange.columnWindow, targetX) {
            selection.clearColumnWindowForLive()
        }
        return selection.moveEndpoint(
            to: VT100GridAbsCoordMake(targetX, Int64(targetY) + dataSource.totalScrollbackOverflow())
        )
    }

    @objc(swiftCopySelection:)
    func swiftCopySelection(_ selection: iTermSelection) {
        if selectionIsBig(selection) {
            asynchronouslyVendSelectedText(
                with: .plainText,
                cappedAtSize: INT_MAX,
                minimumLineNumber: 0,
                selection: selection
            )
            return
        }
        let copyStr = selectedText(in: selection)
        _ = swiftCopyString(copyStr)
        if let copyStr {
            JSONPrettyPrinter.promoteIfJSON(string: copyStr) { [weak self] in
                self?.delegate?.textViewShowJSONPromotion()
            }
        }
    }

    @objc(swiftCopyString:)
    func swiftCopyString(_ copyString: String?) -> Bool {
        if Self.shouldDisallowCopyEmptyString(
            disallowSetting: iTermAdvancedSettingsModel.disallowCopyEmptyString(),
            length: copyString?.count ?? 0
        ) {
            DLog("Disallow copying empty string")
            return false
        }
        if let copyString {
            let pboard = NSPasteboard.general
            pboard.declareTypes([.string], owner: self)
            pboard.setString(copyString, forType: .string)
        }
        PasteboardHistory.sharedInstance().save(copyString)
        return true
    }

    @objc(swiftCopyData:)
    func swiftCopyData(_ data: Data) -> Bool {
        if let maybeString = String(data: data, encoding: .utf8) {
            return swiftCopyString(maybeString)
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: NSPasteboard.PasteboardType("public.data"))
        return true
    }

    @objc(swiftCopySelectionWithStyles:)
    func swiftCopySelectionWithStyles(_ selection: iTermSelection) {
        if selectionIsBig(selection) {
            asynchronouslyVendSelectedText(
                with: .attributed,
                cappedAtSize: INT_MAX,
                minimumLineNumber: 0,
                selection: selection
            )
            return
        }
        let pboard = NSPasteboard.general
        let copyAttributedString = selectedAttributedText(withPad: false, selection: selection)
        if Self.shouldDisallowCopyEmptyString(
            disallowSetting: iTermAdvancedSettingsModel.disallowCopyEmptyString(),
            length: copyAttributedString?.length ?? 0
        ) {
            DLog("Disallow copying empty string")
            return
        }
        var types: [NSPasteboard.PasteboardType] = []
        if copyAttributedString != nil {
            types.append(.rtf)
        }
        pboard.declareTypes(types, owner: self)
        if let copyAttributedString {
            pboard.clearContents()
            pboard.writeObjects([copyAttributedString])
        }
        PasteboardHistory.sharedInstance().save(copyAttributedString?.string)
    }

    @objc(swiftCopySelectionWithControlSequences:)
    func swiftCopySelectionWithControlSequences(_ selection: iTermSelection) {
        if selectionIsBig(selection) {
            asynchronouslyVendSelectedText(
                with: .withControlSequences,
                cappedAtSize: INT_MAX,
                minimumLineNumber: 0,
                selection: selection
            )
            return
        }
        let copyStr = selectedText(
            with: .withControlSequences,
            cappedAtSize: -1,
            minimumLineNumber: 0,
            timestamps: false,
            selection: selection
        ) as? String
        if Self.shouldDisallowCopyEmptyString(
            disallowSetting: iTermAdvancedSettingsModel.disallowCopyEmptyString(),
            length: copyStr?.count ?? 0
        ) {
            DLog("Disallow copying empty string")
            return
        }
        if let copyStr {
            let pboard = NSPasteboard.general
            pboard.declareTypes([.string], owner: self)
            pboard.setString(copyStr, forType: .string)
        }
        PasteboardHistory.sharedInstance().save(copyStr)
    }

    // MARK: Cluster 6: Mark Highlight & Cursor Placement

    static func shouldMoveHorizontallyBeforeVerticalCursorPlacement(
        cursorX: Int32,
        targetX: Int32
    ) -> Bool {
        cursorX > targetX
    }

    static func verticalCursorStepCount(cursorY: Int32, targetY: Int32) -> Int32 {
        targetY - cursorY
    }

    @objc(swiftHighlightMarkOnLine:hasErrorCode:)
    func swiftHighlightMark(onLine line: Int32, hasErrorCode: Bool) {
        guard let dataSource else {
            return
        }
        let y = CGFloat(line) * lineHeight + frame.minY
        guard let highlightingView = makeHighlightRowView(
            withFrame: NSRect(x: 0, y: y, width: frame.size.width, height: lineHeight)
        ) else {
            return
        }
        highlightingView.wantsLayer = true
        enclosingScrollView?.documentView?.addSubview(highlightingView)

        highlightingView.layer?.backgroundColor = hasErrorCode ? NSColor.red.cgColor : NSColor.blue.cgColor
        highlightingView.layer?.isOpaque = false
        highlightingView.layer?.opacity = 0.75

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            highlightingView.removeFromSuperview()
        }
        let duration = PTYTextViewHighlightLineAnimationDuration
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0.75
        animation.toValue = 0.0
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.isRemovedOnCompletion = false
        animation.fillMode = .forwards
        highlightingView.layer?.add(animation, forKey: "opacity")
        CATransaction.commit()

        let entry = makeAndAddHighlightedRow(
            withAbsoluteLineNumber: dataSource.totalScrollbackOverflow() + Int64(line),
            success: !hasErrorCode
        )
        delegate?.textViewDidHighlightMark()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.removeHighlightedRow(entry)
        }
    }

    @objc(swiftMoveCursorHorizontallyTo:from:)
    func swiftMoveCursorHorizontally(to target: VT100GridCoord, from cursor: VT100GridCoord) -> VT100GridCoord {
        guard let dataSource,
              let terminalOutput = dataSource.terminalOutput() else {
            return cursor
        }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        var resolvedTarget = target
        if extractor.haveDoubleWidthExtension(at: resolvedTarget) {
            resolvedTarget = extractor.predecessor(of: VT100GridCoordMake(resolvedTarget.x + 1, resolvedTarget.y))
        }
        var current = cursor
        let initialOrder = VT100GridCoordOrder(current, resolvedTarget)
        var stringToSend = ""
        let rightArrow = terminalOutput.keyArrowRight(0).flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
        let leftArrow = terminalOutput.keyArrowLeft(0).flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
        while !extractor.coord(current, isEqualTo: resolvedTarget) {
            let before = current
            switch initialOrder {
            case .orderedAscending:
                stringToSend.append(rightArrow)
                current = extractor.successor(of: current)
            case .orderedDescending:
                stringToSend.append(leftArrow)
                current = extractor.predecessor(of: current)
            case .orderedSame:
                break
            @unknown default:
                break
            }
            if VT100GridCoordEquals(before, current) {
                break
            }
        }
        delegate?.writeString(withLatin1Encoding: stringToSend)
        return current
    }

    @objc(swiftPlaceCursorOnCurrentLineWithEvent:verticalOk:)
    func swiftPlaceCursorOnCurrentLine(with event: NSEvent, verticalOk: Bool) {
        guard let dataSource,
              let terminalOutput = dataSource.terminalOutput() else {
            return
        }
        let clickPt = clickPoint(event, allowRightMarginOverflow: false)
        let target = VT100GridCoordMake(Int32(clickPt.x), Int32(clickPt.y))
        var cursor = VT100GridCoordMake(
            dataSource.cursorX() - 1,
            Int32(dataSource.absoluteLineNumberOfCursor() - dataSource.totalScrollbackOverflow())
        )
        if !verticalOk {
            _ = swiftMoveCursorHorizontally(to: target, from: cursor)
            return
        }
        if Self.shouldMoveHorizontallyBeforeVerticalCursorPlacement(cursorX: cursor.x, targetX: target.x) {
            cursor = swiftMoveCursorHorizontally(to: VT100GridCoordMake(target.x, cursor.y), from: cursor)
        }
        let steps = Self.verticalCursorStepCount(cursorY: cursor.y, targetY: target.y)
        if steps < 0 {
            let upArrow = terminalOutput.keyArrowUp(0).flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
            for _ in 0..<(-steps) {
                delegate?.writeString(withLatin1Encoding: upArrow)
                cursor.y -= 1
            }
        } else if steps > 0 {
            let downArrow = terminalOutput.keyArrowDown(0).flatMap { String(data: $0, encoding: .isoLatin1) } ?? ""
            for _ in 0..<steps {
                delegate?.writeString(withLatin1Encoding: downArrow)
                cursor.y += 1
            }
        }
        if cursor.x != target.x {
            _ = swiftMoveCursorHorizontally(to: target, from: cursor)
        }
    }

    // MARK: Cluster 7: Drag-Drop & Print

    enum FileDropAction: Equatable {
        case upload
        case pastePaths(cdToDirectory: Bool)
        case showRemotePasteOptions
        case pasteText(cdToDirectory: Bool)
        case reject
    }

    static func fileDropAction(
        dragOperation: NSDragOperation,
        hasFileURLType: Bool,
        fileCount: Int,
        optionKeyHeld: Bool,
        isOnLocalhost: Bool
    ) -> FileDropAction {
        guard !dragOperation.intersection([.copy, .generic, .link]).isEmpty else {
            return .reject
        }
        if hasFileURLType && fileCount > 0 {
            if optionKeyHeld {
                return .upload
            }
            if isOnLocalhost {
                return .pastePaths(cdToDirectory: dragOperation == .generic)
            }
            return .showRemotePasteOptions
        }
        return .pasteText(cdToDirectory: dragOperation == .generic)
    }

    @objc(swiftUploadFilenamesOnPasteboard:location:)
    func swiftUploadFilenames(on pasteboard: NSPasteboard, location windowDropPoint: NSPoint) -> Bool {
        let types = pasteboard.types ?? []
        let dropPoint = convert(windowDropPoint, from: nil)
        let dropLine = Int32(dropPoint.y / lineHeight)
        guard let dropScpPath = dataSource?.scpPath(forFile: "", onLine: dropLine),
              types.contains(.fileURL),
              let filenames = pasteboard.filenamesOnPasteboard(withShellEscaping: false, forPaste: false),
              !filenames.isEmpty else {
            return false
        }
        if !(window is NSPanel) {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        window?.makeKeyAndOrderFront(nil)
        perform(#selector(maybeUpload(_:)), with: [filenames, dropScpPath], afterDelay: 0)
        return true
    }

    @objc(swiftPerformDragOperation:)
    func swiftPerformDragOperation(_ sender: NSDraggingInfo) -> Bool {
        updateFileDropTargets(atWindowPoint: .zero, visible: false)
        let draggingPasteboard = sender.draggingPasteboard
        let dragOperation = sender.draggingSourceOperationMask
        let types = draggingPasteboard.types ?? []
        let hasFileURLType = types.contains(.fileURL)
        let filenames = hasFileURLType
            ? (draggingPasteboard.filenamesOnPasteboard(withShellEscaping: false, forPaste: false) ?? [])
            : []
        let action = Self.fileDropAction(
            dragOperation: dragOperation,
            hasFileURLType: hasFileURLType,
            fileCount: filenames.count,
            optionKeyHeld: NSEvent.modifierFlags.contains(.option),
            isOnLocalhost: delegate?.textViewIsOnLocalhost() ?? false
        )
        switch action {
        case .upload:
            RLog("Option key held, uploading \(filenames.count) files")
            return swiftUploadFilenames(on: draggingPasteboard, location: sender.draggingLocation)
        case .pastePaths(let cdToDirectory):
            RLog("On localhost, pasting \(filenames.count) file paths directly")
            return swiftPasteValues(on: draggingPasteboard, cdToDirectory: cdToDirectory)
        case .showRemotePasteOptions:
            RLog("On remote host, showing paste options for \(filenames.count) dropped files")
            let stringFilenames = filenames.compactMap { $0 as? String }
            delegate?.textViewShowPasteOptions(forDroppedFiles: stringFilenames)
            return true
        case .pasteText(let cdToDirectory):
            RLog("No files, pasting text values")
            return swiftPasteValues(on: draggingPasteboard, cdToDirectory: cdToDirectory)
        case .reject:
            RLog("Drag/drop Failing")
            return false
        }
    }

    @objc(swiftPrintSender:)
    func swiftPrint(_ sender: Any?) {
        let tag = (sender as AnyObject?)?.tag ?? 0
        switch tag {
        case 0:
            guard let dataSource else {
                return
            }
            let visible = enclosingScrollView?.documentVisibleRect ?? .zero
            let first = Int32(visible.minY / lineHeight)
            let count = Int32(visible.height / lineHeight)
            let range = VT100GridCoordRangeMake(0, first, dataSource.width(), first + count - 1)
            printContent(content(in: range, attributes: true, timestamps: false))
        case 1:
            printContent(selectedAttributedText(withPad: false))
        case 2:
            printContent(content(withAttributes: true, timestamps: false))
        default:
            break
        }
    }
}

// MARK: - Wave 27 Extracted Policies & Methods
enum PTYTextViewScrollRangeAction: Equatable {
    case none
    case center(Int32)
    case scrollByLines(Int32)
}

enum PTYTextViewIMEInvalidationAction: Equatable {
    case skip
    case fullRedraw
    case partialRect(NSRect)
}

extension PTYTextView {
    // MARK: - Pure Static Policies

    static func visibleRelativeRange(visibleOriginY: CGFloat,
                                     lineHeight: CGFloat,
                                     screenHeight: Int32) -> NSRange {
        if lineHeight < 1 {
            return NSRange(location: NSNotFound, length: 0)
        }
        var ok: ObjCBool = false
        let firstVisibleLine = iTermSafeDivisionToInteger(Double(visibleOriginY), Double(lineHeight), &ok)
        if !ok.boolValue || firstVisibleLine < 0 {
            return NSRange(location: NSNotFound, length: 0)
        }
        let height = Int(screenHeight)
        it_assert(firstVisibleLine < Int.max - height, "Addition would overflow: \(firstVisibleLine) + \(height)")
        let lastVisibleLine = firstVisibleLine + height
        let length = max(0, lastVisibleLine - firstVisibleLine)
        return NSRange(location: firstVisibleLine, length: length)
    }

    static func scrollRangeAction(desiredRange: VT100GridRange,
                                  visibleRange: NSRange,
                                  rangeOfVisibleLines: VT100GridRange,
                                  screenHeight: Int32) -> PTYTextViewScrollRangeAction {
        if visibleRange.location == NSNotFound {
            return .none
        }
        let desired = NSRange(location: Int(desiredRange.location), length: Int(desiredRange.length))
        if NSIntersectionRange(desired, visibleRange).length == min(desired.length, visibleRange.length) {
            return .none
        }
        if desiredRange.length < screenHeight {
            return .center(desiredRange.location + desiredRange.length / 2)
        }
        let currentBottomLine = rangeOfVisibleLines.location + rangeOfVisibleLines.length
        let desiredBottomLine = desiredRange.location + desiredRange.length
        return .scrollByLines(desiredBottomLine - currentBottomLine)
    }

    static func shouldUpdateCharacterWidth(currentCharWidth: CGFloat,
                                           newCharWidth: CGFloat,
                                           currentUnspacedWidth: CGFloat,
                                           newUnspacedWidth: CGFloat) -> Bool {
        return abs(currentCharWidth - newCharWidth) > 0.001 ||
            abs(currentUnspacedWidth - newUnspacedWidth) > 0.001
    }

    static func imeInvalidationAction(screenWidth: Int32,
                                      imeLines: Int32,
                                      topRow: Int32,
                                      sideMargins: CGFloat,
                                      charWidth: CGFloat,
                                      lineHeight: CGFloat,
                                      priorRect: NSRect) -> (action: PTYTextViewIMEInvalidationAction, nextPriorRect: NSRect) {
        if screenWidth == 0 {
            return (.skip, priorRect)
        }
        if imeLines == 0 {
            return (.fullRedraw, .zero)
        }
        let imeRect = NSRect(
            x: sideMargins,
            y: CGFloat(topRow) * lineHeight,
            width: CGFloat(screenWidth) * charWidth,
            height: CGFloat(imeLines) * lineHeight
        )
        if !priorRect.isEmpty && !imeRect.contains(priorRect) {
            return (.fullRedraw, imeRect)
        }
        return (.partialRect(imeRect), imeRect)
    }

    static func pillButtonIndex(relativeX: CGFloat,
                                buttonCount: Int,
                                dividerXPositions: [CGFloat]) -> Int? {
        guard buttonCount > 0 else {
            return nil
        }
        if buttonCount == 1 {
            return 0
        }
        for i in 0..<min(dividerXPositions.count, buttonCount) {
            if relativeX < dividerXPositions[i] {
                return i
            }
        }
        return buttonCount - 1
    }

    static func scrollerKnobStyle(isBackgroundDark: Bool,
                                  isAppearanceDark: Bool) -> NSScroller.KnobStyle {
        if isBackgroundDark {
            return .light
        }
        return isAppearanceDark ? .dark : .default
    }

    static func scrollerAppearanceName(backgroundDeterminesWindowDecoration: Bool,
                                       isBackgroundDark: Bool) -> NSAppearance.Name? {
        guard backgroundDeterminesWindowDecoration else {
            return nil
        }
        return isBackgroundDark ? .darkAqua : .aqua
    }

    static func bottomExcessHeight(contentHeight: CGFloat,
                                   topBottomMargins: CGFloat,
                                   lineHeight: CGFloat) -> Double {
        let heightWithoutMargins = contentHeight - topBottomMargins * 2
        let rows = Int(heightWithoutMargins / lineHeight)
        let heightOfTextRows = Double(rows) * Double(lineHeight)
        let visibleHeightExceptTopMargin = Double(heightWithoutMargins + topBottomMargins)
        return max(visibleHeightExceptTopMargin - heightOfTextRows, Double(topBottomMargins))
    }

    static func uploadConfirmationMessage(files: [String],
                                          useSSHIntegration: Bool,
                                          username: String,
                                          hostname: String,
                                          path: String) -> String? {
        guard !files.isEmpty else {
            return nil
        }
        let verb = useSSHIntegration ? "copy" : "scp"
        if files.count == 1 {
            return "OK to \(verb)\n\(files.joined(separator: ", "))\nto\n\(username)@\(hostname):\(path)?"
        }
        return "OK to \(verb) the following files:\n\(files.joined(separator: ", "))\n\nto\n\(username)@\(hostname):\(path)?"
    }

    static func isValidServiceRequestor(sendType: String?,
                                        returnType: String?,
                                        hasSelection: Bool,
                                        selectionLength: Int64,
                                        screenWidth: Int32) -> Bool {
        let stringType = NSPasteboard.PasteboardType.string.rawValue
        if let returnType, returnType != stringType {
            return false
        }
        if let sendType {
            if sendType != stringType || !hasSelection || selectionLength > 10000 * Int64(screenWidth) {
                return false
            }
        }
        return true
    }

    static func unionScreenFrame(windowFrame: NSRect, screenFrames: [NSRect]) -> NSRect {
        var frame = NSRect.zero
        for screenFrame in screenFrames where windowFrame.intersects(screenFrame) {
            frame = frame.union(screenFrame)
        }
        return frame == .zero ? windowFrame : frame
    }

    static func isLegacyCommandEnterFullScreenEvent(charactersIgnoringModifiers: String?,
                                                    modifierFlags: NSEvent.ModifierFlags,
                                                    toggleFullScreenHasCmdEnterShortcut: Bool) -> Bool {
        guard !toggleFullScreenHasCmdEnterShortcut,
              charactersIgnoringModifiers == "\r" else {
            return false
        }
        let mask: NSEvent.ModifierFlags = [.control, .command, .shift, .option]
        return modifierFlags.intersection(mask) == .command
    }

    static func shouldBackspaceForReplacementRange(rangeMax: Int,
                                                   cursorMax: Int,
                                                   softAlternateScreenMode: Bool,
                                                   experimentalKeyHandling: Bool,
                                                   enableCharacterAccentMenu: Bool) -> Bool {
        guard rangeMax == cursorMax else {
            return false
        }
        if softAlternateScreenMode && !experimentalKeyHandling && !enableCharacterAccentMenu {
            return false
        }
        return true
    }

    // MARK: - Cluster 1: Viewport, Backing Scale, IME, Mouse/Pill, Scroller, Font

    @objc func swiftVisibleRelativeRange() -> NSRange {
        guard let dataSource else {
            return NSRange(location: NSNotFound, length: 0)
        }
        let visibleRect = enclosingScrollView?.documentVisibleRect ?? .zero
        return Self.visibleRelativeRange(
            visibleOriginY: visibleRect.origin.y,
            lineHeight: lineHeight,
            screenHeight: dataSource.height()
        )
    }

    @objc(swiftScrollLineNumberRangeIntoView:)
    func swiftScrollLineNumberRange(intoView range: VT100GridRange) {
        guard let dataSource else { return }
        let action = Self.scrollRangeAction(
            desiredRange: range,
            visibleRange: swiftVisibleRelativeRange(),
            rangeOfVisibleLines: rangeOfVisibleLines,
            screenHeight: dataSource.height()
        )
        switch action {
        case .none:
            return
        case .center(let line):
            scroll(toCenterLine: line)
        case .scrollByLines(let dy):
            scroll(by: (enclosingScrollView?.verticalLineScroll ?? 0) * CGFloat(dy))
        }
        cancelMomentumScroll()
        lockScroll()
    }

    @objc(swiftScrollLineNumberRangeToTop:)
    func swiftScrollLineNumberRange(toTop range: VT100GridRange) {
        let visibleRange = swiftVisibleRelativeRange()
        if visibleRange.location == NSNotFound || visibleRange.location == Int(range.location) {
            return
        }
        scrollLine(toTop: range.location)
        cancelMomentumScroll()
        lockScroll()
    }

    @objc func swiftUpdateCharacterWidthForBackingScaleIfNeeded() {
        guard window != nil,
              let fontTable,
              charWidth > 0,
              lineHeight > 0,
              horizontalSpacing > 0,
              verticalSpacing > 0 else {
            return
        }
        let scale = characterWidthScaleValue()
        let unspacedSize = PTYTextView.charSize(
            for: fontTable.fontForCharacterSizeCalculations,
            horizontalSpacing: 1.0,
            verticalSpacing: 1.0,
            scale: scale
        )
        let spacedSize = PTYTextView.charSize(
            for: fontTable.fontForCharacterSizeCalculations,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing,
            scale: scale
        )
        if Self.shouldUpdateCharacterWidth(
            currentCharWidth: charWidth,
            newCharWidth: spacedSize.width,
            currentUnspacedWidth: charWidthWithoutSpacing,
            newUnspacedWidth: unspacedSize.width
        ) {
            charWidthWithoutSpacingValue = unspacedSize.width
            setCharWidthValue(spacedSize.width)
            didUpdateFont()
        }
    }

    @objc func swiftInvalidateInputMethodEditorRect() {
        guard let dataSource else { return }
        let imeLines = inputMethodLayout?.occupiedRows ?? 0
        let topRow = dataSource.cursorY() - 1 + dataSource.numberOfLines() - dataSource.height()
        let decision = Self.imeInvalidationAction(
            screenWidth: dataSource.width(),
            imeLines: Int32(imeLines),
            topRow: topRow,
            sideMargins: CGFloat(iTermPreferences.sideMargins()),
            charWidth: charWidth,
            lineHeight: lineHeight,
            priorRect: lastInvalidatedIMERect
        )
        lastInvalidatedIMERect = decision.nextPriorRect
        switch decision.action {
        case .skip:
            return
        case .fullRedraw:
            requestDelegateRedraw()
        case .partialRect(let rect):
            requestDelegateRedraw(in: self.rect(withHalo: rect))
        }
    }

    @objc func swiftWantsMouseMovementEvents() -> Bool {
        if iTermApplication.shared().it_modifierFlags.contains(.command) {
            DLog("cmd pressed so track mouse moved")
            return true
        }
        if hasUnderline {
            DLog("have underline so track mouse moved")
            return true
        }
        if haveVisibleBlockState {
            DLog("Have visible blocks")
            return true
        }
        if hasTerminalButtonsFlag {
            DLog("Have terminal buttons")
            return true
        }
        return mouseHandlerWantsMovementEvents || hasTerminalButtonsFlag
    }

    @objc(swiftButtonInPillContainerAtPoint:)
    func swiftButtonInPillContainer(at point: NSPoint) -> TerminalButton? {
        for pillInfo in drawingHelper.buttonPillInfos() ?? [] {
            let hitTestRect = pillInfo.rect.insetBy(dx: 0, dy: -4)
            guard hitTestRect.contains(point) else {
                continue
            }
            let relativeX = point.x - pillInfo.rect.origin.x
            let dividers = pillInfo.dividerXPositions.map { CGFloat($0.doubleValue) }
            if let index = Self.pillButtonIndex(
                relativeX: relativeX,
                buttonCount: pillInfo.buttons.count,
                dividerXPositions: dividers
            ) {
                return pillInfo.buttons[index]
            }
        }
        return nil
    }

    @objc func swiftUpdateScrollerForBackgroundColor() {
        let scroller = delegate?.textViewVerticalScroller()
        let backgroundColor = colorMap?.color(forKey: kColorMapBackground)
        let isDark = backgroundColor?.isDark ?? false
        scroller?.knobStyle = Self.scrollerKnobStyle(
            isBackgroundDark: isDark,
            isAppearanceDark: effectiveAppearance.it_isDark
        )
        let appearanceName = Self.scrollerAppearanceName(
            backgroundDeterminesWindowDecoration: delegate?.textViewTerminalBackgroundColorDeterminesWindowDecorationColor() ?? false,
            isBackgroundDark: isDark
        )
        scroller?.appearance = appearanceName.flatMap(NSAppearance.init(named:))
    }

    @objc func swiftExcess() -> Double {
        return Self.bottomExcessHeight(
            contentHeight: scrollContentSize().size.height,
            topBottomMargins: CGFloat(iTermPreferences.topBottomMargins()),
            lineHeight: lineHeight
        )
    }

    @objc(swiftSetFontTable:horizontalSpacing:verticalSpacing:)
    func swiftSetFontTable(_ fontTable: FontTable,
                           horizontalSpacing: CGFloat,
                           verticalSpacing: CGFloat) {
        if self.fontTable != nil {
            NotificationCenter.default.post(name: .PTYTextViewWillChangeFont, object: self)
        }
        let scale = characterWidthScaleValue()
        let unspacedSize = PTYTextView.charSize(
            for: fontTable.fontForCharacterSizeCalculations,
            horizontalSpacing: 1.0,
            verticalSpacing: 1.0,
            scale: scale
        )
        let spacedSize = PTYTextView.charSize(
            for: fontTable.fontForCharacterSizeCalculations,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing,
            scale: scale
        )
        charWidthWithoutSpacingValue = unspacedSize.width
        charHeightWithoutSpacingValue = unspacedSize.height
        horizontalSpacingValue = horizontalSpacing
        verticalSpacingValue = verticalSpacing
        setCharWidthValue(spacedSize.width)
        setLineHeightValue(spacedSize.height)
        setBackingFontTable(fontTable)
        didUpdateFont()
    }

    @objc func swiftDidUpdateFont() {
        updateMarkedTextAttributes()
        enclosingScrollView?.lineScroll = lineHeight
        enclosingScrollView?.pageScroll = 2 * lineHeight
        updateNoteFrames()
        updatePortholeFrames()
        delegate?.textViewFontDidChange()
        refresh()
        requestDelegateRedraw()
    }

    // MARK: - Cluster 2: Upload, Text Input, Find-on-Page, Services, Find Cursor

    @objc(swiftConfirmUploadOfFiles:toPath:)
    func swiftConfirmUpload(ofFiles files: [String], toPath path: SCPPath) -> Bool {
        let useSSHIntegration = delegate?.textViewCanUploadOverSSHIntegration(to: path) ?? false
        guard let text = Self.uploadConfirmationMessage(
            files: files,
            useSSHIntegration: useSSHIntegration,
            username: path.username ?? "",
            hostname: path.hostname ?? "",
            path: path.path ?? ""
        ) else {
            return false
        }
        let alert = NSAlert()
        alert.messageText = text
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.layout()
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc(swiftFirstRectForCharacterRange:actualRange:)
    func swiftFirstRect(forCharacterRange theRange: NSRange,
                        actualRange: NSRangePointer?) -> NSRect {
        guard let dataSource else {
            actualRange?.pointee = theRange
            return .zero
        }
        let width = Int64(dataSource.width())
        if width <= 0 {
            actualRange?.pointee = theRange
            return .zero
        }
        let absRange = absCoordRange(for: theRange)
        let overflow = dataSource.totalScrollbackOverflow()
        let y = Int32(absRange.start.y - overflow - Int64(dataSource.numberOfScrollbackLines()))
        let x = absRange.start.x
        let firstLineLength = min(theRange.length, Int(width) - Int(x))
        var rect = NSRect(
            x: CGFloat(x) * charWidth + CGFloat(iTermPreferences.sideMargins()),
            y: CGFloat(y + dataSource.numberOfLines() - dataSource.height() + 1) * lineHeight,
            width: charWidth * CGFloat(firstLineLength),
            height: lineHeight
        )
        let windowPoint = convert(rect.origin, to: nil)
        rect.origin = window?.convertPoint(toScreen: windowPoint) ?? windowPoint
        actualRange?.pointee = theRange
        return rect
    }

    @objc(swiftFindOnPageSelectRange:logicalWindow:wrapped:)
    func swiftFindOnPageSelect(range logicalRange: VT100GridCoordRange,
                               logicalWindow: VT100GridRange,
                               wrapped: Bool) {
        guard let dataSource else { return }
        let visualRange = bidiExtractor().visualRange(forLogical: logicalRange)
        let selectionRange = PTYTextView.findOnPageSelectionRange(
            forLogicalMatch: logicalRange,
            visualMatch: visualRange
        )
        let indicatorWindowedRange = VT100GridWindowedRangeMake(visualRange, logicalWindow.location, logicalWindow.length)
        let selectionWindowedRange = VT100GridWindowedRangeMake(selectionRange, logicalWindow.location, logicalWindow.length)
        if logicalWindow.length > 0 {
            let absWindowedRange = VT100GridAbsWindowedRangeFromRelative(
                selectionWindowedRange,
                dataSource.totalScrollbackOverflow()
            )
            selectAbsWindowedCoordRange(absWindowedRange)
        } else {
            select(selectionRange)
        }
        let widthAtSelection = dataSource.width()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.dataSource?.width() == widthAtSelection else {
                return
            }
            self.delegate?.textViewShowFindIndicator(indicatorWindowedRange)
        }
        if !wrapped {
            requestDelegateRedraw()
        }
    }

    @objc(swiftFindOnPageRevealRange:)
    func swiftFindOnPageReveal(range: VT100GridCoordRange) {
        guard let dataSource else { return }
        let visibleLines = rangeOfVisibleLines
        let visibleRange = VT100GridCoordRangeMake(
            0,
            visibleLines.location,
            dataSource.width(),
            VT100GridRangeMax(visibleLines)
        )
        if VT100GridCoordRangeContainsCoord(visibleRange, range.start) &&
            VT100GridCoordRangeContainsCoord(visibleRange, range.end) {
            DLog("Entire range \(VT100GridCoordRangeDescription(range)) is visible within \(VT100GridCoordRangeDescription(visibleRange)) so don't scroll")
            requestDelegateRedraw()
            return
        }
        cancelMomentumScroll()
        lockScroll()
        scroll(toCenterLine: range.end.y)
        requestDelegateRedraw()
    }

    @objc(swiftValidRequestorForSendType:returnType:)
    func swiftValidRequestor(forSendType sendType: String?, returnType: String?) -> Any? {
        guard let dataSource else { return nil }
        return Self.isValidServiceRequestor(
            sendType: sendType,
            returnType: returnType,
            hasSelection: selection.hasSelection,
            selectionLength: selection.length,
            screenWidth: dataSource.width()
        ) ? self : nil
    }

    @objc func swiftCursorCenterInScreenCoords() -> NSPoint {
        guard let dataSource else { return .zero }
        var cursorCenter: NSPoint
        if let layout = inputMethodLayout {
            var caret = layout.cursor
            caret.y += dataSource.cursorY() - 1
            cursorCenter = gridCoordFrame(for: caret).origin
            cursorCenter.x = min(
                cursorCenter.x,
                CGFloat(iTermPreferences.sideMargins()) + CGFloat(dataSource.width()) * charWidth - 2
            )
            cursorCenter.y += round((lineHeight - charHeightWithoutSpacing) / 2)
        } else {
            cursorCenter = cursorFrame.origin
        }
        cursorCenter.x += charWidth / 2
        cursorCenter.y += lineHeight / 2
        let windowPoint = convert(cursorCenter, to: nil)
        return window?.convertPoint(toScreen: windowPoint) ?? windowPoint
    }

    @objc func swiftCursorScreenFrame() -> NSRect {
        let windowFrame = window?.frame ?? .zero
        return Self.unionScreenFrame(
            windowFrame: windowFrame,
            screenFrames: NSScreen.screens.map(\.frame)
        )
    }

    @objc(swiftCreateFindCursorWindowWithFireworks:)
    func swiftCreateFindCursorWindow(withFireworks forceFireworks: Bool) {
        _ = scrollToVisible(cursorFrame)
        let findWindow = NSWindow(
            contentRect: .zero,
            styleMask: .borderless,
            backing: .buffered,
            defer: true
        )
        findCursorWindow = findWindow
        findWindow.isReleasedWhenClosed = false
        findWindow.level = .floating
        let screenFrame = swiftCursorScreenFrame()
        findWindow.setFrame(screenFrame, display: true)
        findWindow.backgroundColor = .clear
        findWindow.isOpaque = false
        findWindow.makeKeyAndOrderFront(nil)

        let viewFrame = NSRect(origin: .zero, size: screenFrame.size)
        let cursorView: iTermFindCursorView
        if forceFireworks {
            cursorView = iTermFindCursorView.newFireworksView(withFrame: viewFrame)
        } else {
            cursorView = iTermFindCursorView(frame: viewFrame)
        }
        findCursorView = cursorView
        cursorView.delegate = self
        cursorView.cursorPosition = findWindow.convertPoint(fromScreen: swiftCursorCenterInScreenCoords())
        findWindow.contentView = cursorView
    }

    @objc(swiftBeginFindCursor:forceFireworks:)
    func swiftBeginFindCursor(_ hold: Bool, forceFireworks: Bool) {
        cursorVisibleFlag = true
        requestDelegateRedraw()
        if findCursorView == nil {
            swiftCreateFindCursorWindow(withFireworks: forceFireworks)
        }
        if hold {
            findCursorView?.startTearDownTimer()
        } else {
            findCursorView?.stopTearDownTimer()
        }
        findCursorView?.autohide = false
    }

    @objc func swiftEndFindCursor() {
        let theWindow = findCursorWindow
        NSAnimationContext.runAnimationGroup({ _ in
            theWindow?.animator().alphaValue = 0
        }, completionHandler: {
            theWindow?.close()
        })
        findCursorView?.stopTearDownTimer()
        findCursorWindow = nil
        findCursorView?.stopping = true
        findCursorView = nil
    }

    // MARK: - Cluster 3: Selection Delegate Helpers

    @objc(swiftSelectionDidChange:)
    func swiftSelectionDidChange(_ incoming: iTermSelection) {
        DLog("selectionDidChange to \(incoming)")
        if incoming !== selection && incoming !== oldSelectionState {
            DLog("Not my selection. Ignore it.")
            return
        }
        NotificationCenter.default.post(
            name: NSNotification.Name("PTYTextViewSelectionDidChangeNotification"),
            object: self
        )
        if !selection.live && incoming.hasSelection {
            recordSelection(incoming)?.onQueue(.main) { [weak self] value in
                DLog("Update scope variables for selection")
                self?.delegate?.textViewSelectionDidChange(toTruncatedString: value as String)
            }
        } else {
            delegate?.textViewSelectionDidChange(toTruncatedString: "")
        }
        removePortholeSelections()
        requestDelegateRedraw()
    }

    @objc func swiftLiveSelectionDidEnd() {
        guard _haveShortSelection() && iTermAdvancedSettingsModel.autoSearch(),
              let text = selectedText(in: selection) else {
            return
        }
        let pasteboard = iTermFindPasteboard.sharedInstance()
        pasteboard.setStringValueUnconditionally(text)
        pasteboard.updateObservers(delegate, internallyGenerated: true)
    }

    @objc(swiftSelectionLogicalIndexesForVisualRange:onAbsoluteLine:)
    func swiftSelectionLogicalIndexes(forVisualRange visualRange: NSRange,
                                      onAbsoluteLine absLine: Int64) -> IndexSet {
        guard let dataSource else {
            return IndexSet(integersIn: visualRange.location..<NSMaxRange(visualRange))
        }
        let line = absLine - dataSource.totalScrollbackOverflow()
        if line < 0 || line > Int64(Int32.max) || !iTermPreferences.bidiEnabled() {
            return IndexSet(integersIn: visualRange.location..<NSMaxRange(visualRange))
        }
        guard let bidi = dataSource.bidiInfo(forLine: Int32(line)) else {
            return IndexSet(integersIn: visualRange.location..<NSMaxRange(visualRange))
        }
        var logical = IndexSet()
        let count = Int(bidi.numberOfCells)
        for v in visualRange.location..<NSMaxRange(visualRange) {
            if v < count {
                logical.insert(Int(bidi.logicalForVisual(Int32(v))))
            } else {
                logical.insert(v)
            }
        }
        return logical
    }

    @objc(swiftSelectionRangeOfTerminalNullsOnAbsoluteLine:)
    func swiftSelectionRangeOfTerminalNulls(onAbsoluteLine absLineNumber: Int64) -> VT100GridRange {
        guard let dataSource else {
            return VT100GridRangeMake(0, 0)
        }
        let lineNumber = absLineNumber - dataSource.totalScrollbackOverflow()
        if lineNumber < 0 || lineNumber > Int64(Int32.max) {
            return VT100GridRangeMake(0, 0)
        }
        if dataSource.bidiInfo(forLine: Int32(lineNumber)) != nil {
            return VT100GridRangeMake(dataSource.width(), 0)
        }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let length = extractor.length(ofLine: Int32(lineNumber))
        let width = dataSource.width()
        return VT100GridRangeMake(length, width - length)
    }

    @objc(swiftSelectionAbsRangeForParentheticalAt:)
    func swiftSelectionAbsRange(forParentheticalAt absCoord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange {
        guard let dataSource else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 0, 0), 0, 0)
        }
        var ok: ObjCBool = false
        let overflow = dataSource.totalScrollbackOverflow()
        let coord = VT100GridCoordFromAbsCoord(absCoord, overflow, &ok)
        guard ok.boolValue else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, overflow, 0, overflow), 0, 0)
        }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        extractor.restrictToLogicalWindow(including: coord)
        let relative = extractor.rangeOfParentheticalSubstring(atLocation: coord)
        return VT100GridAbsWindowedRangeFromWindowedRange(relative, overflow)
    }

    @objc(swiftSelectionAbsRangeForWordAt:)
    func swiftSelectionAbsRange(forWordAt absCoord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange {
        guard let dataSource else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 0, 0), 0, 0)
        }
        var ok: ObjCBool = false
        let overflow = dataSource.totalScrollbackOverflow()
        let coord = VT100GridCoordFromAbsCoord(absCoord, overflow, &ok)
        guard ok.boolValue else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, overflow, 0, overflow), 0, 0)
        }
        var range = VT100GridWindowedRange()
        _ = getWordFor(x: coord.x, y: coord.y, range: &range, respectDividers: liveSelectionRespectsSoftBoundariesFlag)
        return VT100GridAbsWindowedRangeFromWindowedRange(range, overflow)
    }

    @objc(swiftSelectionAbsRangeForWrappedLineAt:)
    func swiftSelectionAbsRange(forWrappedLineAt absCoord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange {
        guard let dataSource else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 0, 0), 0, 0)
        }
        var relativeRange = VT100GridWindowedRange()
        let respectDividers = liveSelectionRespectsSoftBoundariesFlag
        let ok = withRelativeCoord(absCoord) { coord in
            let extractor = iTermTextExtractor(dataSource: dataSource)
            if respectDividers {
                extractor.restrictToLogicalWindow(including: coord)
            }
            relativeRange = extractor.range(forWrappedLineEncompassing: coord, respectContinuations: false, maxChars: -1)
        }
        let overflow = dataSource.totalScrollbackOverflow()
        guard ok else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, overflow, 0, overflow), 0, 0)
        }
        return VT100GridAbsWindowedRangeFromWindowedRange(relativeRange, overflow)
    }

    @objc(swiftSelectionAbsRangeForLineAt:)
    func swiftSelectionAbsRange(forLineAt absCoord: VT100GridAbsCoord) -> VT100GridAbsWindowedRange {
        guard let dataSource else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 0, 0), 0, 0)
        }
        var result = VT100GridAbsWindowedRange()
        let overflow = dataSource.totalScrollbackOverflow()
        let respectDividers = liveSelectionRespectsSoftBoundariesFlag
        let ok = withRelativeCoord(absCoord) { coord in
            if !respectDividers {
                result = VT100GridAbsWindowedRangeMake(
                    VT100GridAbsCoordRangeMake(0, absCoord.y, dataSource.width(), absCoord.y),
                    0, 0
                )
                return
            }
            let extractor = iTermTextExtractor(dataSource: dataSource)
            extractor.restrictToLogicalWindow(including: coord)
            let window = extractor.logicalWindow
            result = VT100GridAbsWindowedRangeMake(
                VT100GridAbsCoordRangeMake(window.location, absCoord.y, VT100GridRangeMax(window) + 1, absCoord.y),
                window.location,
                window.length
            )
        }
        guard ok else {
            return VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, overflow, 0, overflow), 0, 0)
        }
        return result
    }

    @objc(swiftSelectionPredecessorOfAbsCoord:)
    func swiftSelectionPredecessor(ofAbsCoord absCoord: VT100GridAbsCoord) -> VT100GridAbsCoord {
        guard let dataSource else {
            return VT100GridAbsCoordMake(0, 0)
        }
        var result = VT100GridAbsCoord()
        let overflow = dataSource.totalScrollbackOverflow()
        let ok = withRelativeCoord(absCoord) { relativeCoord in
            var coord = relativeCoord
            let width = dataSource.width()
            while true {
                coord.x -= 1
                if coord.x < 0 {
                    coord.x = width - 1
                    coord.y -= 1
                    if coord.y < 0 {
                        coord.x = 0
                        coord.y = 0
                        break
                    }
                }
                let line = dataSource.screenCharArray(forLine: coord.y).line
                let ch = line[Int(coord.x)]
                if !ScreenCharIsDWC_RIGHT(ch) && !ScreenCharIsDWL_SPACER(ch) {
                    break
                }
            }
            result = VT100GridAbsCoordFromCoord(coord, overflow)
        }
        return ok ? result : VT100GridAbsCoordMake(0, overflow)
    }

    // MARK: - Cluster 4: Accessibility, Keyboard Handler & Block/Note Helpers

    @objc(swiftAccessibilityHelperFrameForCoordRange:)
    func swiftAccessibilityHelperFrame(forCoordRange inputRange: VT100GridCoordRange) -> NSRect {
        guard let dataSource else { return .zero }
        var coordRange = inputRange
        coordRange.start.y = accessibilityHelperLineNumber(forAccessibilityLineNumber: coordRange.start.y)
        coordRange.end.y = accessibilityHelperLineNumber(forAccessibilityLineNumber: coordRange.end.y)
        var startX = coordRange.start.x
        var spanWidth = coordRange.end.x - coordRange.start.x
        if coordRange.start.y == coordRange.end.y {
            let visualSpan = PTYTextView.accessibilityVisualColumnSpan(
                forLogicalStartX: coordRange.start.x,
                endX: coordRange.end.x,
                bidiInfo: dataSource.bidiInfo(forLine: coordRange.start.y)
            )
            startX = visualSpan.location
            spanWidth = visualSpan.length
        }
        var result = NSRect(
            x: max(0, CGFloat(startX) * charWidth + CGFloat(iTermPreferences.sideMargins())),
            y: max(0, CGFloat(coordRange.start.y) * lineHeight),
            width: max(0, CGFloat(spanWidth) * charWidth),
            height: max(0, CGFloat(coordRange.end.y - coordRange.start.y + 1) * lineHeight)
        )
        result = convert(result, to: nil)
        result = window?.convertToScreen(result) ?? result
        return result
    }

    @objc(swiftAccessibilityHelperSetSelectedRange:)
    func swiftAccessibilityHelperSetSelectedRange(_ inputRange: VT100GridCoordRange) {
        guard let dataSource else { return }
        DLog("accessibilityHelperSetSelectedRange:\(VT100GridCoordRangeDescription(inputRange))")
        var coordRange = inputRange
        coordRange.start.y = accessibilityHelperLineNumber(forAccessibilityLineNumber: coordRange.start.y)
        coordRange.end.y = accessibilityHelperLineNumber(forAccessibilityLineNumber: coordRange.end.y)
        let overflow = dataSource.totalScrollbackOverflow()
        let absStart = VT100GridAbsCoordFromCoord(coordRange.start, overflow)
        let absEnd = VT100GridAbsCoordFromCoord(coordRange.end, overflow)
        let absRange = VT100GridAbsWindowedRangeMake(
            VT100GridAbsCoordRangeMake(absStart.x, absStart.y, absEnd.x, absEnd.y),
            0, 0
        )
        selection.setSelectedLogicalRange(absRange, mode: .kiTermSelectionModeCharacter)
        hasAccessibilitySelectedRangeFlag = selection.hasSelection
        accessibilitySelectedRangeValue = selection.logicalSubSelections.last?.absRange.coordRange ?? VT100GridAbsCoordRangeMake(0, 0, 0, 0)
    }

    @objc func swiftAccessibilityHelperSelectedRange() -> VT100GridCoordRange {
        guard let sub = selection.logicalSubSelections.last else {
            return accessibilityRangeOfCursor()
        }
        var coordRange = accessibilityRangeOfCursor()
        _ = withRelativeCoordRange(sub.absRange.coordRange) { initialCoordRange in
            var adjusted = initialCoordRange
            adjusted.start.y = max(0, accessibilityHelperAccessibilityLineNumber(forLineNumber: adjusted.start.y))
            adjusted.end.y = max(0, accessibilityHelperAccessibilityLineNumber(forLineNumber: adjusted.end.y))
            coordRange = adjusted
        }
        return coordRange
    }

    @objc(swiftKeyboardHandlerShouldHandleKeyDown:)
    func swiftKeyboardHandlerShouldHandleKeyDown(_ event: NSEvent) -> Bool {
        guard let delegate, delegate.textViewShouldAcceptKeyDownEvent(event) else {
            return false
        }
        if !selection.live && iTermAdvancedSettingsModel.typingClearsSelection() {
            deselect()
        }
        findOnPageHelper.resetFindCursor()
        notifyAppDelegateUserDidInteractOnce()
        if delegate.isPasting() {
            delegate.queueKeyDown(event)
            return false
        }
        if delegate.textViewDelegateHandlesAllKeystrokes() {
            DLog("PTYTextView keyDown: in instant replay, send to delegate")
            delegate.keyDown(event)
            return false
        }
        return true
    }

    @objc(swiftKeyboardHandler:insertText:)
    func swiftKeyboardHandler(_ keyboardhandler: iTermKeyboardHandler, insertText aString: String) {
        hasAccessibilitySelectedRangeFlag = false
        if hasMarkedText() {
            DLog("insertText: clear marked text")
            swiftInvalidateInputMethodEditorRect()
            clearInputCompositionState()
        }
        if !selection.hasSelection {
            resetFindCursor()
        }
        if !hasMarkedText() && keyboardhandler.performsTextReplacement {
            _ = delegate?.textViewPerformTextReplacement()
        }
        if !aString.isEmpty {
            if let delegate, delegate.responds(to: #selector(PTYTextViewDelegate.insertText(_:))) {
                delegate.insertText(aString)
            } else {
                callSuperInsertText(aString)
            }
        }
        if hasMarkedText() {
            delegate?.refresh()
        }
    }

    @objc(swiftKeyboardHandlerShouldInsertTextReplacingSelectedCharacters:)
    func swiftKeyboardHandlerShouldInsertTextReplacingSelectedCharacters(_ count: UnsafeMutablePointer<Int>) -> Bool {
        guard let dataSource else {
            count.pointee = 0
            return true
        }
        count.pointee = 0
        let hadAccessibilityRange = hasAccessibilitySelectedRangeFlag
        hasAccessibilitySelectedRangeFlag = false
        let logicalSubs = selection.logicalSubSelections
        let hasSelection = selection.hasSelection && logicalSubs.count == 1
        let selectionRange = hasSelection ? logicalSubs[0].absRange.coordRange : VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        let offset = dataSource.totalScrollbackOverflow() + Int64(dataSource.numberOfScrollbackLines())
        let cursor = VT100GridAbsCoordMake(dataSource.cursorX() - 1, Int64(dataSource.cursorY() - 1) + offset)
        let decision = iTermAccessibilitySelectionReplacement.decision(
            accessibilityRange: accessibilitySelectedRangeValue,
            hasAccessibilityRange: hadAccessibilityRange,
            selection: selectionRange,
            hasSelection: hasSelection,
            cursor: cursor,
            softAlternateScreenMode: dataSource.terminalSoftAlternateScreenMode()
        )
        switch decision {
        case .insertNormally:
            return true
        case .drop:
            DLog("Can't replace accessibility selection \(VT100GridAbsCoordRangeDescription(selectionRange)) with cursor at \(VT100GridAbsCoordDescription(cursor))")
            return false
        case .replace:
            let selectedText = screenText(in: nsRange(for: selectionRange)) ?? ""
            count.pointee = (selectedText as NSString).numberOfComposedCharacters()
            DLog("Replace accessibility selection \(VT100GridAbsCoordRangeDescription(selectionRange)) of \(count.pointee) characters")
            selection.clear()
            return true
        @unknown default:
            return true
        }
    }

    @objc(swiftKeyboardHandlerNumberOfCharactersToReplaceInRange:)
    func swiftKeyboardHandlerNumberOfCharactersToReplace(inRange range: NSRange) -> Int {
        guard let dataSource else { return 0 }
        let cursorRange = nsrangeOfCursor()
        DLog("cursor range=\(NSMaxRange(cursorRange)) range=\(NSStringFromRange(range))")
        guard Self.shouldBackspaceForReplacementRange(
            rangeMax: NSMaxRange(range),
            cursorMax: NSMaxRange(cursorRange),
            softAlternateScreenMode: dataSource.terminalSoftAlternateScreenMode(),
            experimentalKeyHandling: iTermAdvancedSettingsModel.experimentalKeyHandling(),
            enableCharacterAccentMenu: iTermAdvancedSettingsModel.enableCharacterAccentMenu()
        ) else {
            return 0
        }
        let cursorLocation = NSMaxRange(cursorRange)
        let cells = min(cursorLocation, range.length * 2)
        let textBeforeCursor = screenText(in: NSRange(location: cursorLocation - cells, length: cells)) ?? ""
        return iTermReplacedTextCounter.numberOfCharacters(
            inLastUTF16Units: range.length,
            of: textBeforeCursor
        )
    }

    @objc(swiftNoteDidRequestRemoval:)
    func swiftNoteDidRequestRemoval(_ note: PTYNoteViewController) {
        let selection = iTermWarning.show(
            withTitle: "Really remove annotation?",
            actions: ["OK", "Cancel"],
            accessory: nil,
            identifier: "NoSyncConfirmRemoveAnnotation",
            silenceable: .kiTermWarningTypePermanentlySilenceable,
            heading: "Confirm",
            window: window
        )
        if selection == .kiTermWarningSelection1 {
            return
        }
        dataSource?.removeAnnotation(note.annotation)
        removeNote(note)
        window?.makeFirstResponder(self)
    }

    @objc(swiftRangeOfBlockIncludingLine:blockID:)
    func swiftRangeOfBlock(includingLine absLine: Int64, blockID block: String) -> VT100GridCoordRange {
        guard let dataSource else {
            return VT100GridCoordRangeMake(-1, -1, -1, -1)
        }
        var start: Int32
        let offset = dataSource.totalScrollbackOverflow()
        if absLine < offset {
            start = 0
            if !(blockIDs(onLine: start)?.contains(block) ?? false) {
                DLog("Start line is not the same block")
                return VT100GridCoordRangeMake(-1, -1, -1, -1)
            }
        } else {
            start = Int32(absLine - offset)
        }
        while start - 1 >= 0 && (blockIDs(onLine: start - 1)?.contains(block) ?? false) {
            start -= 1
        }
        var end = start
        let count = dataSource.numberOfLines()
        while end + 1 < count && (blockIDs(onLine: end + 1)?.contains(block) ?? false) {
            end += 1
        }
        return VT100GridCoordRangeMake(0, start, dataSource.width(), end)
    }

    @objc(swiftCopyBlock:includingAbsLine:)
    func swiftCopyBlock(_ block: String, includingAbsLine absLine: Int64) -> Bool {
        let range: VT100GridCoordRange
        if absLine < 0 {
            range = dataSource?.rangeOfBlock(withID: block) ?? VT100GridCoordRangeMake(-1, -1, -1, -1)
        } else {
            range = swiftRangeOfBlock(includingLine: absLine, blockID: block)
        }
        guard range.start.x >= 0 else {
            return false
        }
        return copyText(in: range)
    }

    // MARK: - Cluster 5: performKeyEquivalent

    @objc(swiftPerformKeyEquivalent:)
    func swiftPerformKeyEquivalent(_ theEvent: NSEvent) -> Bool {
        DLog("kPreferenceKeyAllowSymbolicHotKeys=\(iTermPreferences.bool(forKey: kPreferenceKeyAllowSymbolicHotKeys))")
        if iTermPreferences.bool(forKey: kPreferenceKeyAllowSymbolicHotKeys) &&
            iTermSymbolicHotkeys.haveBoundKey(keyCode: theEvent.keyCode, modifiers: theEvent.it_modifierFlags) {
            DLog("Return NO")
            return false
        }
        if window?.firstResponder !== self {
            return false
        }
        var mainMenuHandled = false
        var allowMenu = true
        #if DEBUG
        allowMenu = !iTermKeyEventReplayer.isReplaying
        #endif
        if allowMenu {
            mainMenuHandled = NSApp.mainMenu?.performKeyEquivalent(with: theEvent) ?? false
        }
        if mainMenuHandled {
            DLog("Main menu handled it")
            return true
        }
        if let inputContext, keyboardHandler.performKeyEquivalent(theEvent, inputContext: inputContext) {
            return true
        }
        if Self.isLegacyCommandEnterFullScreenEvent(
            charactersIgnoringModifiers: theEvent.charactersIgnoringModifiers,
            modifierFlags: theEvent.modifierFlags,
            toggleFullScreenHasCmdEnterShortcut: appDelegateToggleFullScreenHasCmdEnterShortcut()
        ) {
            DLog("Perform backward-compatibility toggle fullscreen for cmd-enter on event \(theEvent)")
            window?.toggleFullScreen(nil)
            return true
        }
        return false
    }
}

// MARK: - Wave 31 Extracted Policies & Methods

extension PTYTextView {
    // MARK: Pure Static Policies

    static func centerScrollRect(
        line: Int32,
        lineHeight: CGFloat,
        visibleHeight: CGFloat,
        topBottomMargins: CGFloat,
        viewWidth: CGFloat,
        totalHeight: CGFloat
    ) -> NSRect {
        guard lineHeight > 0 else {
            return .zero
        }
        let visibleLines = Int((visibleHeight - topBottomMargins * 2) / lineHeight)
        let lineMargin = (visibleLines - 1) / 2
        let margin = CGFloat(lineMargin) * lineHeight
        var frame = NSRect(
            x: 0,
            y: max(0, CGFloat(line) * lineHeight - margin),
            width: viewWidth,
            height: margin * 2 + lineHeight
        )
        let end = frame.origin.y + frame.size.height
        if end > totalHeight {
            frame.size.height -= (end - totalHeight)
        }
        return frame
    }

    static func topScrollRect(
        line: Int32,
        lineHeight: CGFloat,
        visibleHeight: CGFloat,
        topBottomMargins: CGFloat,
        viewWidth: CGFloat,
        totalHeight: CGFloat
    ) -> NSRect {
        var frame = NSRect(
            x: 0,
            y: max(0, CGFloat(line) * lineHeight - topBottomMargins),
            width: viewWidth,
            height: visibleHeight
        )
        let end = frame.origin.y + frame.size.height
        if end > totalHeight {
            frame.origin.y = max(0, frame.origin.y - (end - totalHeight))
        }
        return frame
    }

    static func characterIndex(
        localPoint: NSPoint,
        sideMargins: CGFloat,
        charWidth: CGFloat,
        lineHeight: CGFloat,
        width: Int64,
        numberOfLines: Int32,
        totalScrollbackOverflow: Int64
    ) -> UInt {
        guard width > 0, charWidth > 0, lineHeight > 0 else {
            return 0
        }
        let x = Int64((localPoint.x - sideMargins) / charWidth)
        let line = Int32(localPoint.y / lineHeight)
        let clampedLine = max(0, min(line, numberOfLines - 1))
        let absY = totalScrollbackOverflow + Int64(clampedLine)
        return UInt(min(max(x, 0), width - 1) + absY * width)
    }

    static func shouldRemakeHoverFoldButton(
        currentCopyBlockID: String?,
        block: String,
        currentFolded: Bool,
        folded: Bool,
        currentAbsLineRange: NSRange,
        absLineRange: NSRange
    ) -> Bool {
        currentCopyBlockID != block ||
            currentFolded != folded ||
            !NSEqualRanges(currentAbsLineRange, absLineRange)
    }

    static func shouldRemoveHoverFoldButton(
        absLineLength: Int,
        wasFolded: Bool
    ) -> Bool {
        absLineLength < 3 && !wasFolded
    }

    static func scrollDeltaForMouseReporting(
        unit: CGFloat,
        delta: CGFloat,
        fastTrackpad: Bool
    ) -> CGFloat {
        guard fastTrackpad, unit != 0 else {
            return delta
        }
        let frac = delta / unit
        return frac < 0 ? floor(frac) : ceil(frac)
    }

    static func dominantScrollDelta(
        delta: CGSize,
        unitX: CGFloat,
        unitY: CGFloat,
        fastTrackpad: Bool
    ) -> CGSize {
        if abs(delta.width) > abs(delta.height) {
            return CGSize(
                width: scrollDeltaForMouseReporting(unit: unitX, delta: delta.width, fastTrackpad: fastTrackpad),
                height: 0
            )
        }
        return CGSize(
            width: 0,
            height: scrollDeltaForMouseReporting(unit: unitY, delta: delta.height, fastTrackpad: fastTrackpad)
        )
    }

    static func reportableViewPoint(
        point: NSPoint,
        liveRectOrigin: NSPoint,
        charWidth: CGFloat,
        lineHeight: CGFloat,
        gridWidth: Int32,
        gridHeight: Int32
    ) -> NSPoint {
        let limit = NSPoint(
            x: charWidth * CGFloat(gridWidth) - 1,
            y: lineHeight * CGFloat(gridHeight) - 1
        )
        return NSPoint(
            x: max(0, min(limit.x, point.x - liveRectOrigin.x)),
            y: max(0, min(limit.y, point.y - liveRectOrigin.y))
        )
    }

    static func shouldClearSelectionAfterPaste(
        selectionIsLive: Bool,
        pastingClearsSelection: Bool
    ) -> Bool {
        !selectionIsLive && pastingClearsSelection
    }

    static func shouldFlashFullScreenForIndicator(
        _ identifier: String,
        traditionalVisualBell: Bool
    ) -> Bool {
        identifier == kiTermIndicatorBell && traditionalVisualBell
    }

    // MARK: Cluster 1: Scrolling & Coordinate Helpers

    @objc func swiftScrolledToBottom() -> Bool {
        guard let dataSource, lineHeight > 0 else { return false }
        let vis = visibleRect
        return (vis.origin.y + vis.size.height - excessValue) / lineHeight == CGFloat(dataSource.numberOfLines())
    }

    @objc func swiftScrollHome() {
        var rect = visibleRect
        rect.origin.y = 0
        scrollToVisible(rect)
    }

    @objc func swiftScrollEnd() {
        guard let dataSource, dataSource.numberOfLines() > 0 else { return }
        var lastLine = visibleRect
        lastLine.origin.y = (CGFloat(dataSource.numberOfLines() - 1) * lineHeight +
                             excessValue +
                             CGFloat(numberOfIMELinesValue) * lineHeight)
        lastLine.size.height = lineHeight
        if !NSContainsRect(visibleRect, lastLine) {
            scrollToVisible(lastLine)
        }
    }

    @objc(swiftScrollBy:)
    func swiftScrollBy(_ deltaY: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        var point = scrollView.documentVisibleRect.origin
        point.y += deltaY
        scrollView.documentView?.scroll(point)
    }

    @objc func swiftPageScrollHeight() -> CGFloat {
        visibleRect.size.height - (enclosingScrollView?.verticalPageScroll ?? 0)
    }

    @objc func swiftAbsoluteScrollPosition() -> Int64 {
        guard let dataSource, lineHeight > 0 else { return 0 }
        let localOffset = Int64((visibleRect.origin.y + CGFloat(iTermPreferences.topBottomMargins())) / lineHeight)
        return localOffset + dataSource.totalScrollbackOverflow()
    }

    @objc(swiftScrollToAbsoluteOffset:height:)
    func swiftScrollToAbsoluteOffset(_ absOff: Int64, height: Int32) {
        guard let dataSource else { return }
        let rect = NSRect(
            x: 0,
            y: CGFloat(absOff - dataSource.totalScrollbackOverflow()) * lineHeight - CGFloat(iTermPreferences.topBottomMargins()),
            width: frame.size.width,
            height: lineHeight * CGFloat(height)
        )
        scrollToVisible(rect)
        ignoreMomentumScrollFlag = true
        lockScroll()
    }

    @objc func swiftScrollToSelection() {
        guard let selection, selection.hasSelection else { return }
        withRelativeCoordRange(selection.spanningAbsRange) { range in
            let rect = NSRect(
                x: 0,
                y: CGFloat(range.start.y) * lineHeight - CGFloat(iTermPreferences.topBottomMargins()),
                width: frame.size.width,
                height: CGFloat(range.end.y - range.start.y + 1) * lineHeight
            )
            ignoreMomentumScrollFlag = true
            lockScroll()
            scrollToVisible(rect)
        }
    }

    @objc(swiftScrollToLine:)
    func swiftScrollToLine(_ line: Int32) {
        let rect = NSRect(x: 0, y: CGFloat(line) * lineHeight, width: frame.size.width, height: lineHeight)
        scrollToVisible(rect)
    }

    @objc(swiftScrollToCenterLine:)
    func swiftScrollToCenterLine(_ line: Int32) {
        let rect = Self.centerScrollRect(
            line: line,
            lineHeight: lineHeight,
            visibleHeight: visibleRect.size.height,
            topBottomMargins: CGFloat(iTermPreferences.topBottomMargins()),
            viewWidth: frame.size.width,
            totalHeight: frame.size.height
        )
        scrollToVisible(rect)
    }

    @objc(swiftScrollLineToTop:)
    func swiftScrollLineToTop(_ line: Int32) {
        let rect = Self.topScrollRect(
            line: line,
            lineHeight: lineHeight,
            visibleHeight: visibleRect.size.height,
            topBottomMargins: CGFloat(iTermPreferences.topBottomMargins()),
            viewWidth: frame.size.width,
            totalHeight: frame.size.height
        )
        scrollToVisible(rect)
    }

    @objc func swiftVisibleAbsoluteRange() -> NSRange {
        let relative = swiftVisibleRelativeRange()
        if relative.location == NSNotFound {
            return NSRange(location: NSNotFound, length: 0)
        }
        let overflow = Int(dataSource?.totalScrollbackOverflow() ?? 0)
        return NSRange(location: relative.location + overflow, length: relative.length)
    }

    // MARK: Cluster 2: Hover Block Buttons, Subview Frames & Blink Timer

    @objc func swiftReloadHoverButtons() {
        let coord = coord(forMouseLocation: NSEvent.mouseLocation)
        if VT100GridCoordIsValid(coord) {
            var changed: ObjCBool = false
            _ = swiftUpdateHoverButtons(forLine: coord.y, changed: &changed)
        } else {
            hoverBlockFoldButtonObject = nil
        }
    }

    @objc(swiftFoldableBlockIDOnLine:)
    func swiftFoldableBlockID(onLine line: Int32) -> String? {
        let attrs = dataSource?.externalAttributeIndex(forLine: line)?.attributes
        let blockIDList = attrs?[0]?.blockIDList
        return blockIDList?.components(separatedBy: iTermExternalAttributeBlockIDDelimiter).first
    }

    @objc(swiftUpdateHoverButtonsForLine:changed:)
    func swiftUpdateHoverButtons(forLine line: Int32, changed changedPtr: UnsafeMutablePointer<ObjCBool>?) -> String? {
        let block = swiftFoldableBlockID(onLine: line)
        let absLineRange: NSRange
        if let block, let dataSource {
            let coordRange = dataSource.rangeOfBlock(withID: block)
            if VT100GridCoordIsValid(coordRange.start) && VT100GridCoordIsValid(coordRange.end) {
                let absRange = VT100GridAbsCoordRangeFromCoordRange(coordRange, dataSource.totalScrollbackOverflow())
                absLineRange = NSRange(location: Int(absRange.start.y), length: Int(absRange.end.y - absRange.start.y + 1))
            } else {
                absLineRange = NSRange(location: NSNotFound, length: 0)
            }
        } else {
            absLineRange = NSRange(location: NSNotFound, length: 0)
        }
        swiftUpdateHoverButtons(forBlockID: block, onLine: line, absLineRange: absLineRange, changed: changedPtr)
        return block
    }

    @objc(swiftUpdateHoverButtonsForBlockID:onLine:absLineRange:changed:)
    func swiftUpdateHoverButtons(
        forBlockID block: String?,
        onLine line: Int32,
        absLineRange: NSRange,
        changed changedPtr: UnsafeMutablePointer<ObjCBool>?
    ) {
        changedPtr?.pointee = false
        guard let block else {
            if hoverBlockCopyButtonObject != nil || hoverBlockFoldButtonObject != nil {
                changedPtr?.pointee = true
            }
            hoverBlockCopyButtonObject = nil
            hoverBlockFoldButtonObject = nil
            return
        }
        let copyButton = hoverBlockCopyButtonObject as? TerminalCopyButton
        if copyButton?.blockID != block {
            changedPtr?.pointee = true
            swiftMakeBlockCopyButton(forLine: line, block: block)
        }
        swiftMakeOrUpdateBlockFoldButton(forLine: line, block: block, absLineRange: absLineRange, changed: changedPtr)
    }

    @objc(swiftMakeBlockCopyButtonForLine:block:)
    func swiftMakeBlockCopyButton(forLine line: Int32, block: String) {
        var i = line
        while i > 0, (blockIDs(onLine: i - 1) ?? []).contains(block) {
            i -= 1
        }
        let offset = dataSource?.totalScrollbackOverflow() ?? 0
        let button = TerminalCopyButton(
            id: -1,
            blockID: block,
            mark: nil,
            absY: NSNumber(value: Int64(i) + offset),
            tooltip: "Copy block to clipboard"
        )
        button?.isFloating = true
        button?.action = { [weak self] _ in
            self?.copyBlock(block, absLine: Int64(line) + offset, screenCoordinate: NSEvent.mouseLocation)
        }
        hoverBlockCopyButtonObject = button
    }

    @objc(swiftMakeOrUpdateBlockFoldButtonForLine:block:absLineRange:changed:)
    func swiftMakeOrUpdateBlockFoldButton(
        forLine line: Int32,
        block: String,
        absLineRange: NSRange,
        changed changedPtr: UnsafeMutablePointer<ObjCBool>?
    ) {
        let wasFolded = dataSource?.foldMarks(in: VT100GridRangeMake(line, 1)).first != nil
        var i = line
        while i > 0, (blockIDs(onLine: i - 1) ?? []).contains(block) {
            i -= 1
        }
        if Self.shouldRemoveHoverFoldButton(absLineLength: absLineRange.length, wasFolded: wasFolded) {
            if hoverBlockFoldButtonObject == nil {
                return
            }
            hoverBlockFoldButtonObject = nil
            changedPtr?.pointee = true
            return
        }
        let offset = dataSource?.totalScrollbackOverflow() ?? 0
        if hoverBlockFoldButtonObject != nil {
            let remake = swiftUpdateHoverBlockFoldButton(
                withBlock: block,
                absY: Int64(i) + offset,
                folded: wasFolded,
                absLineRange: absLineRange,
                changed: changedPtr
            )
            if !remake {
                return
            }
        }
        changedPtr?.pointee = true
        let button = TerminalFoldBlockButton(
            id: -1,
            blockID: block,
            mark: nil,
            absY: NSNumber(value: Int64(i) + offset),
            currentlyFolded: wasFolded,
            absLineRange: absLineRange
        )
        button?.isFloating = true
        button?.action = { [weak self] _ in
            guard let self else { return }
            if wasFolded {
                self.unfoldBlock(block)
            } else {
                self.foldBlock(block)
            }
            self.refresh()
        }
        hoverBlockFoldButtonObject = button
    }

    @objc(swiftUpdateHoverBlockFoldButtonWithBlock:absY:folded:absLineRange:changed:)
    func swiftUpdateHoverBlockFoldButton(
        withBlock block: String,
        absY: Int64,
        folded: Bool,
        absLineRange: NSRange,
        changed changedPtr: UnsafeMutablePointer<ObjCBool>?
    ) -> Bool {
        let copyButton = hoverBlockCopyButtonObject as? TerminalCopyButton
        let foldButton = hoverBlockFoldButtonObject as? TerminalFoldBlockButton
        if Self.shouldRemakeHoverFoldButton(
            currentCopyBlockID: copyButton?.blockID,
            block: block,
            currentFolded: foldButton?.folded ?? false,
            folded: folded,
            currentAbsLineRange: foldButton?.absLineRange ?? NSRange(location: NSNotFound, length: 0),
            absLineRange: absLineRange
        ) {
            return true
        }
        foldButton?.absY = NSNumber(value: absY)
        return false
    }

    @objc func swiftUpdateSubviewFrames() {
        if inRefreshFlag {
            needsUpdateSubviewFramesFlag = true
            return
        }
        needsUpdateSubviewFramesFlag = false
        updateNoteFrames()
        updatePortholeFrames()
        requestDelegateRedraw()
    }

    @objc func swiftShouldRedrawBlinkingObjects() -> Bool {
        let now = Date.timeIntervalSinceReferenceDate
        let delta = now - timeOfLastBlinkValue
        if delta >= iTermAdvancedSettingsModel.timeBetweenBlinks() {
            if let helper = drawingHelperObject {
                helper.blinkingItemsVisible = !helper.blinkingItemsVisible
            }
            timeOfLastBlinkValue = now
            return true
        }
        return false
    }

    // MARK: Cluster 3: Selection Actions, Copy/Paste, Content Save, Annotations, Badge & Drag-Drop

    @objc func swiftSelectAll() {
        guard let dataSource, let selection else { return }
        let overflow = dataSource.totalScrollbackOverflow()
        let count = Int64(dataSource.numberOfLines())
        selection.begin(
            at: VT100GridAbsCoordMake(0, overflow),
            mode: .kiTermSelectionModeCharacter,
            resume: false,
            append: false
        )
        selection.moveEndpoint(to: VT100GridAbsCoordMake(dataSource.width(), overflow + count - 1))
        selection.endLive()
        if iTermPreferences.bool(forKey: kPreferenceKeySelectionCopiesText) {
            copySelectionAccordingToUserPreferences()
        }
    }

    @objc(swiftSelectRange:)
    func swiftSelectRange(_ range: VT100GridAbsCoordRange) {
        DLog("The range is \(VT100GridAbsCoordRangeDescription(range))")
        if range.start.x < 0 {
            DLog("Aborting")
            return
        }
        DLog("Total scrollback overflow is \(dataSource?.totalScrollbackOverflow() ?? 0)")
        selection?.setSelectedLogicalRange(
            VT100GridAbsWindowedRangeMake(range, 0, 0),
            mode: .kiTermSelectionModeCharacter
        )
        DLog("Done selecting output of last command.")
        if iTermPreferences.bool(forKey: kPreferenceKeySelectionCopiesText) {
            copySelectionAccordingToUserPreferences()
        }
    }

    @objc(swiftGetWordForX:y:range:respectDividers:)
    func swiftGetWordForX(
        _ x: Int32,
        y: Int32,
        range rangePtr: UnsafeMutablePointer<VT100GridWindowedRange>?,
        respectDividers: Bool
    ) -> String? {
        guard let dataSource else { return nil }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        // Logical coordinate input: keep bidi off so the range remains in logical space.
        extractor.supportBidi = false
        let coord = VT100GridCoordMake(x, y)
        if respectDividers {
            extractor.restrictToLogicalWindow(including: coord)
        }
        let range = extractor.rangeForWord(at: coord, maximumLength: Int(kLongMaximumWordLength))
        rangePtr?.pointee = range
        return extractor.content(
            in: range,
            attributeProvider: nil,
            nullPolicy: .kiTermTextExtractorNullPolicyTreatAsSpace,
            pad: true,
            includeLastNewline: false,
            trimTrailingWhitespace: false,
            cappedAtSize: -1,
            truncateTail: true,
            continuationChars: nil,
            coords: nil,
            deduplicateDECDHL: false
        ) as? String
    }

    @objc func swiftCopySelectionAccordingToUserPreferences() {
        DLog("copySelectionAccordingToUserPreferences")
        if iTermAdvancedSettingsModel.copyWithStylesByDefault() {
            copyWithStyles(self)
        } else {
            copy(self)
        }
    }

    @objc(swiftPaste:)
    func swiftPaste(_ sender: Any?) {
        DLog("Checking if delegate \(String(describing: delegate)) can paste")
        guard let delegate, delegate.responds(to: #selector(PTYTextView.paste(_:))) else {
            return
        }
        DLog("Calling paste on delegate.")
        (delegate as AnyObject).paste?(sender)
        if Self.shouldClearSelectionAfterPaste(
            selectionIsLive: selection?.live ?? false,
            pastingClearsSelection: iTermAdvancedSettingsModel.pastingClearsSelection()
        ) {
            deselect()
        }
    }

    @objc(swiftContentInRange:attributes:timestamps:)
    func swiftContentInRange(_ theRange: VT100GridCoordRange, attributes: Bool, timestamps: Bool) -> Any? {
        guard let dataSource else { return nil }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        extractor.addTimestamps = timestamps
        let provider: ((screen_char_t, iTermExternalAttribute, UnsafePointer<iTermImmutableMetadata>) -> [AnyHashable: Any])? = attributes
            ? { [weak self] ch, ea, metadata in
                self?.charAttributes(ch, externalAttributes: ea, metadata: metadata, processed: false, elideDefaultBackgroundColor: false) ?? [:]
            }
            : nil
        return extractor.content(
            in: VT100GridWindowedRangeMake(theRange, 0, 0),
            attributeProvider: provider,
            nullPolicy: .kiTermTextExtractorNullPolicyTreatAsSpace,
            pad: false,
            includeLastNewline: true,
            trimTrailingWhitespace: false,
            cappedAtSize: -1,
            truncateTail: true,
            continuationChars: nil,
            coords: nil,
            deduplicateDECDHL: true
        )
    }

    @objc(swiftDataToSaveWithTimestamps:)
    func swiftDataToSave(withTimestamps timestamps: Bool) -> Data? {
        let encoding = String.Encoding(rawValue: delegate?.textViewEncoding() ?? String.Encoding.utf8.rawValue)
        if !timestamps {
            let string = selectedText(in: selection) ?? (content(withAttributes: false, timestamps: false) as? String)
            return string?.data(using: encoding, allowLossyConversion: true)
        }
        let text = selectedText(
            with: .plainText,
            cappedAtSize: 0,
            minimumLineNumber: 0,
            timestamps: true,
            selection: selection
        ) as? String
        return text?.data(using: encoding, allowLossyConversion: true)
    }

    @objc(swiftBeginFlash:)
    func swiftBeginFlash(_ flashIdentifier: String) {
        if Self.shouldFlashFullScreenForIndicator(
            flashIdentifier,
            traditionalVisualBell: iTermAdvancedSettingsModel.traditionalVisualBell()
        ) {
            indicatorsHelperObject?.beginFlashingFullScreen()
        } else {
            let isDark = colorMap?.color(forKey: kColorMapBackground)?.isDark ?? false
            indicatorsHelperObject?.beginFlashingIndicator(flashIdentifier, darkBackground: isDark)
        }
    }

    @objc func swiftUpdateNoteViewFrames() {
        guard let dataSource else { return }
        let sideMargins = CGFloat(iTermPreferences.sideMargins())
        for note in (notesArray as? [PTYNoteViewController]) ?? [] {
            let coordRange = dataSource.coordRange(ofAnnotation: note.annotation)
            if coordRange.end.y >= 0 {
                note.anchor = NSPoint(
                    x: CGFloat(coordRange.end.x) * charWidth + sideMargins,
                    y: CGFloat(1 + coordRange.end.y) * lineHeight
                )
            }
        }
    }

    @objc func swiftRecomputeBadgeLabel() {
        guard let delegate, let badgeLabel = badgeLabelObject else {
            return
        }
        badgeLabel.fillColor = delegate.textViewBadgeColor()
        badgeLabel.backgroundColor = colorMap?.color(forKey: kColorMapBackground)
        badgeLabel.viewSize = enclosingScrollView?.documentVisibleRect.size ?? .zero
        if badgeLabel.isDirty {
            badgeLabel.isDirty = false
            drawingHelperObject?.badgeImage = badgeLabel.image
            requestDelegateRedraw()
        }
    }

    @objc(swiftShowCommandInfoForMark:at:)
    func swiftShowCommandInfo(forMark mark: VT100ScreenMarkReading?, at locationInWindow: NSPoint) -> Bool {
        guard let mark, mark.startDate != nil, let dataSource else {
            return false
        }
        let coord = gridCoord(forWindowPoint: locationInWindow)
        let overflow = dataSource.totalScrollbackOverflow()
        let date = dataSource.timestamp(forLine: coord.y)
        presentCommandInfo(
            forMark: mark,
            absoluteLineNumber: VT100GridAbsCoordFromCoord(coord, overflow).y,
            date: date,
            point: locationInWindow
        )
        return true
    }

    @objc(swiftDraggingEntered:)
    func swiftDraggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        var numValid: Int32 = -1
        setFileDropOverlayVisible(
            NSEvent.modifierFlags.contains(.option),
            windowPoint: sender.draggingLocation
        )
        let operation = dragOperation(forSender: sender, numberOfValidItems: &numValid)
        if Int(numValid) != sender.numberOfValidItemsForDrop {
            sender.numberOfValidItemsForDrop = Int(numValid)
        }
        return operation
    }

    @objc(swiftMaybeUpload:)
    func swiftMaybeUpload(_ tuple: NSArray) {
        guard tuple.count >= 2,
              let propertyList = tuple[0] as? [Any],
              let dropScpPath = tuple[1] as? SCPPath else {
            return
        }
        RLog("Confirm upload to \(dropScpPath)")
        if confirmUpload(ofFiles: propertyList, to: dropScpPath) {
            RLog("initiating upload")
            delegate?.uploadFiles(propertyList, to: dropScpPath)
        }
    }

    // MARK: Cluster 4: IME Composition, Find-on-Page, Command Selection & Block Folding

    @objc(swiftSetMarkedText:selectedRange:replacementRange:)
    func swiftSetMarkedText(_ aString: Any, selectedRange selRange: NSRange, replacementRange: NSRange) {
        DLog("setMarkedText\(aString) selectedRange\(NSStringFromRange(selRange)) replacementRange:\(NSStringFromRange(replacementRange))")
        let string = (aString as? NSAttributedString)?.string ?? (aString as? String) ?? ""
        if !string.isEmpty {
            let text = NSAttributedString(string: string, attributes: markedTextAttributes() as? [NSAttributedString.Key: Any])
            inputCompositionObject = TerminalInputComposition(text: text, selectedRange: selRange)
        } else {
            inputCompositionObject = nil
            invalidateInputMethodEditorRect()
        }
        delegate?.refresh()
        scrollEnd()
    }

    @objc func swiftUnmarkText() {
        DLog("unmarkText")
        inputCompositionObject = nil
        invalidateInputMethodEditorRect()
        delegate?.refresh()
        scrollEnd()
    }

    @objc func swiftMarkedRange() -> NSRange {
        let cursor = swiftNSRangeOfCursor()
        let length = (inputCompositionObject as? TerminalInputComposition)?.text.length ?? 0
        let range = NSRange(location: cursor.location, length: length)
        DLog("markedRange->\(NSStringFromRange(range))")
        return range
    }

    @objc func swiftSelectedRange() -> NSRange {
        if let selection, selection.hasSelection,
           let last = selection.logicalSubSelections.last {
            DLog("Use range of selection")
            return swiftNSRange(forAbsCoordRange: last.absRange.coordRange)
        }
        DLog("Use range of cursor")
        return swiftNSRangeOfCursor()
    }

    @objc func swiftNSRangeOfCursor() -> NSRange {
        guard let dataSource else { return NSRange(location: 0, length: 0) }
        let y = Int64(dataSource.cursorY() - 1)
        let x = dataSource.cursorX() - 1
        let offset = dataSource.totalScrollbackOverflow() + Int64(dataSource.numberOfScrollbackLines())
        let range = VT100GridAbsCoordRangeMake(x, offset + y, x, offset + y)
        return swiftNSRange(forAbsCoordRange: range)
    }

    @objc(swiftNSRangeForAbsCoordRange:)
    func swiftNSRange(forAbsCoordRange range: VT100GridAbsCoordRange) -> NSRange {
        DLog("\(VT100GridAbsCoordRangeDescription(range))")
        let width = Int64(dataSource?.width() ?? 0)
        let location = Int64(range.start.x) + range.start.y * width
        let length = VT100GridAbsCoordDistance(range.start, range.end, Int32(width))
        return NSRange(location: Int(location), length: Int(length))
    }

    @objc(swiftAbsCoordRangeForNSRange:)
    func swiftAbsCoordRange(forNSRange range: NSRange) -> VT100GridAbsCoordRange {
        let width = Int64(dataSource?.width() ?? 0)
        guard width > 0 else {
            return VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        }
        let startPos = Int64(range.location)
        let endPos = startPos + Int64(range.length)
        return VT100GridAbsCoordRangeMake(
            Int32(startPos % width),
            startPos / width,
            Int32(endPos % width),
            endPos / width
        )
    }

    @objc(swiftCharacterIndexForPoint:)
    func swiftCharacterIndex(forPoint thePoint: NSPoint) -> UInt {
        guard let dataSource, let window else { return 0 }
        let localPoint = convert(window.convertPoint(fromScreen: thePoint), from: nil)
        return Self.characterIndex(
            localPoint: localPoint,
            sideMargins: CGFloat(iTermPreferences.sideMargins()),
            charWidth: charWidth,
            lineHeight: lineHeight,
            width: Int64(dataSource.width()),
            numberOfLines: dataSource.numberOfLines(),
            totalScrollbackOverflow: dataSource.totalScrollbackOverflow()
        )
    }

    @objc func swiftDocumentVisibleRect() -> NSRect {
        guard let scrollView = enclosingScrollView, let window else {
            return .zero
        }
        let windowRect = convert(scrollView.documentVisibleRect, to: nil)
        return window.convertToScreen(windowRect)
    }

    @objc(swiftSelectCoordRange:)
    func swiftSelectCoordRange(_ range: VT100GridCoordRange) {
        guard let dataSource, let selection else { return }
        selection.clear()
        let absRange = VT100GridAbsCoordRangeFromCoordRange(range, dataSource.totalScrollbackOverflow())
        let sub = iTermSubSelection(
            absRange: VT100GridAbsWindowedRangeMake(absRange, 0, 0),
            mode: .kiTermSelectionModeCharacter,
            width: dataSource.width()
        )
        selection.add(sub)
        delegate?.textViewDidSelectRangeForFind(onPage: range)
    }

    @objc(swiftSelectAbsWindowedCoordRange:)
    func swiftSelectAbsWindowedCoordRange(_ windowedRange: VT100GridAbsWindowedRange) {
        guard let dataSource, let selection else { return }
        selection.clear()
        let sub = iTermSubSelection(
            absRange: windowedRange,
            mode: .kiTermSelectionModeCharacter,
            width: dataSource.width()
        )
        selection.add(sub)
        let relative = VT100GridWindowedRangeFromVT100GridAbsWindowedRange(
            windowedRange,
            dataSource.totalScrollbackOverflow()
        )
        delegate?.textViewDidSelectRangeForFind(onPage: relative.coordRange)
    }

    @objc(swiftFrameForCoord:)
    func swiftFrame(forCoord coord: VT100GridCoord) -> NSRect {
        NSRect(
            x: max(0, CGFloat(coord.x) * charWidth + CGFloat(iTermPreferences.sideMargins())),
            y: max(0, CGFloat(coord.y) * lineHeight),
            width: charWidth,
            height: lineHeight
        )
    }

    @objc(swiftFindOnPageDidWrapForwards:)
    func swiftFindOnPageDidWrap(forwards directionIsForwards: Bool) {
        beginFlash(withIdentifier: directionIsForwards ? kiTermIndicatorWrapToTop : kiTermIndicatorWrapToBottom)
    }

    @objc(swiftClearHighlights:)
    func swiftClearHighlights(_ resetContext: Bool) {
        DLog("begin")
        findOnPageHelperObject?.clearHighlights()
        if resetContext {
            findOnPageHelperObject?.resetSearchEngine()
        } else {
            findOnPageHelperObject?.removeAllSearchResults()
        }
    }

    @objc(swiftSelectionForCommandAndOutputOfMark:)
    func swiftSelectionForCommandAndOutput(ofMark mark: VT100ScreenMarkReading) -> iTermSelection {
        let absRange = delegate?.textViewCoordRangeForCommandAndOutput(at: mark) ?? VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        let selection = iTermSelection()
        selection.delegate = self
        selection.begin(at: absRange.start, mode: .kiTermSelectionModeLine, resume: false, append: false)
        selection.moveEndpoint(to: absRange.end)
        selection.endLive()
        return selection
    }

    @objc(swiftUnfoldBlock:)
    func swiftUnfoldBlock(_ blockID: String) {
        guard let dataSource else { return }
        let range = dataSource.rangeOfBlock(withID: blockID)
        if range.start.x < 0 {
            RLog("Failed to find block \(blockID)")
            return
        }
        let offset = dataSource.totalScrollbackOverflow()
        unfold(nsrange: NSRange(location: Int(Int64(range.start.y) + offset), length: Int(range.end.y - range.start.y + 1)))
        didFoldOrUnfold()
    }

    @objc(swiftFoldBlock:)
    func swiftFoldBlock(_ blockID: String) {
        guard let dataSource else { return }
        let range = dataSource.rangeOfBlock(withID: blockID)
        if range.start.x < 0 || range.start.y == range.end.y {
            RLog("Failed to fold block \(blockID). range=\(VT100GridCoordRangeDescription(range))")
            return
        }
        let offset = dataSource.totalScrollbackOverflow()
        fold(nsrange: NSRange(location: Int(Int64(range.start.y) + offset), length: Int(range.end.y - range.start.y + 1)))
        didFoldOrUnfold()
    }

    @objc(swiftUpdateSuppressedTopRightIndicatorsForMouseAt:overButton:)
    func swiftUpdateSuppressedTopRightIndicators(forMouseAt point: NSPoint, overButton: Bool) -> Bool {
        guard let indicatorsHelper = indicatorsHelperObject else { return false }
        let suppressed: Set<String>
        if overButton, let helper = drawingHelperObject {
            suppressed = indicatorsHelper.topRightIndicatorIdentifiers(at: point, inFrame: helper.indicatorFrame) ?? []
        } else {
            suppressed = []
        }
        let previous = indicatorsHelper.suppressedTopRightIdentifiers ?? []
        if previous == suppressed {
            return false
        }
        indicatorsHelper.suppressedTopRightIdentifiers = suppressed
        return true
    }

    // MARK: Cluster 5: MouseHandler Delegate & PointerDelegate

    @objc(swiftMouseHandlerClickPoint:allowOverflow:firstMouse:)
    func swiftMouseHandlerClickPoint(
        _ event: NSEvent,
        allowOverflow allowRightMarginOverflow: Bool,
        firstMouse: Bool
    ) -> VT100GridCoord {
        if event.type == .leftMouseUp && event.clickCount == 1 {
            DLog("mouseUp: textview handling single click")
            let windowPoint = event.locationInWindow
            if let scrollView = enclosingScrollView {
                let enclosingViewPoint = scrollView.convert(windowPoint, from: nil)
                let pointInSelf = scrollView.convert(enclosingViewPoint, to: self)
                let sessionID = delegate?.textViewVariablesScope().value(forVariableName: iTermVariableKeySessionID) as? String
                if let message = indicatorsHelperObject?.helpTextForIndicator(at: enclosingViewPoint, sessionID: sessionID) {
                    DLog("mouseUp: show indicator message")
                    showIndicatorMessage(atEnclosingPoint: enclosingViewPoint, message: message)
                    return VT100GridCoordMake(-1, -1)
                }
                let foldMark = foldMark(at: windowPoint)
                let commandMark = commandMark(at: windowPoint)
                let pathMark = pathMark(at: windowPoint)
                let clickCoord = coord(for: pointInSelf, allowRightMarginOverflow: false)
                let blockID = swiftFoldableBlockID(onLine: clickCoord.y)
                var foldMarkOnLine: FoldMarkReading?
                if clickCoord.y >= 0 && foldMark == nil {
                    foldMarkOnLine = dataSource?.foldMarks(in: VT100GridRangeMake(clickCoord.y, 1)).first
                }
                if let foldMark {
                    DLog("mouseUp: fold mark")
                    unfold(mark: foldMark)
                    return VT100GridCoordMake(-1, -1)
                } else if pointInSelf.x < CGFloat(iTermPreferences.sideMargins()) + PTYTextViewMarginClickGraceWidth,
                          pointInSelf.x >= 0,
                          let blockID {
                    DLog("Clicked on unfolded block indicator")
                    swiftFoldBlock(blockID)
                } else if let commandMark {
                    DLog("mouseUp: command mark")
                    fold(commandMark: commandMark)
                    return VT100GridCoordMake(-1, -1)
                } else if let pathMark {
                    singleClickTimerObject = nil
                    singleClickTimerObject = Timer.scheduledTimer(
                        withTimeInterval: NSEvent.doubleClickInterval,
                        repeats: false
                    ) { [weak self] _ in
                        self?.openPathMarkAction(pathMark)
                    }
                } else if let foldMarkOnLine {
                    DLog("mouseUp: click on folded line, unfolding")
                    unfold(mark: foldMarkOnLine)
                    return VT100GridCoordMake(-1, -1)
                } else if !firstMouse {
                    if revealAnnotations(at: coord(for: event), toggle: true) {
                        DLog("mouseUp: reveal annotation")
                        return VT100GridCoordMake(-1, -1)
                    }
                }
            }
        }
        let temp = clickPoint(event, allowRightMarginOverflow: allowRightMarginOverflow)
        return VT100GridCoordMake(Int32(temp.x), Int32(temp.y))
    }

    @objc(swiftMouseHandlerCommandShiftClickAtCoord:)
    func swiftMouseHandlerCommandShiftClick(at coord: VT100GridCoord) {
        guard let delegate,
              let dataSource,
              let selection,
              let mark = delegate.textViewMarkForCommand(at: coord) else {
            return
        }
        let range = coordRange(forMark: mark)
        if !VT100GridCoordRangeContainsCoord(range, coord) {
            return
        }
        let overflow = dataSource.totalScrollbackOverflow()
        selection.begin(
            at: VT100GridAbsCoordMake(0, Int64(range.start.y) + overflow),
            mode: .kiTermSelectionModeLine,
            resume: false,
            append: false
        )
        selection.moveEndpoint(to: VT100GridAbsCoordMake(dataSource.width(), Int64(range.end.y) + overflow - 1))
        selection.endLive()
    }

    @objc(swiftIsInUnderlinedRangeAtCoord:)
    func swiftIsInUnderlinedRange(at coord: VT100GridCoord) -> Bool {
        DLog("coord=\(VT100GridCoordDescription(coord))")
        if VT100GridCoordEquals(coord, VT100GridCoordInvalid) {
            return false
        }
        guard let dataSource, let helper = drawingHelperObject else { return false }
        let absCoord = VT100GridAbsCoordFromCoord(coord, dataSource.totalScrollbackOverflow())
        let underlinedRange = helper.underlinedRange
        DLog("underlinedRange=\(VT100GridAbsWindowedRangeDescription(underlinedRange))")
        return VT100GridAbsWindowedRangeContainsAbsCoord(underlinedRange, absCoord)
    }

    @objc(swiftMouseHandlerDidSingleClick:)
    func swiftMouseHandlerDidSingleClick(_ event: NSEvent) {
        let clickCoord = coord(for: event)
        let coordRange = VT100GridCoordRangeMake(clickCoord.x, clickCoord.y, clickCoord.x + 1, clickCoord.y)
        if !(dataSource?.annotations(in: coordRange)?.isEmpty ?? true) {
            return
        }
        hideAllAnnotations()
    }

    @objc(swiftMouseHandlerCoordForPointInView:)
    func swiftMouseHandlerCoord(forPointInView point: NSPoint) -> VT100GridCoord {
        guard charWidth > 0, lineHeight > 0 else {
            return VT100GridCoordMake(0, 0)
        }
        let live = liveRect()
        let x = max(0, Int32((point.x - live.origin.x) / charWidth))
        let y = max(0, Int32((point.y - live.origin.y) / lineHeight))
        return VT100GridCoordMake(x, y)
    }

    @objc(swiftMouseHandlerReportablePointForPointInView:)
    func swiftMouseHandlerReportablePoint(forPointInView point: NSPoint) -> NSPoint {
        guard let dataSource else { return .zero }
        return Self.reportableViewPoint(
            point: point,
            liveRectOrigin: liveRect().origin,
            charWidth: charWidth,
            lineHeight: lineHeight,
            gridWidth: dataSource.width(),
            gridHeight: dataSource.height()
        )
    }

    @objc(swiftMouseHandlerMoveCursorToCoord:forEvent:)
    func swiftMouseHandlerMoveCursor(to coord: VT100GridCoord, forEvent event: NSEvent) {
        var verticalOk: ObjCBool = false
        if delegate?.textViewShouldPlaceCursor(at: coord, verticalOk: &verticalOk) == true {
            placeCursorOnCurrentLine(with: event, verticalOk: verticalOk.boolValue)
        }
    }

    @objc(swiftMouseHandlerSetFindOnPageCursorCoord:)
    func swiftMouseHandlerSetFindOnPageCursorCoord(_ clickPoint: VT100GridCoord) {
        guard let dataSource else { return }
        let absCoord = VT100GridAbsCoordMake(clickPoint.x, dataSource.totalScrollbackOverflow() + Int64(clickPoint.y))
        findOnPageHelperObject?.setStartPoint(absCoord)
    }

    @objc(swiftMouseHandlerGetFindOnPageCursor:)
    func swiftMouseHandlerGetFindOnPageCursor(_ coord: UnsafeMutablePointer<VT100GridCoord>) -> Bool {
        guard let helper = findOnPageHelperObject,
              let dataSource,
              helper.findCursor.type == .coord else {
            return false
        }
        let cursor = helper.findCursor.coord
        coord.pointee = VT100GridCoordMake(cursor.x, Int32(cursor.y - dataSource.totalScrollbackOverflow()))
        return true
    }

    @objc(swiftMouseHandlerAccumulateScrollFromEvent:)
    func swiftMouseHandlerAccumulateScroll(from event: NSEvent) -> CGFloat {
        guard let scrollView = enclosingScrollView as? PTYScrollView else { return 0 }
        if event.it_isVerticalScroll {
            let delta = scrollView.accumulateVerticalScroll(from: event)
            return Self.scrollDeltaForMouseReporting(
                unit: scrollView.verticalLineScroll,
                delta: delta,
                fastTrackpad: iTermAdvancedSettingsModel.fastTrackpad()
            )
        }
        let delta = horizontalScrollAccumulatorDelta(
            for: event,
            increment: charWidth,
            modern: iTermAdvancedSettingsModel.useModernScrollWheelAccumulator()
        )
        return Self.scrollDeltaForMouseReporting(
            unit: charWidth,
            delta: delta,
            fastTrackpad: iTermAdvancedSettingsModel.fastTrackpad()
        )
    }

    @objc(swiftMouseHandlerMoveSelectionToPointInEvent:)
    func swiftMouseHandlerMoveSelection(toPointInEvent event: NSEvent) -> Bool {
        let loc = locationInTextView(from: event)
        let click = clickPoint(event, allowRightMarginOverflow: true)
        DLog("Update live selection during SCROLL")
        return moveSelectionEndpointTo(x: Int32(click.x), y: Int32(click.y), locationInTextView: loc)
    }

    @objc(swiftScrollDeltaAdjustedForMouseReporting:)
    func swiftScrollDeltaAdjustedForMouseReporting(_ delta: CGSize) -> CGSize {
        Self.dominantScrollDelta(
            delta: delta,
            unitX: charWidth,
            unitY: enclosingScrollView?.verticalLineScroll ?? 0,
            fastTrackpad: iTermAdvancedSettingsModel.fastTrackpad()
        )
    }

    @objc(swiftScrollDeltaWithUnit:delta:)
    func swiftScrollDelta(withUnit unit: CGFloat, delta: CGFloat) -> CGFloat {
        Self.scrollDeltaForMouseReporting(
            unit: unit,
            delta: delta,
            fastTrackpad: iTermAdvancedSettingsModel.fastTrackpad()
        )
    }

    @objc(swiftMouseHandlerAccumulatedDeltaForEvent:)
    func swiftMouseHandlerAccumulatedDelta(forEvent event: NSEvent) -> CGSize {
        var delta = CGSize.zero
        guard event.type == .scrollWheel else {
            return delta
        }
        if event.it_isVerticalScroll {
            delta.height = verticalScrollAccumulatorDelta(
                for: event,
                increment: enclosingScrollView?.verticalLineScroll ?? 0
            )
        } else {
            delta.width = horizontalScrollAccumulatorDelta(
                for: event,
                increment: charWidth,
                modern: true
            )
        }
        return swiftScrollDeltaAdjustedForMouseReporting(delta)
    }

    @objc(swiftMouseHandlerSetClickCoord:button:count:modifiers:sideEffects:state:)
    func swiftMouseHandlerSetClickCoord(
        _ coord: VT100GridCoord,
        button: Int,
        count: Int,
        modifiers: NSEvent.ModifierFlags,
        sideEffects: iTermClickSideEffects,
        state: iTermMouseState
    ) {
        let overflow = dataSource?.totalScrollbackOverflow() ?? 0
        delegate?.textViewSetClick(
            VT100GridAbsCoordFromCoord(coord, overflow),
            button: button,
            count: count,
            modifiers: modifiers,
            sideEffects: sideEffects,
            state: state
        )
    }

    @objc(swiftMouseHandlerBlockIDOnLine:)
    func swiftMouseHandlerBlockID(onLine line: Int32) -> String? {
        guard line >= 0 else { return nil }
        var changed: ObjCBool = false
        let blockID = swiftUpdateHoverButtons(forLine: line, changed: &changed)
        if changed.boolValue {
            DLog("request delegate redraw")
            delegate?.textViewUpdateTrackingAreas()
            requestDelegateRedraw()
        } else {
            DLog("no change")
        }
        return blockID
    }

    @objc(swiftMouseHandlerMouseDownAt:)
    func swiftMouseHandlerMouseDown(at locationInWindow: NSPoint) -> Bool {
        let point = convert(locationInWindow, from: nil)
        DLog("TextView handling mouseDown at \(NSStringFromPoint(point))")
        if !NSPointInRect(point, bounds) {
            DLog("TextView handling mouseDown: not in bounds")
            return false
        }
        for button in terminalButtons {
            if NSPointInRect(point, button.desiredFrame) {
                if button.mouseDownInside() {
                    requestDelegateRedraw()
                }
                return true
            }
            DLog("TextView handling mouseDown: not in \(button.description) with frame \(NSStringFromRect(button.desiredFrame))")
        }
        if let buttonInPill = buttonInPillContainer(at: point) {
            if buttonInPill.mouseDownInside() {
                requestDelegateRedraw()
            }
            return true
        }
        DLog("TextView handling mouseDown: not in anything")
        return false
    }

    @objc(swiftMouseHandlerMouseUp:)
    func swiftMouseHandlerMouseUp(_ event: NSEvent) -> Bool {
        DLog("mouseUp: mouseHandlerMouseUp")
        if event.clickCount != 1 {
            DLog("mouseUp: not a single click")
            return false
        }
        let locationInWindow = event.locationInWindow
        let point = convert(locationInWindow, from: nil)
        if !NSPointInRect(point, bounds) {
            DLog("mouseUp: not in bounds")
            return false
        }
        var clicked = false
        updateButtonHover(locationInWindow, pressed: false)
        for button in terminalButtons {
            if !button.pressed {
                DLog("mouseUp: \(button.description) not pressed")
                continue
            }
            clicked = clicked || button.pressed
            if button.mouseUp(locationInWindow: locationInWindow) {
                requestDelegateRedraw()
            }
        }
        return clicked
    }

    @objc(swiftOpenContextMenuWithEvent:)
    func swiftOpenContextMenu(withEvent event: NSEvent) {
        if showCommandInfo(for: event) {
            return
        }
        let click = clickPoint(event, allowRightMarginOverflow: false)
        openContextMenu(at: VT100GridCoordMake(Int32(click.x), Int32(click.y)), event: event)
    }

    @objc(swiftExtendSelectionWithEvent:)
    func swiftExtendSelection(withEvent event: NSEvent) {
        guard let selection, selection.hasSelection, let dataSource else { return }
        let click = clickPoint(event, allowRightMarginOverflow: true)
        let overflow = dataSource.totalScrollbackOverflow()
        selection.beginExtendingSelection(at: VT100GridAbsCoordMake(Int32(click.x), Int64(click.y) + overflow))
        selection.endLive()
        if iTermPreferences.bool(forKey: kPreferenceKeySelectionCopiesText) {
            copySelectionAccordingToUserPreferences()
        }
    }

    @objc(swiftCopyOrPasteWithEvent:)
    func swiftCopyOrPaste(withEvent event: NSEvent) {
        if canCopy {
            copySelectionAccordingToUserPreferences()
            deselect()
        } else {
            paste(nil)
        }
    }
}

// MARK: - Wave 34 Pure Policies & Non-Hot-Path Migrations

extension PTYTextView {
    // MARK: Pure Policies

    static func eventPhaseDescription(_ eventPhase: NSEvent.Phase) -> String {
        var phases: [String] = []
        if eventPhase.contains(.began) { phases.append("Began") }
        if eventPhase.contains(.ended) { phases.append("Ended") }
        if eventPhase.contains(.changed) { phases.append("Changed") }
        if eventPhase.contains(.cancelled) { phases.append("Cancelled") }
        if eventPhase.contains(.stationary) { phases.append("Stationary") }
        if eventPhase.contains(.mayBegin) { phases.append("MayBegin") }
        return phases.isEmpty ? "None" : phases.joined(separator: "|")
    }

    static func shouldIgnoreMomentumScroll(
        ignoreFlag: Bool,
        momentumPhase: NSEvent.Phase,
        eventPhase: NSEvent.Phase
    ) -> Bool {
        return ignoreFlag && momentumPhase == .changed && eventPhase == []
    }

    static func computedVisibleRect(
        documentVisibleRect: NSRect,
        startingAtRow row: Int32,
        lineHeight: CGFloat,
        topBottomMargins: CGFloat,
        excludeTopMargin: Bool
    ) -> NSRect {
        var rect = documentVisibleRect
        rect.origin.y = CGFloat(row) * lineHeight
        if excludeTopMargin {
            rect.size.height -= topBottomMargins
        } else {
            rect.origin.y -= topBottomMargins
        }
        return rect
    }

    static func computedVirtualOffset(
        userScroll: Bool,
        visibleRectMinY: CGFloat,
        numberOfLines: Int32,
        height: Int32,
        numberOfIMELines: Int32,
        lineHeight: CGFloat,
        topBottomMargins: CGFloat
    ) -> CGFloat {
        if userScroll {
            return visibleRectMinY - topBottomMargins
        }
        return CGFloat(numberOfLines - height + numberOfIMELines) * lineHeight - topBottomMargins
    }

    static func shouldSmoothSlide(
        from: NSRect,
        to: NSRect,
        charWidth: CGFloat,
        maxCells: Int
    ) -> Bool {
        if abs(from.origin.y - to.origin.y) > 1.0 {
            return false
        }
        let dx = abs(to.origin.x - from.origin.x)
        return dx > 0 && dx <= charWidth * (CGFloat(maxCells) + 0.5)
    }

    static func isSmearGateOpen(
        animateOnlyInInteractiveApps: Bool,
        inInteractiveApp: Bool,
        timeSinceLastUserInput: TimeInterval,
        inputWindow: TimeInterval
    ) -> Bool {
        if animateOnlyInInteractiveApps && !inInteractiveApp {
            return false
        }
        if timeSinceLastUserInput > inputWindow {
            return false
        }
        return true
    }

    static func relativeLineRange(
        fromAbsRange absRange: NSRange,
        totalScrollbackOverflow offset: Int64
    ) -> NSRange {
        let first = max(0, Int64(absRange.location) - offset)
        let last = max(first, Int64(NSMaxRange(absRange)) - offset)
        return NSRange(location: Int(first), length: Int(last - first))
    }

    static func computedLiveRect(
        numLines: Int32,
        height: Int32,
        width: Int32,
        lineHeight: CGFloat,
        charWidth: CGFloat,
        sideMargins: CGFloat
    ) -> NSRect {
        return NSRect(
            x: sideMargins,
            y: CGFloat(numLines - height) * lineHeight,
            width: charWidth * CGFloat(width),
            height: lineHeight * CGFloat(height)
        )
    }

    static func accessibilityConvertedScreenRect(
        bounds: CGRect,
        primaryScreenHeight: CGFloat?
    ) -> CGRect {
        guard let screenHeight = primaryScreenHeight else {
            return .zero
        }
        var rect = bounds
        rect.origin.y = screenHeight - (bounds.origin.y + bounds.size.height)
        return rect
    }

    static func accessibilityVisualColumn(
        viewX: CGFloat,
        sideMargins: CGFloat,
        visibleOriginX: CGFloat,
        charWidth: CGFloat
    ) -> Int32 {
        guard charWidth > 0 else {
            return 0
        }
        return Int32((viewX - sideMargins - visibleOriginX) / charWidth)
    }

    // MARK: Cluster 1 - Mouse Hover, Scroll Phase, Button Hit-Testing & Mouse Exit

    @objc(swiftShouldIgnoreMomentumScrollForEvent:)
    func swiftShouldIgnoreMomentumScroll(for event: NSEvent) -> Bool {
        DLog("scrollWheel: momentumPhase=\(Self.eventPhaseDescription(event.momentumPhase)), eventPhase=\(Self.eventPhaseDescription(event.phase)), _ignoreMomentumScroll=\(ignoreMomentumScrollFlag)")
        if Self.shouldIgnoreMomentumScroll(
            ignoreFlag: ignoreMomentumScrollFlag,
            momentumPhase: event.momentumPhase,
            eventPhase: event.phase
        ) {
            DLog("  ignore")
            return true
        }
        ignoreMomentumScrollFlag = false
        DLog("scrollWheel:\(event)")
        return false
    }

    @objc(swiftMouseIsOverButtonInEvent:)
    func swiftMouseIsOverButton(in event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        DLog("\(NSStringFromPoint(point))")
        var buttons = terminalButtons ?? []
        if let foldButton = hoverBlockFoldButtonObject as? TerminalButton {
            buttons.append(foldButton)
        }
        if let copyButton = hoverBlockCopyButtonObject as? TerminalButton {
            buttons.append(copyButton)
        }
        DLog("Mouse at \(NSStringFromPoint(point))")
        let directHit = buttons.contains { button in
            DLog("Button \(button) at \(NSStringFromRect(button.desiredFrame))")
            return NSPointInRect(point, button.desiredFrame)
        }
        if directHit {
            return true
        }
        return buttonInPillContainer(at: point) != nil
    }

    @objc(swiftMouseExited:)
    func swiftMouseExited(_ event: NSEvent) {
        DLog("Mouse exited \(self)")
        updateUnderlinedURLs(event)
        hoverBlockCopyButtonObject = nil
        hoverBlockFoldButtonObject = nil
        if let suppressed = indicatorsHelperObject?.suppressedTopRightIdentifiers, !suppressed.isEmpty {
            indicatorsHelperObject?.suppressedTopRightIdentifiers = nil
            requestDelegateRedraw()
        }
        delegate?.textViewShowHoverURL(
            nil,
            anchor: VT100GridWindowedRangeMake(VT100GridCoordRangeMake(-1, -1, -1, -1), -1, -1)
        )
    }

    // MARK: Cluster 2 - Visible Rect, Virtual Offset, Slide/Smear, Suppress Drawing, Tooltips & Margin Color

    @objc(swiftAdjustedDocumentVisibleRectIncludingTopMargin:)
    func swiftAdjustedDocumentVisibleRect(includingTopMargin: Bool) -> NSRect {
        let userScroll = (enclosingScrollView?.verticalScroller as? PTYScroller)?.userScroll ?? false
        if !userScroll {
            let result = bottommostRectExcludingTopMargin(!includingTopMargin)
            DLog("User scroll is off so return bottommost rect of \(NSStringFromRect(result))")
            return result
        }
        let documentVisibleRect = enclosingScrollView?.documentVisibleRect ?? .zero
        let overflow = dataSource?.scrollbackOverflow() ?? 0
        let firstRow = max(0, Int32(documentVisibleRect.origin.y / lineHeight) - overflow) + numberOfIMELinesValue
        let result = visibleRectExcludingTopMargin(!includingTopMargin, startingAtRow: firstRow)
        DLog("adjustedDocumentVisibleRect is \(NSStringFromRect(result))")
        return result
    }

    @objc func swiftVirtualOffset() -> CGFloat {
        let userScroll = (enclosingScrollView?.verticalScroller as? PTYScroller)?.userScroll ?? false
        let margins = CGFloat(iTermPreferences.topBottomMargins())
        if userScroll {
            let rectToDraw = textDrawingHelperVisibleRectExcludingTopMargin()
            DLog("rectToDraw=\(NSStringFromRect(rectToDraw))")
            let offset = Self.computedVirtualOffset(
                userScroll: true,
                visibleRectMinY: rectToDraw.minY,
                numberOfLines: 0,
                height: 0,
                numberOfIMELines: 0,
                lineHeight: lineHeight,
                topBottomMargins: margins
            )
            DLog("Draw document visible rect. virtualOffset=\(offset)")
            return offset
        }
        let height = dataSource?.height() ?? 0
        let numLines = dataSource?.numberOfLines() ?? 0
        let offset = Self.computedVirtualOffset(
            userScroll: false,
            visibleRectMinY: 0,
            numberOfLines: numLines,
            height: height,
            numberOfIMELines: numberOfIMELinesValue,
            lineHeight: lineHeight,
            topBottomMargins: margins
        )
        DLog("Force draw last rows. numberOfLines=\(numLines) height=\(height) lineHeight=\(lineHeight) bottomMargins=\(margins) -> virtualOffset=\(offset)")
        return offset
    }

    @objc(swiftShouldSmoothSlideFrom:to:)
    func swiftShouldSmoothSlide(from: NSRect, to: NSRect) -> Bool {
        return Self.shouldSmoothSlide(
            from: from,
            to: to,
            charWidth: charWidth,
            maxCells: Int(iTermAdvancedSettingsModel.cursorSlideAnimationMaxCells())
        )
    }

    @objc func swiftSmearGateIsOpen() -> Bool {
        let inInteractive = delegate?.textViewInInteractiveApplication() ?? false
        let sinceInput = delegate?.textViewTimeSinceLastUserInput() ?? 0
        let open = Self.isSmearGateOpen(
            animateOnlyInInteractiveApps: animateMovementOnlyInInteractiveApps,
            inInteractiveApp: inInteractive,
            timeSinceLastUserInput: sinceInput,
            inputWindow: iTermAdvancedSettingsModel.cursorAnimationInputWindow()
        )
        if !open {
            if animateMovementOnlyInInteractiveApps && !inInteractive {
                DLog("Not in interactive app")
            } else {
                DLog("No user input in the last \(String(format: "%.2f", sinceInput)) seconds")
            }
        }
        return open
    }

    @objc(swiftVisibleRectExcludingTopMargin:startingAtRow:)
    func swiftVisibleRect(excludingTopMargin: Bool, startingAtRow row: Int32) -> NSRect {
        let docRect = enclosingScrollView?.documentVisibleRect ?? .zero
        return Self.computedVisibleRect(
            documentVisibleRect: docRect,
            startingAtRow: row,
            lineHeight: lineHeight,
            topBottomMargins: CGFloat(iTermPreferences.topBottomMargins()),
            excludeTopMargin: excludingTopMargin
        )
    }

    @objc(swiftDidChangeSuppressDrawing:)
    func swiftDidChangeSuppressDrawing(_ suppressDrawing: Bool) {
        if suppressDrawing {
            layer = CALayer()
        } else {
            layer = nil
        }
        (enclosingScrollView as? PTYScrollView)?.verticalScroller?.needsDisplay = true
    }

    @objc(swiftUpdateTooltipsForButtons:)
    func swiftUpdateTooltips(for buttons: [TerminalButton]) {
        if buttons.isEmpty && haveTooltipsFlag {
            removeAllToolTips()
            haveTooltipsFlag = false
            return
        }
        let needsUpdate = buttons.contains { !NSEqualRects($0.lastTooltipRect, $0.desiredFrame) }
        if needsUpdate {
            DLog("Update tooltips")
            removeAllToolTips()
            for button in buttons {
                addToolTip(button.desiredFrame, owner: button, userData: nil)
                button.lastTooltipRect = button.desiredFrame
            }
            haveTooltipsFlag = true
        }
    }

    @objc(swiftRelativeRangeFromAbsLineRange:)
    func swiftRelativeRange(fromAbsLineRange absRange: NSRange) -> NSRange {
        return Self.relativeLineRange(
            fromAbsRange: absRange,
            totalScrollbackOverflow: dataSource?.totalScrollbackOverflow() ?? 0
        )
    }

    @objc(swiftCurrentMouseCursorCoordinate:)
    func swiftCurrentMouseCursorCoordinate(_ validPtr: UnsafeMutablePointer<ObjCBool>) -> NSPoint {
        guard let currentEvent = NSApp.currentEvent, let window else {
            validPtr.pointee = false
            return .zero
        }
        let mouseLocationInWindow = currentEvent.locationInWindow
        let mouseLocationInScreen = window.convertPoint(toScreen: mouseLocationInWindow)
        let viewFrameInScreen = window.convertToScreen(frame)
        validPtr.pointee = ObjCBool(NSPointInRect(mouseLocationInScreen, viewFrameInScreen))
        return mouseLocationInWindow
    }

    @objc func swiftUpdateMarkedTextAttributes() {
        let attributes: [AnyHashable: Any] = [
            NSAttributedString.Key.backgroundColor: defaultBackgroundColor ?? NSColor.black,
            NSAttributedString.Key.foregroundColor: defaultTextColor() ?? NSColor.white,
            NSAttributedString.Key.font: fontTable?.defaultNonASCIIFont?.font ?? NSFont.systemFont(ofSize: 12),
            NSAttributedString.Key.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.byWord.rawValue
        ]
        setMarkedTextAttributes(attributes)
    }

    @objc func swiftRemoveUnderline() -> Bool {
        guard hasUnderline, let helper = drawingHelperObject else {
            return false
        }
        helper.underlinedRange = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(-1, -1, -1, -1), 0, 0)
        requestDelegateRedraw()
        return true
    }

    @objc func swiftIsInKeyWindow() -> Bool {
        if window?.isKeyWindow == true {
            DLog("\(self) is key window")
            return true
        }
        guard let keyWindow = NSApp.keyWindow else {
            DLog("There is no key window")
            return false
        }
        if String(cString: object_getClassName(keyWindow)) == "NSToolbarFullScreenWindow" {
            let isMain = window?.isMainWindow == true
            DLog("key window is a NSToolbarFullScreenWindow, using my main window status of \(isMain ? 1 : 0) as key status")
            return isMain
        }
        return false
    }

    @objc func swiftColorForMargins() -> NSColor? {
        var current = marginColor
        guard current.enabled.boolValue else {
            return nil
        }
        var defaultBg = VT100MarginColor(
            enabled: true,
            bgColorCode: 0,
            bgGreen: 0,
            bgBlue: 0,
            bgColorMode: ColorModeAlternate
        )
        if VT100MarginColorsEqual(&defaultBg, &current) {
            return nil
        }
        let unprocessed = color(
            forCode: current.bgColorCode,
            green: current.bgGreen,
            blue: current.bgBlue,
            colorMode: current.bgColorMode,
            bold: false,
            faint: false,
            isBackground: true
        )
        return colorMap?.processedBackgroundColor(forBackgroundColor: unprocessed)
    }

    @objc func swiftUpdateMarginColorState() -> Bool {
        let enabledInSettings = iTermAdvancedSettingsModel.extendBackgroundColorIntoMargins()
        var before = marginColor
        var updated = before
        if !marginColorAllowed || !enabledInSettings {
            updated.enabled = false
        } else {
            updated = desiredMarginColor()
        }
        marginColor = updated
        return !VT100MarginColorsEqual(&before, &updated)
    }

    // MARK: Cluster 3 - Selection, Copy & Link Copy

    @objc func swiftSelectCurrentCommand() {
        DLog("selectCurrentCommand")
        guard let subs = delegate?.textViewSubSelectionsOfCurrentCommand(), !subs.isEmpty else {
            return
        }
        selection?.clear()
        selection?.add(subs)
        if iTermPreferences.bool(forKey: kPreferenceKeySelectionCopiesText) {
            copySelectionAccordingToUserPreferences()
        }
    }

    @objc(swiftLogicalMovementHelperForCursorCoordinate:)
    func swiftLogicalMovementHelper(forCursorCoordinate relativeCursorCoord: VT100GridCoord) -> iTermLogicalMovementHelper {
        let overflow = dataSource?.totalScrollbackOverflow() ?? 0
        let cursorCoord = VT100GridAbsCoordMake(relativeCursorCoord.x, Int64(relativeCursorCoord.y) + overflow)
        let extractor = iTermTextExtractor(dataSource: dataSource)
        let helper = iTermLogicalMovementHelper(
            textExtractor: extractor,
            selection: selection,
            cursorCoordinate: cursorCoord,
            width: dataSource?.width() ?? 0,
            numberOfLines: Int64(dataSource?.numberOfLines() ?? 0),
            totalScrollbackOverflow: overflow
        )
        helper.delegate = dataSource
        return helper
    }

    @objc(swiftMoveSelectionEndpoint:inDirection:by:cursorCoord:)
    func swiftMoveSelectionEndpoint(
        _ endpoint: PTYTextViewSelectionEndpoint,
        inDirection direction: PTYTextViewSelectionExtensionDirection,
        by unit: PTYTextViewSelectionExtensionUnit,
        cursorCoord: VT100GridCoord
    ) {
        let helper = swiftLogicalMovementHelper(forCursorCoordinate: cursorCoord)
        let newRange = helper.move(endpoint, in: direction, by: unit)
        withRelativeCoordRange(newRange) { range in
            scrollLineNumberRange(intoView: VT100GridRangeMake(range.start.y, range.end.y - range.start.y))
        }
        if iTermPreferences.bool(forKey: kPreferenceKeySelectionCopiesText) {
            copySelectionAccordingToUserPreferences()
        }
    }

    @objc(swiftLogicalCoordForVisualCoord:)
    func swiftLogicalCoord(forVisualCoord visualCoord: VT100GridCoord) -> VT100GridCoord {
        if !iTermPreferences.bidiEnabled() {
            return visualCoord
        }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        extractor.supportBidi = true
        return extractor.logicalCoord(forVisualCoord: visualCoord)
    }

    @objc func swiftGrowSelectionLeft() -> Bool {
        guard selection?.hasSelection == true else {
            return false
        }
        move(
            .start,
            in: .left,
            by: .word
        )
        return true
    }

    @objc func swiftGrowSelectionRight() {
        guard selection?.hasSelection == true else {
            return
        }
        move(
            .end,
            in: .right,
            by: .word
        )
    }

    @objc(swiftCopyTextInRange:)
    func swiftCopyText(in range: VT100GridCoordRange) -> Bool {
        let text: String?
        if let portholeText = stringForPorthole(in: range) {
            text = portholeText
        } else {
            let extractor = iTermTextExtractor(dataSource: dataSource)
            let windowedRange = VT100GridWindowedRangeMake(range, 0, 0)
            text = extractor.content(
                in: windowedRange,
                attributeProvider: nil,
                nullPolicy: .kiTermTextExtractorNullPolicyMidlineAsSpaceIgnoreTerminal,
                pad: false,
                includeLastNewline: true,
                trimTrailingWhitespace: true,
                cappedAtSize: -1,
                truncateTail: true,
                continuationChars: nil,
                coords: nil,
                deduplicateDECDHL: true
            ) as? String
        }
        if let text, !text.isEmpty {
            _ = copy(text)
            return true
        }
        return false
    }

    @objc(swiftCopyLinkAddressWithEvent:)
    func swiftCopyLinkAddress(with event: NSEvent) {
        let cp = clickPoint(event, allowRightMarginOverflow: false)
        let coord = VT100GridCoordMake(Int32(cp.x), Int32(cp.y))
        guard coord.x >= 0 && coord.y >= 0 else {
            return
        }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        if let url = extractor.urlOfHypertextLink(at: coord, urlId: nil, target: nil) {
            let pasteboard = NSPasteboard.general
            pasteboard.declareTypes([.string], owner: self)
            let copyString = url.absoluteString
            pasteboard.setString(copyString, forType: .string)
            PasteboardHistory.sharedInstance().save(copyString)
            ToastWindowController.showToast(
                withMessage: "Copied",
                duration: 1,
                screenCoordinate: NSEvent.mouseLocation,
                pointSize: 12
            )
        }
    }

    // MARK: Cluster 4 - Annotations, Drag Overlay & Delegate Helpers

    @objc(swiftAddViewForNote:focus:visible:)
    func swiftAddView(forNote annotation: PTYAnnotationReading, focus: Bool, visible: Bool) {
        guard let note = PTYNoteViewController(annotation: annotation) else {
            return
        }
        assignSelf(asNoteDelegate: note)
        notesArray?.add(note)
        if !annotation.stringValue.isEmpty {
            note.sizeToFit()
        }
        refresh()
        note.view.removeFromSuperview()
        addSubview(note.view)
        updateNoteFrames()
        note.setNoteHidden(!visible)
        if visible {
            requestDelegateRedraw()
            if focus {
                note.makeFirstResponder()
            }
            updateAlphaValue()
        }
    }

    @objc func swiftAddNote() {
        guard let selection, selection.hasSelection else {
            return
        }
        withRelativeCoordRange(selection.lastAbsRange.coordRange) { range in
            let annotation = PTYAnnotation()
            dataSource?.addNote(annotation, in: range, focus: true, visible: true)
        }
    }

    @objc func swiftHasAnyAnnotations() -> Bool {
        return subviews.contains { isNote($0) }
    }

    @objc func swiftAnyAnnotationsAreVisible() -> Bool {
        return subviews.contains { isNote($0) && !$0.isHidden }
    }

    @objc(swiftUpdateFileDropTargetsAtWindowPoint:visible:)
    func swiftUpdateFileDropTargets(atWindowPoint point: NSPoint, visible: Bool) {
        if !visible {
            (fileDropOverlayObject as? TerminalFileDropOverlay)?.removeFromSuperview()
            fileDropOverlayObject = nil
            return
        }
        let overlay: TerminalFileDropOverlay
        if let existing = fileDropOverlayObject as? TerminalFileDropOverlay {
            overlay = existing
        } else if let created = TerminalFileDropOverlay(textView: self) {
            overlay = created
            fileDropOverlayObject = created
        } else {
            return
        }
        overlay.windowDropPoint = point
    }

    @objc(swiftSelectionParagraphIsRTLOnAbsoluteLine:)
    func swiftSelectionParagraphIsRTL(onAbsoluteLine absLine: Int64) -> Bool {
        guard let dataSource, iTermPreferences.bidiEnabled() else {
            return false
        }
        let line = absLine - dataSource.totalScrollbackOverflow()
        if line < 0 || line > Int64(Int32.max) {
            return false
        }
        return dataSource.bidiInfo(forLine: Int32(line))?.paragraphIsRTL ?? false
    }

    @objc(swiftSelectionIndexesOnAbsoluteLine:containingCharacter:inRange:)
    func swiftSelectionIndexes(
        onAbsoluteLine absLine: Int64,
        containingCharacter c: unichar,
        in range: NSRange
    ) -> IndexSet? {
        guard let dataSource else {
            return nil
        }
        let overflow = dataSource.totalScrollbackOverflow()
        if absLine < overflow || absLine - overflow > Int64(Int32.max) {
            return nil
        }
        let extractor = iTermTextExtractor(dataSource: dataSource)
        return extractor.indexes(onLine: Int32(absLine - overflow), containingCharacter: c, in: range)
    }

    @objc(swiftImmutableColorMap:didChangeColorForKey:from:to:)
    func swiftImmutableColorMap(
        _ colorMap: iTermColorMapReading,
        didChangeColorForKey theKey: iTermColorMapKey,
        from before: NSColor?,
        to after: NSColor?
    ) {
        if theKey == kColorMapBackground {
            updateScrollerForBackgroundColor()
            enclosingScrollView?.backgroundColor = colorMap.color(forKey: theKey)
            recomputeBadgeLabel()
            delegate?.textViewBackgroundColorDidChange(from: before, to: after)
            delegate?.textViewProcessedBackgroundColorDidChange()
        } else if theKey == kColorMapForeground {
            recomputeBadgeLabel()
            delegate?.textViewForegroundColorDidChange(from: before, to: after)
        } else if theKey == kColorMapCursor {
            delegate?.textViewCursorColorDidChange(from: before, to: after)
        } else if theKey == kColorMapSelection {
            drawingHelperObject?.unfocusedSelectionColor = self.colorMap?.color(forKey: theKey)?.colorDimmed(by: 2.0 / 3.0, towardsGrayLevel: 0.5)
        }
        let useSelectedTextColor = delegate?.textViewShouldUseSelectedTextColor() ?? false
        updatePortholeColors(withUseSelectedTextColor: useSelectedTextColor, deferUpdate: true)
        requestDelegateRedraw()
    }

    @objc func swiftLiveRect() -> NSRect {
        return Self.computedLiveRect(
            numLines: dataSource?.numberOfLines() ?? 0,
            height: dataSource?.height() ?? 0,
            width: dataSource?.width() ?? 0,
            lineHeight: lineHeight,
            charWidth: charWidth,
            sideMargins: CGFloat(iTermPreferences.sideMargins())
        )
    }

    @objc(swiftMouseHandlerStringForUpOrRight:vertical:flags:latin1:)
    func swiftMouseHandlerString(
        forUpOrRight upOrRight: Bool,
        vertical: Bool,
        flags: NSEvent.ModifierFlags,
        latin1 forceLatin1: UnsafeMutablePointer<ObjCBool>
    ) -> String? {
        let downOrLeft = !upOrRight
        var verticalOnly: ObjCBool = false
        if swiftMouseHandlerAlternateScrollModeIsEnabled(verticalOnly: &verticalOnly) {
            forceLatin1.pointee = true
            let rawFlags = UInt32(flags.rawValue)
            let data: Data?
            if vertical {
                data = downOrLeft ? dataSource?.terminalOutput()?.keyArrowDown(rawFlags) : dataSource?.terminalOutput()?.keyArrowUp(rawFlags)
            } else {
                if verticalOnly.boolValue {
                    return nil
                }
                data = downOrLeft ? dataSource?.terminalOutput()?.keyArrowRight(rawFlags) : dataSource?.terminalOutput()?.keyArrowLeft(rawFlags)
            }
            guard let data else {
                return nil
            }
            return String(data: data, encoding: .isoLatin1)
        } else {
            forceLatin1.pointee = false
            if !vertical {
                return ""
            }
            let raw = downOrLeft
                ? iTermAdvancedSettingsModel.alternateMouseScrollStringForDown()
                : iTermAdvancedSettingsModel.alternateMouseScrollStringForUp()
            return raw?.expandingVimSpecialCharacters()
        }
    }

    @objc(swiftMouseHandlerAlternateScrollModeIsEnabledWithVerticalOnly:)
    func swiftMouseHandlerAlternateScrollModeIsEnabled(
        verticalOnly: UnsafeMutablePointer<ObjCBool>
    ) -> Bool {
        if iTermAdvancedSettingsModel.alternateMouseScroll() {
            DLog("Alternate mouse scroll on because of advanced setting having a non-default value")
            verticalOnly.pointee = false
            return true
        }
        if delegate?.textViewAlternateMouseScroll(verticalOnly) == true {
            return true
        }
        return dataSource?.terminalAlternateScrollMode() ?? false
    }

    @objc(swiftAccessibilityConvertScreenRect:)
    func swiftAccessibilityConvertScreenRect(_ bounds: CGRect) -> CGRect {
        let screenHeight = NSScreen.screens.first?.frame.height
        let rect = Self.accessibilityConvertedScreenRect(bounds: bounds, primaryScreenHeight: screenHeight)
        if screenHeight != nil {
            DLog("accessibilityConvertScreenRect:\(NSStringFromRect(bounds)) -> \(NSStringFromRect(rect))")
        } else {
            DLog("accessibilityConvertScreenRect:\(NSStringFromRect(bounds)) -> \(NSStringFromRect(rect)) [fail]")
        }
        return rect
    }

    @objc(swiftAccessibilityHelperCoordForPoint:)
    func swiftAccessibilityHelperCoord(forPoint accessibilityScreenPosition: NSPoint) -> VT100GridCoord {
        let locationInTextView = viewPoint(fromAccessibilityScreenPoint: accessibilityScreenPosition)
        let visibleRect = enclosingScrollView?.documentVisibleRect ?? .zero
        let visualX = Self.accessibilityVisualColumn(
            viewX: locationInTextView.x,
            sideMargins: CGFloat(iTermPreferences.sideMargins()),
            visibleOriginX: visibleRect.origin.x,
            charWidth: charWidth
        )
        let y = lineHeight > 0 ? Int32(locationInTextView.y / lineHeight) : 0
        let x = PTYTextView.accessibilityLogicalX(forVisualX: visualX, bidiInfo: dataSource?.bidiInfo(forLine: y))
        return VT100GridCoordMake(x, accessibilityHelperAccessibilityLineNumber(forLineNumber: y))
    }
}

// MARK: - Extend URL Search Results Across Soft Boundaries
