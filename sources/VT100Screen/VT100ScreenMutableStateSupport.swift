//
//  VT100ScreenMutableStateSupport.swift
//  iTerm2SharedARC
//

import AppKit
import Foundation
import simd

struct VT100ScreenTmuxStateSnapshot {
    let inAltScreen: Bool
    let altSavedCursor: VT100GridCoord?
    let cursor: VT100GridCoord
    let scrollRegionRows: VT100GridRange
    let cursorVisibleForSideEffect: Bool
    let cursorVisibleOverride: Bool?
    let tabStops: [Int]
    let insertMode: Bool
    let cursorMode: Bool
    let keypadMode: Bool
    let mouseMode: MouseMode
    let mouseFormat: MouseFormat
    let wraparoundMode: Bool?
    let pendingOutput: Data?
    let bracketedPasteMode: Bool
    let paneKeyMode: String?
    let deferredTokens: [VT100Token]

    static func parse(_ state: [AnyHashable: Any]) -> VT100ScreenTmuxStateSnapshot {
        let inAltScreen = intValue(state[kStateDictSavedGrid]) != 0

        let altSavedCursor: VT100GridCoord?
        if inAltScreen,
           let altSavedX = state[kStateDictAltSavedCX] as? NSNumber,
           let altSavedY = state[kStateDictAltSavedCY] as? NSNumber {
            altSavedCursor = VT100GridCoordMake(altSavedX.int32Value, altSavedY.int32Value)
        } else {
            altSavedCursor = nil
        }

        let cursor = VT100GridCoordMake(
            intValue(state[kStateDictCursorX]),
            intValue(state[kStateDictCursorY])
        )
        let top = intValue(state[kStateDictScrollRegionUpper])
        let bottom = intValue(state[kStateDictScrollRegionLower])
        let scrollRegionRows = VT100GridRangeMake(top, bottom - top + 1)

        let cursorVisibleForSideEffect = boolValue(state[kStateDictCursorMode])
        let cursorVisibleOverride = (state[kStateDictCursorMode] as? NSNumber).map { $0.intValue != 0 }

        var tabStops: [Int] = []
        var maxTab = 0
        if let explicitStops = state[kStateDictTabstops] as? [NSNumber] {
            tabStops.reserveCapacity(explicitStops.count + 125)
            for number in explicitStops {
                let value = number.intValue
                tabStops.append(value)
                maxTab = max(maxTab, value)
            }
        }
        for i in stride(from: 0, to: 1000, by: 8) where i > maxTab {
            tabStops.append(i)
        }

        let insertMode = boolValue(state[kStateDictInsertMode])
        let cursorMode = boolValue(state[kStateDictKCursorMode])
        let keypadMode = boolValue(state[kStateDictKKeypadMode])

        let mouseMode: MouseMode
        if boolValue(state[kStateDictMouseStandardMode]) {
            mouseMode = .MOUSE_REPORTING_NORMAL
        } else if boolValue(state[kStateDictMouseButtonMode]) {
            mouseMode = .MOUSE_REPORTING_BUTTON_MOTION
        } else if boolValue(state[kStateDictMouseAnyMode]) {
            mouseMode = .MOUSE_REPORTING_ALL_MOTION
        } else {
            mouseMode = .MOUSE_REPORTING_NONE
        }

        // NOTE: You can get both SGR and UTF8 set. In that case SGR takes priority.
        // See comment in tmux's input_key_get_mouse().
        let mouseFormat: MouseFormat
        if boolValue(state[kStateDictMouseSGRMode]) {
            mouseFormat = .MOUSE_FORMAT_SGR
        } else if boolValue(state[kStateDictMouseUTF8Mode]) {
            mouseFormat = .MOUSE_FORMAT_XTERM_EXT
        } else {
            mouseFormat = .MOUSE_FORMAT_XTERM
        }

        let wraparoundMode = (state[kStateDictWrapMode] as? NSNumber).map { $0.intValue != 0 }

        let rawPending = state[kTmuxWindowOpenerStatePendingOutput] as? Data
        let pendingOutput = (rawPending?.isEmpty == false) ? rawPending : nil

        let bracketedPasteMode = boolValue(state[kStateDictBracketedPasteMode])
        let paneKeyMode = state[kStateDictPaneKeyMode] as? String
        let deferredTokens = (state[kTmuxWindowOpenerStateDeferredTokens] as? [Any])?
            .compactMap { $0 as? VT100Token } ?? []

        return VT100ScreenTmuxStateSnapshot(
            inAltScreen: inAltScreen,
            altSavedCursor: altSavedCursor,
            cursor: cursor,
            scrollRegionRows: scrollRegionRows,
            cursorVisibleForSideEffect: cursorVisibleForSideEffect,
            cursorVisibleOverride: cursorVisibleOverride,
            tabStops: tabStops,
            insertMode: insertMode,
            cursorMode: cursorMode,
            keypadMode: keypadMode,
            mouseMode: mouseMode,
            mouseFormat: mouseFormat,
            wraparoundMode: wraparoundMode,
            pendingOutput: pendingOutput,
            bracketedPasteMode: bracketedPasteMode,
            paneKeyMode: paneKeyMode,
            deferredTokens: deferredTokens
        )
    }

    private static func intValue(_ value: Any?) -> Int32 {
        (value as? NSNumber)?.int32Value ?? 0
    }

    private static func boolValue(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? false
    }
}

enum VT100ScreenColorPaletteBuilder {
    static func lerpLAB(_ t: CGFloat, _ lab1: iTermLABColor, _ lab2: iTermLABColor) -> iTermLABColor {
        iTermLABColor(
            l: lab1.l + t * (lab2.l - lab1.l),
            a: lab1.a + t * (lab2.a - lab1.a),
            b: lab1.b + t * (lab2.b - lab1.b)
        )
    }

    // https://gist.github.com/jake-stewart/0a8ea46159a7da2c808e5be2177e1783
    static func harmonious256Colors(
        base8: [iTermLABColor],
        background: iTermLABColor,
        foreground: iTermLABColor,
        useP3: Bool
    ) -> [NSColor] {
        it_assert(base8.count == 8, "Expected 8 base ANSI colors")
        guard base8.count >= 8 else {
            return []
        }

        func labToColor(_ lab: iTermLABColor) -> NSColor {
            if useP3 {
                let p3 = iTermP3FromLAB(lab)
                return NSColor(displayP3Red: p3.r, green: p3.g, blue: p3.b, alpha: 1)
            }
            let srgb = iTermSRGBFromLAB(lab)
            return NSColor(srgbRed: srgb.r, green: srgb.g, blue: srgb.b, alpha: 1)
        }

        var colors: [NSColor] = []
        colors.reserveCapacity(240)

        for r in 0..<6 {
            let rt = CGFloat(r) / 5.0
            let c0 = lerpLAB(rt, background, base8[1])
            let c1 = lerpLAB(rt, base8[2], base8[3])
            let c2 = lerpLAB(rt, base8[4], base8[5])
            let c3 = lerpLAB(rt, base8[6], foreground)

            for g in 0..<6 {
                let gt = CGFloat(g) / 5.0
                let c4 = lerpLAB(gt, c0, c1)
                let c5 = lerpLAB(gt, c2, c3)

                for b in 0..<6 {
                    let bt = CGFloat(b) / 5.0
                    let c6 = lerpLAB(bt, c4, c5)
                    colors.append(labToColor(c6))
                }
            }
        }

        for i in 0..<24 {
            let t = CGFloat(i + 1) / 25.0
            colors.append(labToColor(lerpLAB(t, background, foreground)))
        }

        return colors
    }

    static func slotColorDictionary(from slot: SavedColorsSlot) -> [NSNumber: Any] {
        let indexed = slot.indexedColors
        let limit = min(Int(kColorMapNumberOf8BitColors), indexed.count)
        guard limit > 16 else {
            return [:]
        }
        var dict: [NSNumber: Any] = [:]
        dict.reserveCapacity(limit - 16)
        for i in 16..<limit {
            dict[NSNumber(value: Int(kColorMap8bitBase) + i)] = indexed[i]
        }
        return dict
    }
}

enum VT100ScreenAidRegistryPolicy {
    struct PruneResult: Equatable {
        let survivingStack: [String]
        let keysToRemove: Set<String>
    }

    static func planPrune(
        openAidStack: [String],
        markEntryAliveByAid: [String: Bool]
    ) -> PruneResult {
        var survivingStack: [String] = []
        var keysToRemove: Set<String> = []
        var liveAids: Set<String> = []

        for aid in openAidStack {
            if markEntryAliveByAid[aid] == true {
                survivingStack.append(aid)
                liveAids.insert(aid)
            } else if markEntryAliveByAid[aid] != nil {
                keysToRemove.insert(aid)
            }
        }

        // Also drop any marksByAid entries not in the pruned stack.
        for aid in markEntryAliveByAid.keys where !liveAids.contains(aid) {
            keysToRemove.insert(aid)
        }

        return PruneResult(survivingStack: survivingStack, keysToRemove: keysToRemove)
    }

    struct RebuildResult {
        let survivingStack: [String]
        let rebuiltMap: [String: VT100ScreenMark]
    }

    static func planRebuild(
        openAidStack: [String],
        treeMarksByAid: [String: VT100ScreenMark]
    ) -> RebuildResult {
        var survivingStack: [String] = []
        var rebuiltMap: [String: VT100ScreenMark] = [:]

        for aid in openAidStack {
            guard let mark = treeMarksByAid[aid] else {
                continue
            }
            rebuiltMap[aid] = mark
            survivingStack.append(aid)
        }

        return RebuildResult(survivingStack: survivingStack, rebuiltMap: rebuiltMap)
    }
}

enum VT100ScreenHighlightColor {
    static let foregroundKey = "kHighlightForegroundColor"
    static let backgroundKey = "kHighlightBackgroundColor"

    static func screenCharColors(
        foreground: NSColor?,
        background: NSColor?
    ) -> (fg: screen_char_t, bg: screen_char_t) {
        var fg = screen_char_t()
        var bg = screen_char_t()

        if let fgColor = foreground?.usingColorSpace(.genericRGB) {
            fg.foregroundColor = clampedByte(fgColor.redComponent)
            fg.fgGreen = clampedByte(fgColor.greenComponent)
            fg.fgBlue = clampedByte(fgColor.blueComponent)
            fg.foregroundColorMode = UInt32(ColorMode24bit.rawValue)
        }

        if let bgColor = background?.usingColorSpace(.genericRGB) {
            bg.backgroundColor = clampedByte(bgColor.redComponent)
            bg.bgGreen = clampedByte(bgColor.greenComponent)
            bg.bgBlue = clampedByte(bgColor.blueComponent)
            bg.backgroundColorMode = UInt32(ColorMode24bit.rawValue)
        }

        return (fg, bg)
    }

    private static func clampedByte(_ component: CGFloat) -> UInt32 {
        let scaled = component * 255.0
        let clamped = min(max(scaled, 0.0), 255.0)
        return UInt32(clamped)
    }
}

enum VT100ScreenSSHEndBanner {
    static func message(terminatingCount count: Int, newLocation sshLocation: String?) -> String {
        let preamble: String
        if count > 1 {
            preamble = "\(count) ssh sessions ended"
        } else {
            preamble = "ssh exited"
        }
        if let sshLocation {
            return "\(preamble) — now at \(sshLocation)."
        }
        return "\(preamble)."
    }
}

extension VT100ScreenMutableState {
    // MARK: - URLs

    @objc(linkTextInRange:basedAtAbsoluteLineNumber:URL:)
    func linkText(in range: NSRange, basedAtAbsoluteLineNumber absoluteLineNumber: Int64, url: iTermURL) {
        let lineNumber = absoluteLineNumber - cumulativeScrollbackOverflow - Int64(numberOfScrollbackLines)
        if lineNumber < 0 {
            return
        }
        let gridRun = currentGrid.gridRun(from: range, relativeToRow: Int32(lineNumber))
        if gridRun.length > 0 {
            linkRun(gridRun, with: url)
        }
    }

    @objc(linkRun:withURL:)
    func linkRun(_ run: VT100GridRun, with url: iTermURL) {
        for case let value as NSValue in currentGrid.rects(for: run) {
            let rect = value.gridRectValue()
            currentGrid.setURL(url, inRectFrom: rect.origin, to: VT100GridRectMax(rect))
        }
    }

    // MARK: - Highlighting

    @objc(highlightTextInRange:basedAtAbsoluteLineNumber:colors:)
    func highlightText(
        in range: NSRange,
        basedAtAbsoluteLineNumber absoluteLineNumber: Int64,
        colors: [AnyHashable: Any]
    ) {
        let lineNumber = absoluteLineNumber - cumulativeScrollbackOverflow - Int64(numberOfScrollbackLines)
        let gridRun = currentGrid.gridRun(from: range, relativeToRow: Int32(lineNumber))
        DLog("Highlight range \(NSStringFromRange(range)) with colors \(colors) at lineNumber \(lineNumber) giving grid run \(VT100GridRunDescription(gridRun))")

        if gridRun.length > 0 {
            let foreground = colors[VT100ScreenHighlightColor.foregroundKey] as? NSColor
            let background = colors[VT100ScreenHighlightColor.backgroundKey] as? NSColor
            highlightRun(gridRun, withForegroundColor: foreground, backgroundColor: background)
        }
    }

    @objc(setSGR:inRun:)
    func setSGR(_ csi: CSIParam, in run: VT100GridRun) {
        DLog("Really set SGR of run \(VT100GridRunDescription(run)) to \(CSIParamDescription(csi) ?? "")")

        for case let value as NSValue in currentGrid.rects(for: run) {
            let rect = value.gridRectValue()
            currentGrid.setSGR(csi, inRectFrom: rect.origin, to: VT100GridRectMax(rect))
        }
    }

    @objc(highlightRun:withForegroundColor:backgroundColor:)
    func highlightRun(_ run: VT100GridRun, withForegroundColor fgColor: NSColor?, backgroundColor bgColor: NSColor?) {
        DLog("Really highlight run \(VT100GridRunDescription(run)) fg=\(String(describing: fgColor)) bg=\(String(describing: bgColor))")

        let colors = VT100ScreenHighlightColor.screenCharColors(
            foreground: fgColor,
            background: bgColor
        )
        let applyFg = ObjCBool(fgColor != nil)
        let applyBg = ObjCBool(bgColor != nil)

        for case let value as NSValue in currentGrid.rects(for: run) {
            let rect = value.gridRectValue()
            currentGrid.setBackgroundColor(
                colors.bg,
                applyBg: applyBg.boolValue,
                foregroundColor: colors.fg,
                applyFg: applyFg.boolValue,
                inRectFrom: rect.origin,
                to: VT100GridRectMax(rect)
            )
        }
    }

    // MARK: - Color

    @objc(loadInitialColorTable)
    func loadInitialColorTable() {
        mutateColorMap { colorMap in
            if colorMap.harmonize {
                self.setHarmonious256Colors(in: colorMap)
            } else {
                self.setStandard256Colors(in: colorMap)
            }
        }
    }

    private func setHarmonious256Colors(in colorMap: iTermColorMap) {
        let srgbColorSpace = NSColorSpace.sRGB
        func labForKey(_ key: Int32) -> iTermLABColor {
            let c = colorMap.fastColor(forKey: key, colorSpace: srgbColorSpace)
            let srgb = iTermSRGBColor(r: CGFloat(c.x), g: CGFloat(c.y), b: CGFloat(c.z))
            return iTermLABFromSRGB(srgb)
        }

        let base8 = (0..<8).map { labForKey(kColorMapAnsiBlack + Int32($0)) }
        let bg = labForKey(kColorMapBackground)
        let fg = labForKey(kColorMapForeground)
        let colors = VT100ScreenColorPaletteBuilder.harmonious256Colors(
            base8: base8,
            background: bg,
            foreground: fg,
            useP3: iTermAdvancedSettingsModel.p3()
        )
        for (offset, color) in colors.enumerated() {
            colorMap.setColor(color, forKey: kColorMap8bitBase + 16 + Int32(offset))
        }
    }

    private func setStandard256Colors(in colorMap: iTermColorMap) {
        for i in 16..<256 {
            let color = NSColor(forAnsi256ColorIndex: Int32(i))
            colorMap.setColor(color, forKey: kColorMap8bitBase + Int32(i))
        }
    }

    @objc(setColorsFromDictionary:harmonize:)
    func setColors(from dict: [NSNumber: Any], harmonize: Bool) {
        mutateColorMap { colorMap in
            colorMap.harmonize = harmonize
            for (key, value) in dict {
                if value is NSNull {
                    colorMap.setColor(nil, forKey: key.int32Value)
                } else if let color = value as? NSColor {
                    colorMap.setColor(color, forKey: key.int32Value)
                }
            }
        }
    }

    @objc(setColor:forKey:)
    func setColor(_ color: NSColor?, forKey key: Int32) {
        mutateColorMap { colorMap in
            colorMap.setColor(color, forKey: key)
        }
    }

    @objc(darknessDidChange)
    func darknessDidChange() {
        if let terminal, terminal.sendUnsolicitedDarkModeDSR {
            terminal.sendDarkModeDSR()
        }
    }

    @objc(restoreColorsFromSlot:)
    func restoreColors(from slot: SavedColorsSlot) {
        let dict = VT100ScreenColorPaletteBuilder.slotColorDictionary(from: slot)
        setColors(from: dict, harmonize: colorMap.harmonize)
        // Pause so that HTML logging gets an up-to-date colormap before the next token.
        // Unmanaged because it will set the profile and this avoids reentrant syncs/joined side effects.
        addUnmanagedPausedSideEffect({ delegate, unpauser in
            delegate.screenRestoreColors(from: slot)
            unpauser.unpause()
        }, name: "restore colors from slot")
    }

    // MARK: - OSC 133 Aid Registry

    @objc(pruneAidRegistry)
    func pruneAidRegistry() {
        let stack = openAidStack.compactMap { $0 as? String }
        DLog("pruneAidRegistry begin: marksByAid.count=\(marksByAid.count) openAidStack=\(stack)")

        var markEntryAliveByAid: [String: Bool] = [:]
        markEntryAliveByAid.reserveCapacity(marksByAid.count)
        for case let (aid as String, mark as VT100ScreenMark) in marksByAid {
            markEntryAliveByAid[aid] = (mark.entry != nil)
        }

        let plan = VT100ScreenAidRegistryPolicy.planPrune(
            openAidStack: stack,
            markEntryAliveByAid: markEntryAliveByAid
        )
        for aid in plan.keysToRemove {
            if let mark = marksByAid[aid] as? VT100ScreenMark {
                DLog("pruneAidRegistry: dropping aid=\(aid) (mark=\(mark) entry=\(String(describing: mark.entry)))")
            }
            marksByAid.removeObject(forKey: aid)
        }
        openAidStack.removeAllObjects()
        openAidStack.addObjects(from: plan.survivingStack)
        DLog("pruneAidRegistry end: marksByAid.count=\(marksByAid.count) openAidStack=\(openAidStack)")
    }

    @objc(rebuildAidStateFromIntervalTree)
    func rebuildAidStateFromIntervalTree() {
        RLog("rebuildAidStateFromIntervalTree begin: restoredStack=\(openAidStack)")
        marksByAid.removeAllObjects()
        guard openAidStack.count > 0 else {
            DLog("rebuildAidStateFromIntervalTree: empty stack, nothing to rebuild")
            return
        }

        var treeMarksByAid: [String: VT100ScreenMark] = [:]
        let enumerator = intervalTree.forwardLimitEnumerator()
        while let objects = enumerator.nextObject() as? [Any] {
            for case let mark as VT100ScreenMark in objects {
                if let aid = mark.aid {
                    treeMarksByAid[aid] = mark
                }
            }
        }
        DLog("rebuildAidStateFromIntervalTree: found \(treeMarksByAid.count) aid'd marks in tree: \(Array(treeMarksByAid.keys))")

        let stack = openAidStack.compactMap { $0 as? String }
        let plan = VT100ScreenAidRegistryPolicy.planRebuild(
            openAidStack: stack,
            treeMarksByAid: treeMarksByAid
        )
        for (aid, mark) in plan.rebuiltMap {
            marksByAid[aid] = mark
        }
        openAidStack.removeAllObjects()
        openAidStack.addObjects(from: plan.survivingStack)
        DLog("rebuildAidStateFromIntervalTree end: marksByAid.count=\(marksByAid.count) openAidStack=\(openAidStack)")
    }

    // MARK: - Tmux

    @objc(setTmuxState:)
    func setTmux(_ state: [AnyHashable: Any]) {
        let snapshot = VT100ScreenTmuxStateSnapshot.parse(state)
        if snapshot.inAltScreen, let oldAlt = altGrid {
            // Alt and primary have been populated with each other's content.
            altGrid = primaryGrid
            primaryGrid = oldAlt
            // After swapping grid pointers, the read-only state's grids still reference old copies.
            // Mark all cells dirty to force a full resync during mergeFrom:.
            primaryGrid.markAllCharsDirty(true, updateTimestamps: false)
            altGrid?.markAllCharsDirty(true, updateTimestamps: false)
            // The grid swap changes which buffer the on-screen folds belong to.
            markFoldCacheDirty()
        }

        if let altSavedCursor = snapshot.altSavedCursor {
            primaryGrid.cursor = altSavedCursor
            terminal?.setSavedCursorPosition(primaryGrid.cursor)
        }

        currentGrid.cursorX = snapshot.cursor.x
        currentGrid.cursorY = snapshot.cursor.y
        currentGrid.scrollRegionRows = snapshot.scrollRegionRows
        let cursorVisibleForSideEffect = snapshot.cursorVisibleForSideEffect
        addSideEffect({ delegate in
            delegate.screenSetCursorVisible(cursorVisibleForSideEffect)
        }, name: "set tmux state")

        tabStops.removeAllObjects()
        for stop in snapshot.tabStops {
            tabStops.add(NSNumber(value: stop))
        }
        DLog("tmux tabstops set to \(tabStops)")

        if let cursorVisible = snapshot.cursorVisibleOverride {
            terminalSetCursorVisible(cursorVisible)
        }

        if let wrap = snapshot.wraparoundMode {
            terminal?.wraparoundMode = wrap
        }

        if let pendingOutput = snapshot.pendingOutput,
           let length = Int32(exactly: pendingOutput.count),
           length > 0 {
            pendingOutput.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    terminal?.parser.putStreamData(base.assumingMemoryBound(to: CChar.self), length: length)
                }
            }
        }

        if let terminal {
            terminal.insertMode = snapshot.insertMode
            terminal.cursorMode = snapshot.cursorMode
            terminal.keypadMode = snapshot.keypadMode
            terminal.mouseMode = snapshot.mouseMode
            terminal.mouseFormat = snapshot.mouseFormat
            // Gracefully degrades to NO on tmux versions that lack bracket_paste_flag.
            terminal.bracketedPasteMode = snapshot.bracketedPasteMode
        }

        // pane_key_mode is exposed by tmux 3.5+ and reports how the application running
        // in the pane has asked for keys to be encoded. Older tmux versions return an
        // empty string, which we leave alone.
        applyTmuxPaneKeyMode(snapshot.paneKeyMode)

        // These arrived before the pane had a session and change state the snapshot above can't
        // restore, like user variables. Execute them after the cursor is restored so anything they
        // record lands on the cursor's line.
        for token in snapshot.deferredTokens {
            DLog("Execute deferred tmux token \(token)")
            terminal?.execute(token)
        }
    }

    @objc(applyTmuxPaneKeyMode:)
    func applyTmuxPaneKeyMode(_ paneKeyMode: String?) {
        // Only the modifyOtherKeys level is applied. We never encode keys with the
        // Kitty keyboard protocol in a tmux pane (see -[VT100Terminal keyReportingFlags]),
        // so a Kitty value, which carries no modifyOtherKeys level, changes nothing.
        guard let mode = TmuxPaneKeyMode.mode(for: paneKeyMode),
              mode.modifyOtherKeys >= 0,
              let modifiers = terminal?.sendModifiers,
              modifiers.count > 4 else {
            return
        }
        modifiers[4] = NSNumber(value: mode.modifyOtherKeys)
        terminalDidChangeSendModifiers()
    }

    // MARK: - SSH

    @objc(sshEndBannerTerminatingCount:newLocation:)
    func sshEndBannerTerminatingCount(_ count: Int, newLocation sshLocation: String?) -> String {
        VT100ScreenSSHEndBanner.message(terminatingCount: count, newLocation: sshLocation)
    }

    // MARK: - Character Sets, Tab Stops & Columns

    @objc(setCharacterSet:usesLineDrawingMode:)
    func setCharacterSet(_ charset: Int32, usesLineDrawingMode lineDrawingMode: Bool) {
        let key = NSNumber(value: charset)
        if lineDrawingMode {
            charsetUsesLineDrawingMode.add(key)
        } else {
            charsetUsesLineDrawingMode.remove(key)
        }
    }

    @objc(setInitialTabStops)
    func setInitialTabStops() {
        tabStops.removeAllObjects()
        let stops = VT100ScreenTabStopPolicy.initialTabStops(
            defaultWidth: Int(iTermAdvancedSettingsModel.defaultTabStopWidth())
        )
        for stop in stops {
            tabStops.add(NSNumber(value: stop))
        }
        DLog("Initial tabstops set to \(tabStops)")
    }

    @objc(tabStopAfterColumn:)
    func tabStopAfterColumn(_ lowerBound: Int32) -> Int32 {
        let stopSet = Set(tabStops.compactMap { ($0 as? NSNumber)?.intValue })
        return Int32(VT100ScreenTabStopPolicy.tabStopAfter(
            column: Int(lowerBound),
            gridWidth: Int(width),
            tabStops: stopSet
        ))
    }

    @objc(setTabStopAtCursor)
    func setTabStopAtCursor() {
        if currentGrid.cursorX < currentGrid.size.width {
            tabStops.add(NSNumber(value: currentGrid.cursorX))
            DLog("Set tabstop at cursor. Is now \(tabStops)")
        }
    }

    @objc(removeTabStopAtCursor)
    func removeTabStopAtCursor() {
        if currentGrid.cursorX < currentGrid.size.width {
            tabStops.remove(NSNumber(value: currentGrid.cursorX))
            DLog("Remove tabstop at \(currentGrid.cursorX)")
        }
    }

    @objc(haveTabStopAt:)
    func haveTabStop(at x: Int32) -> Bool {
        tabStops.contains(NSNumber(value: x))
    }

    @objc(backTab:)
    func backTab(_ n: Int32) {
        let stopSet = Set(tabStops.compactMap { ($0 as? NSNumber)?.intValue })
        let result = VT100ScreenTabStopPolicy.cursorXAfterBackTab(
            from: Int(currentGrid.cursorX),
            count: Int(n),
            tabStops: stopSet
        )
        currentGrid.cursorX = Int32(result.cursorX)
        if result.moved {
            clearTriggerLine()
        }
    }

    @objc(insertColumns:)
    func insertColumns(_ n: Int32) {
        guard !cursorOutsideLeftRightMargin,
              !cursorOutsideTopBottomMargin,
              n > 0 else {
            return
        }
        for y in currentGrid.topMargin...currentGrid.bottomMargin {
            currentGrid.insert(
                currentGrid.defaultChar,
                externalAttributes: nil,
                at: VT100GridCoordMake(currentGrid.cursor.x, y),
                times: n
            )
        }
    }

    @objc(deleteColumns:)
    func deleteColumns(_ n: Int32) {
        guard !cursorOutsideLeftRightMargin,
              !cursorOutsideTopBottomMargin,
              n > 0 else {
            return
        }
        for y in currentGrid.topMargin...currentGrid.bottomMargin {
            currentGrid.deleteChars(
                n,
                startingAt: VT100GridCoordMake(currentGrid.cursor.x, y)
            )
        }
    }

    // MARK: - Composer & Restored Banners

    @objc(movePromptUnderComposerIfNeeded)
    func movePromptUnderComposerIfNeeded() {
        guard terminal?.softAlternateScreenMode != true else {
            return
        }
        let desired = config?.desiredComposerRows?.intValue
        guard let end = VT100ScreenComposerLayoutPolicy.contentEndRowBeforeComposer(
            gridHeight: Int(height),
            desiredComposerRows: desired
        ) else {
            return
        }
        ensureContentEnds(at: Int32(end))
    }

    @objc(absLineOfCursor)
    func absLineOfCursor() -> Int64 {
        cumulativeScrollbackOverflow + Int64(numberOfScrollbackLines) + Int64(currentGrid.cursor.y)
    }

    @objc(appendArchiveRestoredBanner)
    func appendArchiveRestoredBanner() {
        appendRestoredBanner("Archive Restored")
    }

    @objc(appendSessionRestoredBanner)
    func appendSessionRestoredBanner() {
        let message = VT100ScreenRestoredBannerPolicy.sessionRestoredMessage(date: Date())
        appendRestoredBanner(message)
    }

    @objc(appendRestoredBanner:)
    func appendRestoredBanner(_ message: String) {
        let yBefore = currentGrid.cursor.y
        appendBannerMessage(message)
        let delta = currentGrid.cursor.y - yBefore
        if let updatedY = VT100ScreenRestoredBannerPolicy.updatedPreferredCursorY(
            currentPreferredY: currentGrid.preferredCursorPosition.y,
            cursorDeltaY: delta,
            gridHeight: currentGrid.size.height
        ) {
            var coord = currentGrid.preferredCursorPosition
            coord.y = updatedY
            currentGrid.preferredCursorPosition = coord
        }
    }

    @objc(appendBannerMessage:)
    func appendBannerMessage(_ message: String) {
        performBlockWithoutTriggers {
            self.reallyAppendBannerMessage(message)
        }
    }

    private func reallyAppendBannerMessage(_ message: String) {
        RLog("Append banner \(message)")
        guard let terminal else {
            return
        }
        let saved = terminal.graphicRendition
        if currentGrid.cursor.x > 0 {
            appendCarriageReturnLineFeed()
        }

        terminal.graphicRendition = VT100ScreenRestoredBannerPolicy.systemMessageRendition(from: saved)
        currentGrid.defaultChar = terminal.defaultChar

        eraseLine(beforeCursor: true, afterCursor: true, decProtect: false)
        appendString(atCursor: message)

        currentGrid.cursorX = 0
        currentGrid.preferredCursorPosition = currentGrid.cursor

        terminal.graphicRendition = saved
        currentGrid.defaultChar = terminal.defaultChar

        appendCarriageReturnLineFeed()
    }

    // MARK: - Inline Image Downloads

    @discardableResult
    @objc(confirmBigDownloadWithBeforeSize:afterSize:name:delegate:queue:unpauser:)
    func confirmBigDownload(
        beforeSize sizeBefore: Int,
        afterSize: Int,
        name: String,
        delegate: VT100ScreenDelegate,
        queue: DispatchQueue,
        unpauser: Unpauser
    ) -> Bool {
        if VT100ScreenBigDownloadPolicy.crossesConfirmationThreshold(
            sizeBefore: sizeBefore,
            sizeAfter: afterSize,
            threshold: VT100ScreenBigFileDownloadThreshold
        ) {
            if !delegate.screenConfirmDownloadNamed(name, canExceedSize: VT100ScreenBigFileDownloadThreshold) {
                RLog("Aborting big download")
                queue.async { [weak self] in
                    self?.stopTerminalReceivingFile()
                    unpauser.unpause()
                }
                return false
            }
        }
        unpauser.unpause()
        return true
    }

    @objc(stopTerminalReceivingFile)
    func stopTerminalReceivingFile() {
        terminal?.stopReceivingFile()
        fileReceiptEndedUnexpectedly()
    }

    @objc(fileReceiptEndedUnexpectedly)
    func fileReceiptEndedUnexpectedly() {
        inlineImageHelper = nil
        // Delegate may join to call [terminal stopReceivingFile], so use unmanaged to avoid reentrancy.
        addUnmanagedPausedSideEffect({ delegate, unpauser in
            delegate.screenFileReceiptEndedUnexpectedly()
            unpauser.unpause()
        }, name: "file receipt ended unexpectedly")
    }
}

// MARK: - Pure Policies (Wave 12)

enum VT100ScreenTabStopPolicy {
    static func initialTabStops(defaultWidth: Int, windowWidth: Int = 1000) -> [Int] {
        let width = max(1, defaultWidth)
        return Array(stride(from: 0, to: windowWidth, by: width))
    }

    static func tabStopAfter(column lowerBound: Int, gridWidth: Int, tabStops: Set<Int>) -> Int {
        guard gridWidth > 1 else {
            return max(0, gridWidth - 1)
        }
        let upper = gridWidth - 1
        if lowerBound + 1 < upper {
            for i in (lowerBound + 1)..<upper where tabStops.contains(i) {
                return i
            }
        }
        return upper
    }

    static func cursorXAfterBackTab(
        from startX: Int,
        count: Int,
        tabStops: Set<Int>
    ) -> (cursorX: Int, moved: Bool) {
        guard count > 0, startX > 0 else {
            return (startX, false)
        }
        var x = startX
        var moved = false
        for _ in 0..<count where x > 0 {
            x -= 1
            while !tabStops.contains(x) && x > 0 {
                x -= 1
            }
            moved = true
        }
        return (x, moved)
    }
}

enum VT100ScreenComposerLayoutPolicy {
    static func contentEndRowBeforeComposer(gridHeight: Int, desiredComposerRows: Int?) -> Int? {
        let minimumRows = 1
        guard let desired = desiredComposerRows, gridHeight > minimumRows else {
            return nil
        }
        var end = max(minimumRows, gridHeight - desired)
        if end >= gridHeight {
            end = gridHeight - 2
        }
        if end < 1 {
            end = 1
        }
        return end
    }
}

enum VT100ScreenRestoredBannerPolicy {
    static func sessionRestoredMessage(date: Date, formatter: DateFormatter? = nil) -> String {
        let dateFormatter: DateFormatter
        if let formatter {
            dateFormatter = formatter
        } else {
            dateFormatter = DateFormatter()
            dateFormatter.dateStyle = .medium
            dateFormatter.timeStyle = .short
        }
        return "Session Contents Restored on \(dateFormatter.string(from: date))"
    }

    static func updatedPreferredCursorY(
        currentPreferredY: Int32,
        cursorDeltaY: Int32,
        gridHeight: Int32
    ) -> Int32? {
        guard currentPreferredY >= 0 && currentPreferredY + 1 < gridHeight else {
            return nil
        }
        return max(0, min(gridHeight - 1, currentPreferredY + cursorDeltaY))
    }

    static func systemMessageRendition(from saved: VT100GraphicRendition) -> VT100GraphicRendition {
        var temp = saved
        temp.fgColorMode = ColorModeAlternate
        temp.fgColorCode = Int32(ALTSEM_SYSTEM_MESSAGE)
        temp.bgColorMode = ColorModeAlternate
        temp.bgColorCode = Int32(ALTSEM_SYSTEM_MESSAGE)
        temp.hasDualModeFg = false
        temp.hasDualModeBg = false
        return temp
    }
}

enum VT100ScreenBigDownloadPolicy {
    static func crossesConfirmationThreshold(sizeBefore: Int, sizeAfter: Int, threshold: Int) -> Bool {
        sizeBefore < threshold && sizeAfter >= threshold
    }
}

@objc final class VT100ScreenTokenDiscardPolicy: NSObject {
    @objc static func shouldDiscardToken(
        exited: Bool,
        terminalEnabled: Bool,
        highPriority: Bool,
        isTmuxGateway: Bool,
        hasMuteCoprocess: Bool,
        suppressAllOutput: Bool,
        isSSHMeta: Bool
    ) -> Bool {
        if exited || !terminalEnabled {
            return true
        }
        if !highPriority && !isTmuxGateway && hasMuteCoprocess {
            // SSH conductor meta tokens must be processed even while muting a coprocess.
            return !isSSHMeta
        }
        if suppressAllOutput {
            return true
        }
        return false
    }
}

// MARK: - Delegate Conformances

extension VT100ScreenMutableState: iTermColorMapDelegate {
    public func colorMap(
        _ colorMap: iTermColorMap,
        didChangeColorForKey theKey: iTermColorMapKey,
        from before: NSColor?,
        to after: NSColor?
    ) {
        iTermGCD.assertMainQueueSafe()
        guard let delegate = sideEffectPerformer?.sideEffectPerformingScreenDelegate(),
              let immutableColorMap = mainThreadCopy?.colorMap else {
            return
        }
        delegate.immutableColorMap(immutableColorMap, didChangeColorForKey: theKey, from: before, to: after)
    }

    public func colorMap(_ colorMap: iTermColorMap, dimmingAmountDidChangeTo dimmingAmount: Double) {
        iTermGCD.assertMainQueueSafe()
        guard let delegate = sideEffectPerformer?.sideEffectPerformingScreenDelegate(),
              let immutableColorMap = mainThreadCopy?.colorMap else {
            return
        }
        delegate.immutableColorMap(immutableColorMap, dimmingAmountDidChangeTo: dimmingAmount)
    }

    public func colorMap(_ colorMap: iTermColorMap, mutingAmountDidChangeTo mutingAmount: Double) {
        iTermGCD.assertMainQueueSafe()
        guard let delegate = sideEffectPerformer?.sideEffectPerformingScreenDelegate(),
              let immutableColorMap = mainThreadCopy?.colorMap else {
            return
        }
        delegate.immutableColorMap(immutableColorMap, mutingAmountDidChangeTo: mutingAmount)
    }
}

extension VT100ScreenMutableState: iTermTemporaryDoubleBufferedGridControllerDelegate {
    public func temporaryDoubleBufferedGridSavedState() -> PTYTextViewSynchronousUpdateState {
        let state = PTYTextViewSynchronousUpdateState()
        if let gridCopy = currentGrid.copy() {
            gridCopy.delegate = self
            state.grid = gridCopy
        }
        state.colorMap = colorMap.copy()
        state.cursorVisible = (temporaryDoubleBuffer?.explicit == true) ? cursorVisible : true
        return state
    }

    public func temporaryDoubleBufferedGridDidExpire() {
        currentGrid.isAllDirty = true
        redrawSoon()
    }
}

extension VT100ScreenMutableState: PathSnifferDelegate, StatFileProtocol {
    func pathSniffer(
        _ pathSniffer: PathSniffer,
        didDetectPath path: String,
        inRange range: VT100GridAbsCoordRange
    ) {
        DLog("Detected \(path) at \(VT100GridAbsCoordRangeDescription(range))")
        let pathMark = PathMark(remoteHost: lastRemoteHost, path: path)
        mutableIntervalTree().add(pathMark, with: interval(for: range))
    }

    func stat(
        _ path: String,
        queue: DispatchQueue,
        completion: @escaping (Int32, UnsafePointer<stat>?) -> Void
    ) {
        addSideEffect({ delegate in
            delegate.screenStatPath(path, queue: queue, completion: completion)
        }, name: "stat path")
    }
}

// MARK: - Wave 20: Host Resolution & OSC 7

enum VT100ScreenHostResolutionPolicy {
    struct ParsedRemoteHost: Equatable {
        let user: String?
        let host: String?
    }

    struct ResolvedHost: Equatable {
        let host: String
        let user: String
        let locality: VT100RemoteHostLocality
        let localityVerified: Bool
        let rememberVerifiedLocalHostname: String?
        let rememberLocalHostname: String?
    }

    static func parseUserAndHost(from unsafeRemoteHost: String) -> ParsedRemoteHost {
        // Search backwards because Windows UPN format includes an @ in the user name.
        let remoteHost = unsafeRemoteHost
            .components(separatedBy: CharacterSet.controlCharacters)
            .joined()
        if let atRange = remoteHost.range(of: "@", options: .backwards) {
            let user = String(remoteHost[..<atRange.lowerBound])
            let host = String(remoteHost[atRange.upperBound...])
            return ParsedRemoteHost(user: user, host: host.isEmpty ? nil : host)
        }
        return ParsedRemoteHost(user: nil, host: remoteHost)
    }

    static func resolveHost(
        host rawHost: String?,
        user rawUser: String?,
        viaSSHIntegration: Bool,
        machineLocality: VT100RemoteHostLocality,
        lastHost: String?,
        lastUser: String?,
        lastLocality: VT100RemoteHostLocality,
        lastLocalityVerified: Bool,
        isThisMachine: (String) -> Bool
    ) -> ResolvedHost {
        let hostWasProvided = (rawHost != nil)
        let host = rawHost ?? lastHost ?? ""
        let user = rawUser ?? lastUser ?? ""
        let locality: VT100RemoteHostLocality
        let localityVerified: Bool
        var rememberVerified: String? = nil
        var rememberLocal: String? = nil

        if viaSSHIntegration {
            locality = .remote
            localityVerified = true
        } else if machineLocality != .unknown {
            locality = machineLocality
            localityVerified = true
            if locality == .localhost && hostWasProvided && !host.isEmpty {
                rememberVerified = host
            }
        } else if !hostWasProvided {
            locality = lastLocality
            localityVerified = lastLocalityVerified
        } else if isThisMachine(host) {
            locality = .localhost
            localityVerified = false
            rememberLocal = host
        } else {
            locality = .remote
            localityVerified = false
        }

        return ResolvedHost(
            host: host,
            user: user,
            locality: locality,
            localityVerified: localityVerified,
            rememberVerifiedLocalHostname: rememberVerified,
            rememberLocalHostname: rememberLocal
        )
    }
}

enum VT100ScreenOSC7Policy {
    struct NormalizedOSC7: Equatable {
        let host: String?
        let user: String?
    }

    private static func hexDigitValue(_ byte: UInt8) -> Int? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return Int(byte - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return Int(byte - UInt8(ascii: "a") + 10)
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return Int(byte - UInt8(ascii: "A") + 10)
        default:
            return nil
        }
    }

    /// Percent-decode `encoded` to raw bytes and interpret them as ISO Latin-1.
    static func latin1String(fromPercentEncodedPath encoded: String) -> String? {
        let bytes = Array(encoded.utf8)
        var decoded = [UInt8]()
        decoded.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "%"),
               i + 2 < bytes.count,
               let hi = hexDigitValue(bytes[i + 1]),
               let lo = hexDigitValue(bytes[i + 2]) {
                decoded.append(UInt8((hi << 4) | lo))
                i += 3
            } else {
                decoded.append(bytes[i])
                i += 1
            }
        }
        return String(bytes: decoded, encoding: .isoLatin1)
    }

    static func path(from components: URLComponents) -> String {
        let path = components.path
        if !path.isEmpty || components.percentEncodedPath.isEmpty {
            return path
        }
        guard let latin1 = latin1String(fromPercentEncodedPath: components.percentEncodedPath),
              !latin1.isEmpty else {
            return path
        }
        DLog("OSC 7 path \(components.percentEncodedPath) was not valid UTF-8; decoded as ISO Latin-1: \(latin1)")
        return latin1
    }

    static func machineID(from components: URLComponents) -> String? {
        for item in components.queryItems ?? [] where item.name == "machineID" {
            return item.value ?? ""
        }
        return nil
    }

    static func normalize(
        host rawHost: String?,
        user rawUser: String?,
        machineLocality: VT100RemoteHostLocality,
        lastHostName: String?
    ) -> NormalizedOSC7 {
        var host = rawHost
        var user = rawUser

        if user?.isEmpty ?? true {
            if host?.isEmpty ?? true ||
                host?.caseInsensitiveCompare(lastHostName ?? "") == .orderedSame {
                user = nil
            } else {
                user = ""
            }
        }

        if host?.isEmpty ?? true, machineLocality != .unknown {
            host = nil
        }

        return NormalizedOSC7(host: host, user: user)
    }

    static func shouldIgnoreTokenlessReport(
        machineLocality: VT100RemoteHostLocality,
        fromShellIntegration: Bool,
        verifiedWindowOpen: Bool
    ) -> Bool {
        return machineLocality == .unknown && !fromShellIntegration && verifiedWindowOpen
    }

    static func shouldSetHost(
        host: String?,
        user: String?,
        machineLocality: VT100RemoteHostLocality
    ) -> Bool {
        return (host?.isEmpty == false) || user != nil || machineLocality != .unknown
    }
}

extension VT100ScreenMutableState {
    @objc(setRemoteHostFromString:)
    func setRemoteHostFrom(_ unsafeRemoteHost: String) {
        DLog("Set remote host to \(unsafeRemoteHost) \(self)")
        let parsed = VT100ScreenHostResolutionPolicy.parseUserAndHost(from: unsafeRemoteHost)
        setHost(parsed.host, user: parsed.user, viaSSHIntegration: false, completion: {})
    }

    @objc(setHost:user:viaSSHIntegration:completion:)
    func setHost(
        _ host: String?,
        user: String?,
        viaSSHIntegration: Bool,
        completion: @escaping () -> Void
    ) {
        setHost(
            host,
            user: user,
            viaSSHIntegration: viaSSHIntegration,
            machineLocality: .unknown,
            lastRemoteHost: lastRemoteHost,
            completion: completion
        )
    }

    func setHost(
        _ host: String?,
        user: String?,
        viaSSHIntegration: Bool,
        machineLocality: VT100RemoteHostLocality,
        lastRemoteHost: VT100RemoteHostReading?,
        completion: @escaping () -> Void
    ) {
        let resolved = VT100ScreenHostResolutionPolicy.resolveHost(
            host: host,
            user: user,
            viaSSHIntegration: viaSSHIntegration,
            machineLocality: machineLocality,
            lastHost: lastRemoteHost?.hostname,
            lastUser: lastRemoteHost?.username,
            lastLocality: lastRemoteHost?.localityState ?? .unknown,
            lastLocalityVerified: lastRemoteHost?.localityVerified ?? false,
            isThisMachine: { Host.it_hostnameIsThisMachine($0) }
        )
        if let verified = resolved.rememberVerifiedLocalHostname {
            Host.it_rememberVerifiedLocalHostname(verified)
        }
        if let local = resolved.rememberLocalHostname {
            Host.it_rememberLocalHostname(local)
        }
        setHost(
            resolved.host,
            user: resolved.user,
            viaSSHIntegration: viaSSHIntegration,
            locality: resolved.locality,
            localityVerified: resolved.localityVerified,
            completion: completion
        )
    }

    @objc(setWorkingDirectoryFromURLString:)
    func setWorkingDirectoryFromURLString(_ urlString: String) {
        DLog("terminalSetWorkingDirectoryURL:\(urlString)")
        guard !urlString.isEmpty,
              let url = URL(string: urlString),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            DLog("OSC 7 URL did not parse; dropping report: \(urlString)")
            return
        }
        let path = VT100ScreenOSC7Policy.path(from: components)
        let machineID = VT100ScreenOSC7Policy.machineID(from: components)
        guard iTermAdvancedSettingsModel.acceptOSC7() else {
            return
        }

        let machineLocality = iTermMachineIdentity.locality(forToken: machineID)
        let fromShellIntegration = (machineID?.isEmpty == false)
        if machineLocality != .unknown {
            markVerifiedOSC7WindowOpen()
        } else if VT100ScreenOSC7Policy.shouldIgnoreTokenlessReport(
            machineLocality: machineLocality,
            fromShellIntegration: fromShellIntegration,
            verifiedWindowOpen: isVerifiedOSC7WindowOpen()
        ) {
            DLog("Ignoring tokenless OSC 7 \(urlString) in the same prompt as a verified report")
            return
        }

        let lastHost = lastRemoteHost
        let normalized = VT100ScreenOSC7Policy.normalize(
            host: components.host,
            user: components.user,
            machineLocality: machineLocality,
            lastHostName: lastHost?.hostname
        )
        let completion: () -> Void = { [weak self] in
            self?.setPathFromURL(path, fromShellIntegration: fromShellIntegration)
        }
        if VT100ScreenOSC7Policy.shouldSetHost(
            host: normalized.host,
            user: normalized.user,
            machineLocality: machineLocality
        ) {
            setHost(
                normalized.host,
                user: normalized.user,
                viaSSHIntegration: false,
                machineLocality: machineLocality,
                lastRemoteHost: lastHost,
                completion: completion
            )
        } else {
            completion()
        }
    }

    func setPathFromURL(_ path: String, fromShellIntegration: Bool) {
        guard !path.isEmpty else {
            return
        }
        currentDirectoryDidChange(to: path) { [weak self] in
            guard let self, !fromShellIntegration else {
                return
            }
            _ = self.insertNewlinesBeforeAddingPromptMark(afterPrompt: true)
            _ = self.setPromptStartLine(
                self.numberOfScrollbackLines + self.cursorY - 1,
                detectedByTrigger: false,
                aid: nil
            )
        }
    }
}

// MARK: - Wave 20: State Restoration

enum VT100ScreenStateRestorationPolicy {
    enum TerminalStateKey {
        static let vt100Terminal = "VT100Terminal"
        static let savedColors = "SavedColors"
        static let tabStops = "TabStops"
        static let lineDrawingCharacterSets = "LineDrawingCharacterSets"
        static let remoteHost = "RemoteHost"
        static let path = "Path"
    }

    static func hasValidGridPayload(in dictionary: NSDictionary) -> Bool {
        return dictionary["PrimaryGridV2"] != nil || dictionary["PrimaryGrid"] != nil
    }

    static func primaryGridKey(in dictionary: NSDictionary) -> String {
        return dictionary["PrimaryGridV2"] != nil ? "PrimaryGridV2" : "PrimaryGrid"
    }

    static func altGridKey(in dictionary: NSDictionary) -> String {
        return dictionary["AltGridV2"] != nil ? "AltGridV2" : "AltGrid"
    }

    static func shouldSelectPrimaryGridAfterRestore(
        wasOnPrimary: Bool,
        includeRestorationBanner: Bool
    ) -> Bool {
        return wasOnPrimary || includeRestorationBanner
    }

    static func sanitizedOpenAidStack(from raw: Any?) -> [String] {
        guard let array = raw as? [Any] else {
            return []
        }
        return array.compactMap { $0 as? String }
    }
}

extension VT100ScreenMutableState {
    private static let numCharsets = 4

    @objc(restoreFromDictionary:includeRestorationBanner:reattached:isArchive:largeContentProvider:)
    func restore(
        from dictionary: [AnyHashable: Any],
        includeRestorationBanner: Bool,
        reattached: Bool,
        isArchive: Bool,
        largeContentProvider: iTermLargeContentProvider?
    ) {
        let dict = dictionary as NSDictionary
        guard VT100ScreenStateRestorationPolicy.hasValidGridPayload(in: dict) else {
            return
        }
        if altGrid == nil {
            altGrid = primaryGrid.copy()
        }
        let screenState = dict[kScreenStateKey] as? NSDictionary
        if let screenState {
            let isPrimary = (screenState[kScreenStateCurrentGridIsPrimaryKey] as? NSNumber)?.boolValue ?? false
            if isPrimary {
                currentGrid = primaryGrid
            } else if let altGrid {
                currentGrid = altGrid
            }
        }

        if screenState != nil {
            restoreGrids(from: dict, includeRestorationBanner: includeRestorationBanner)
            let lineBufferDict = dict["LineBuffer"] as? [AnyHashable: Any] ?? [:]
            if let lineBuffer = LineBuffer(dictionary: lineBufferDict, maintainBidiInfo: true) {
                lineBuffer.maintainBidiInfo = true
                lineBuffer.setMaxLines(Int32(truncatingIfNeeded: Int64(maxScrollbackLines) + Int64(height)))
                if !unlimitedScrollback {
                    lineBuffer.dropExcessLines(withWidth: width)
                }
                installRestoredLineBuffer(lineBuffer)
            }
        }
        if includeRestorationBanner && iTermAdvancedSettingsModel.showSessionRestoredBanner() {
            if isArchive {
                appendArchiveRestoredBanner()
            } else {
                appendSessionRestoredBanner()
            }
        }

        recordRestoredCursorState(
            withAbsLine: absLineOfCursor(),
            gridHeight: currentGrid.size.height,
            offsetFromPreferred: currentGrid.cursor.y - currentGrid.preferredCursorPosition.y
        )

        guard let screenState else {
            return
        }
        let rawProgress = (screenState[kScreenStateProgressKey] as? NSNumber)?.intValue ?? 0
        progress = VT100ScreenProgress(rawValue: rawProgress) ?? .stopped
        openAidStack.removeAllObjects()
        let restoredAidStack = VT100ScreenStateRestorationPolicy.sanitizedOpenAidStack(
            from: screenState[kScreenStateOpenAidStackKey]
        )
        if !restoredAidStack.isEmpty {
            openAidStack.addObjects(from: restoredAidStack)
            RLog("restoreFromDictionary: restored openAidStack=\(openAidStack)")
        } else {
            DLog("restoreFromDictionary: no openAidStack in saved state (pre-feature or empty)")
        }
        if let blocks = screenState[kScreenStateBlockStartAbsLineKey] as? [AnyHashable: Any] {
            blockStartAbsLine.it_merge(from: blocks)
        }
        blocksGeneration = 1
        if let rawProtected = (screenState[kScreenStateProtectedMode] as? NSNumber)?.uintValue,
           let mode = VT100TerminalProtectedMode(rawValue: rawProtected) {
            protectedMode = mode
        } else {
            protectedMode = VT100TerminalProtectedMode(rawValue: 0) ?? .none
        }
        loadPromptStateDictionary(screenState[kScreenStatePromptStateKey] as? [AnyHashable: Any])
        tabStops.removeAllObjects()
        if let restoredTabStops = screenState[kScreenStateTabStopsKey] as? [Any] {
            tabStops.addObjects(from: restoredTabStops)
        }
        DLog("Restored tabstops: \(tabStops)")

        if let terminalDict = screenState[kScreenStateTerminalKey] as? [AnyHashable: Any] {
            terminal?.setStateFrom(terminalDict)
        }
        if let lineDrawingModes = screenState[kScreenStateLineDrawingModeKey] as? [NSNumber] {
            let count = min(Self.numCharsets, lineDrawingModes.count)
            for i in 0..<count {
                setCharacterSet(Int32(i), usesLineDrawingMode: lineDrawingModes[i].boolValue)
            }
        }

        let guidOfLastCommandMark = screenState[kScreenStateLastCommandMarkKey] as? String
        if reattached {
            let x = (screenState[kScreenStateCommandStartXKey] as? NSNumber)?.int32Value ?? 0
            let y = (screenState[kScreenStateCommandStartYKey] as? NSNumber)?.int64Value ?? 0
            setCommandStartCoordWithoutSideEffects(VT100GridAbsCoordMake(x, y))
            if let nextStart = screenState[kScreenStateNextCommandOutputStartKey] as? NSDictionary {
                startOfRunningCommandOutput = nextStart.gridAbsCoord()
            }
            markAppendedTextSinceCommandExecuted()
        }
        cursorVisible = (screenState[kScreenStateCursorVisibleKey] as? NSNumber)?.boolValue ?? false
        trackCursorLineMovement = (screenState[kScreenStateTrackCursorLineMovementKey] as? NSNumber)?.boolValue ?? false
        if let outputRange = screenState[kScreenStateLastCommandOutputRangeKey] as? NSDictionary {
            lastCommandOutputRange = outputRange.gridAbsCoordRange()
        }
        shellIntegrationInstalled = (screenState[kScreenStateShellIntegrationInstalledKey] as? NSNumber)?.boolValue ?? false

        if let intervalTreeDict = screenState[kScreenStateIntervalTreeKey] as? [AnyHashable: Any] {
            if !mutableIntervalTree().restore(
                fromGraphRecord: intervalTreeDict,
                offset: 0,
                largeContentProvider: largeContentProvider
            ) {
                mutableIntervalTree().restore(from: intervalTreeDict)
            }
        }
        fixUpDeserializedIntervalTree(
            mutableIntervalTree(),
            visible: true,
            guidOfLastCommandMark: guidOfLastCommandMark,
            progenitorRCDataSource: progenitorRCDataSource(),
            mainRCDataSource: mainRCDataSource()
        )

        if let savedIntervalTreeDict = screenState[kScreenStateSavedIntervalTreeKey] as? [AnyHashable: Any] {
            if !mutableSavedIntervalTree().restore(
                fromGraphRecord: savedIntervalTreeDict,
                offset: 0,
                largeContentProvider: largeContentProvider
            ) {
                mutableSavedIntervalTree().restore(from: savedIntervalTreeDict)
            }
        }
        if let savedProgenitor = savedTreeMutationThreadDataSource as? ResilientCoordinateDataSource {
            fixUpDeserializedIntervalTree(
                mutableSavedIntervalTree(),
                visible: false,
                guidOfLastCommandMark: guidOfLastCommandMark,
                progenitorRCDataSource: savedProgenitor,
                mainRCDataSource: savedTreeMainThreadDataSource as? ResilientCoordinateDataSource
            )
        }

        if let interval = lastPromptMark?.entry?.interval {
            let gridRange = lineNumberRange(of: interval)
            lastPromptLine = Int64(gridRange.location) + cumulativeScrollbackOverflow
        }

        reloadMarkCache()
        addSideEffect({ delegate in
            delegate.screenSendModifiersDidChange()
        }, name: "restore from dictionary")
    }

    private func restoreGrids(from dictionary: NSDictionary, includeRestorationBanner: Bool) {
        let onPrimary = (currentGrid === primaryGrid)
        primaryGrid.delegate = nil
        altGrid?.delegate = nil
        altGrid = nil

        let primaryKey = VT100ScreenStateRestorationPolicy.primaryGridKey(in: dictionary)
        let restoredPrimary = makeGrid(from: dictionary[primaryKey] as? [AnyHashable: Any])
            ?? makeGrid(with: VT100GridSizeMake(2, 2))
        if let defaultChar = terminal?.defaultChar {
            restoredPrimary.defaultChar = defaultChar
        }
        primaryGrid = restoredPrimary

        let altKey = VT100ScreenStateRestorationPolicy.altGridKey(in: dictionary)
        if let altDict = dictionary[altKey] as? [AnyHashable: Any], !altDict.isEmpty,
           let restoredAlt = makeGrid(from: altDict) {
            altGrid = restoredAlt
        }
        if altGrid == nil {
            altGrid = makeGrid(with: restoredPrimary.size)
        }
        if let defaultChar = terminal?.defaultChar {
            altGrid?.defaultChar = defaultChar
        }

        if VT100ScreenStateRestorationPolicy.shouldSelectPrimaryGridAfterRestore(
            wasOnPrimary: onPrimary,
            includeRestorationBanner: includeRestorationBanner
        ) {
            currentGrid = primaryGrid
        } else if let altGrid {
            currentGrid = altGrid
        }
    }

    private func fixUpDeserializedIntervalTree(
        _ intervalTree: EventuallyConsistentIntervalTree,
        visible: Bool,
        guidOfLastCommandMark: String?,
        progenitorRCDataSource: ResilientCoordinateDataSource,
        mainRCDataSource: ResilientCoordinateDataSource?
    ) {
        it_assert(VT100ScreenMutableState.performingJoinedBlock)
        markFoldCacheDirty()
        var foldMarksByGuid = [String: FoldMark]()
        var portholeMarksByGuid = [String: PortholeMark]()
        var rcHolders = [ResilientCoordinateHolder]()

        for case let objects as [Any] in intervalTree.forwardLimitEnumerator() {
            for object in objects {
                if let holder = object as? ResilientCoordinateHolder {
                    rcHolders.append(holder)
                }
                if let screenMark = object as? VT100ScreenMark {
                    attachDelegate(toRestoredScreenMark: screenMark)
                    if screenMark.guid == guidOfLastCommandMark {
                        lastCommandMark = screenMark
                    }
                    if screenMark.name != nil {
                        namedMarks.append(screenMark)
                        namedMarksDirty = true
                    }
                } else if let annotation = object as? PTYAnnotationReading {
                    if visible {
                        let note = annotation.doppelganger()
                        addSideEffect({ delegate in
                            delegate.screenDidAddNote(note, focus: false, visible: true)
                        }, name: "fix up deserialized interval tree 2")
                    }
                } else if let imageMark = object as? iTermImageMarkReading {
                    if let code = imageMark.imageCode {
                        ScreenCharClearProvisionalFlagForImageWithCode(code.int32Value)
                    }
                } else if let foldMark = object as? FoldMark {
                    foldMark.recursivelyClearProvisionalFlagForSavedImageMarks()
                    foldMarksByGuid[foldMark.guid] = foldMark
                } else if let portholeMark = object as? PortholeMark {
                    portholeMarksByGuid[portholeMark.guid] = portholeMark
                }
            }
        }

        it_assert(VT100ScreenMutableState.performingJoinedBlock)
        guard !rcHolders.isEmpty else {
            return
        }

        for holder in rcHolders {
            holder.bindUnresolvedResilientCoordinates(to: progenitorRCDataSource)
        }
        let progenitorFoldLookup: (String) -> FoldMark? = { foldMarksByGuid[$0] }
        let progenitorPortholeLookup: (String) -> PortholeMark? = { portholeMarksByGuid[$0] }
        for holder in rcHolders {
            guard let mark = holder as? VT100ScreenMark else {
                continue
            }
            mark.resolveUnresolvedRCs(
                foldLookup: progenitorFoldLookup,
                portholeMarkLookup: progenitorPortholeLookup
            )
        }

        guard let mainDS = mainRCDataSource else {
            return
        }
        let doppelgangerFoldLookup: (String) -> FoldMark? = {
            foldMarksByGuid[$0]?.doppelganger() as? FoldMark
        }
        let doppelgangerPortholeLookup: (String) -> PortholeMark? = {
            portholeMarksByGuid[$0]?.doppelganger() as? PortholeMark
        }
        for holder in rcHolders {
            guard let mark = holder as? VT100ScreenMark,
                  let dop = mark.doppelganger() as? VT100ScreenMark else {
                continue
            }
            dop.bindUnresolvedResilientCoordinates(to: mainDS)
            dop.resolveUnresolvedRCs(
                foldLookup: doppelgangerFoldLookup,
                portholeMarkLookup: doppelgangerPortholeLookup
            )
        }
        rebuildAidStateFromIntervalTree()
    }

    @objc(restoreFromSavedState:)
    func restore(fromSavedState terminalState: [AnyHashable: Any]) {
        typealias Key = VT100ScreenStateRestorationPolicy.TerminalStateKey
        if let terminalDict = terminalState[Key.vt100Terminal] as? [AnyHashable: Any] {
            terminal?.setStateFrom(terminalDict)
        }
        if let colorData = terminalState[Key.savedColors] as? Data,
           let slot = SavedColorsSlot.from(data: colorData) {
            setColors(from: slot.indexedColorsDictionary, harmonize: colorMap.harmonize)
        }
        if let tabStopsArray = terminalState[Key.tabStops] as? [Any] {
            tabStops = NSMutableSet(array: tabStopsArray)
        }
        if let lineDrawingCharsetsArray = terminalState[Key.lineDrawingCharacterSets] as? [Any] {
            charsetUsesLineDrawingMode = NSMutableSet(array: lineDrawingCharsetsArray)
        }
        if let remoteHostDictionary = terminalState[Key.remoteHost] as? [AnyHashable: Any],
           let remoteHost = VT100RemoteHost(dictionary: remoteHostDictionary) {
            setHost(
                remoteHost.hostname ?? "",
                user: remoteHost.username ?? "",
                viaSSHIntegration: true,
                locality: remoteHost.localityState,
                localityVerified: remoteHost.localityVerified,
                completion: {}
            )
        } else {
            setHost(nil, user: nil, viaSSHIntegration: true, completion: {})
        }
        if let path = terminalState[Key.path] as? String {
            setPathFromURL(path, fromShellIntegration: false)
        }
    }
}

// MARK: - Wave 24: Buffer Clear, Marks, Prompt/Command Lifecycle, Working Directory & Tree Swap

enum VT100ScreenBufferClearPolicy {
    static func preservedCommandStartAfterClear(
        commandStartCoord: VT100GridAbsCoord,
        currentPromptRange: VT100GridAbsCoordRange
    ) -> VT100GridCoord {
        guard commandStartCoord.x >= 0 else {
            return VT100GridCoordMake(-1, -1)
        }
        let numberOfPromptLines: Int32
        if VT100GridAbsCoordEquals(currentPromptRange.start, currentPromptRange.end) {
            numberOfPromptLines = 1
        } else {
            numberOfPromptLines = max(1, Int32(currentPromptRange.end.y - currentPromptRange.start.y + 1))
        }
        return VT100GridCoordMake(commandStartCoord.x, numberOfPromptLines - 1)
    }

    static func clampedClearFromAbsoluteLine(_ unsafeAbsLine: Int64, cumulativeOverflow: Int64) -> Int64 {
        max(cumulativeOverflow, unsafeAbsLine)
    }

    static func lastDeadIntervalLocation(cumulativeOverflow: Int64, width: Int32) -> Int64 {
        cumulativeOverflow * Int64(width + 1)
    }

    static func shiftedAbsCoordRangeAfterScrollbackClear(
        _ range: VT100GridAbsCoordRange,
        historyLines: Int32
    ) -> VT100GridAbsCoordRange {
        var shifted = range
        shifted.start.y -= Int64(historyLines)
        shifted.end.y -= Int64(historyLines)
        // Clamp to valid coordinates to prevent negative interval limits.
        if shifted.end.y < 0 {
            shifted.end.y = 0
            shifted.end.x = 0
        }
        if shifted.start.y < 0 {
            shifted.start.y = 0
            shifted.start.x = 0
        }
        return shifted
    }

    static func cursorYAfterRemoveLastLine(
        cursorX: Int32,
        cursorY: Int32,
        linesAppended: Int32,
        linesToPop: Int32
    ) -> Int32 {
        // One of the lines "removed" will be the one the cursor is on. Don't need to move it up for that one.
        let adjustment: Int32 = cursorX > 0 ? 1 : 0
        let linesRemoved = max(0, linesAppended - linesToPop)
        return max(0, cursorY - linesRemoved + adjustment)
    }

    static func scrollCountForComposerClear(
        markEndAbsY: Int64,
        scrollbackLines: Int32,
        totalScrollbackOverflow: Int64
    ) -> Int32? {
        let gridOrigin = Int64(scrollbackLines) + totalScrollbackOverflow
        guard markEndAbsY > gridOrigin else {
            return nil
        }
        return Int32(markEndAbsY - gridOrigin - 1)
    }

    static func truncatedSpannerLength(
        noteLocation: Int64,
        screenIntervalLocation: Int64
    ) -> Int64? {
        guard noteLocation < screenIntervalLocation else {
            return nil
        }
        // Subtract 1 because end coord is inclusive of y even when x is 0.
        return screenIntervalLocation - noteLocation - 1
    }

    static func shouldQuellBell(
        now: TimeInterval,
        lastBell: TimeInterval,
        rateLimit: TimeInterval
    ) -> Bool {
        (now - lastBell) < rateLimit
    }
}

enum VT100ScreenPromptAndCommandPolicy {
    static func firstLinePreview(of command: String) -> String {
        if let newlineIndex = command.firstIndex(of: "\n") {
            return String(command[..<newlineIndex])
        }
        return command
    }

    static func normalizedOutputStart(
        cursor: VT100GridCoord,
        scrollbackLines: Int32,
        cumulativeOverflow: Int64
    ) -> VT100GridAbsCoord {
        var start = VT100GridAbsCoordMake(
            cursor.x,
            Int64(cursor.y) + Int64(scrollbackLines) + cumulativeOverflow
        )
        if start.x > 0 {
            start.x = 0
            start.y += 1
        }
        return start
    }

    static func shouldUsePausedSideEffectForCommandEnd(
        secureEventInputEnabled: Bool,
        autoComposerEnabled: Bool
    ) -> Bool {
        secureEventInputEnabled || autoComposerEnabled
    }

    static func workingDirectoryPushType(
        pushed: Bool,
        hasToken: Bool
    ) -> VT100ScreenWorkingDirectoryPushType {
        if !pushed {
            return .pull
        }
        return hasToken ? .weakPush : .strongPush
    }

    static func shouldShortCircuitPromptStart(
        didAnything: Bool,
        detectedByTrigger: Bool,
        currentPromptStart: VT100GridAbsCoord,
        newCoord: VT100GridAbsCoord
    ) -> Bool {
        !didAnything && !detectedByTrigger && VT100GridAbsCoordEquals(currentPromptStart, newCoord)
    }

    struct PromptAidBookkeeping: Equatable {
        let aidToDropFromReuse: String?
        let shouldRemoveCollisionFromStack: Bool
        let parentAid: String?
        let ancestorAids: [String]?
    }

    static func promptAidBookkeeping(
        previousAid: String?,
        newAid: String?,
        newAidAlreadyInRegistry: Bool,
        openAidStack: [String]
    ) -> PromptAidBookkeeping {
        let aidToDropFromReuse: String? = (previousAid != nil && previousAid != newAid) ? previousAid : nil
        var effectiveStack = openAidStack
        if let drop = aidToDropFromReuse {
            effectiveStack.removeAll { $0 == drop }
        }
        guard let newAid else {
            return PromptAidBookkeeping(
                aidToDropFromReuse: aidToDropFromReuse,
                shouldRemoveCollisionFromStack: false,
                parentAid: nil,
                ancestorAids: nil
            )
        }
        let shouldRemoveCollision = newAidAlreadyInRegistry
        if shouldRemoveCollision {
            effectiveStack.removeAll { $0 == newAid }
        }
        return PromptAidBookkeeping(
            aidToDropFromReuse: aidToDropFromReuse,
            shouldRemoveCollisionFromStack: shouldRemoveCollision,
            parentAid: effectiveStack.last,
            ancestorAids: effectiveStack.isEmpty ? nil : effectiveStack
        )
    }

    static func shouldScrollWholeScreenForTriggerPrompt(
        rangeStartY: Int64,
        numberOfLines: Int32,
        cumulativeOverflow: Int64
    ) -> Bool {
        rangeStartY == Int64(numberOfLines) + cumulativeOverflow - 1
    }

    static func markAbsCoordRange(
        line: Int64,
        column: Int32,
        singleLine: Bool,
        width: Int32,
        height: Int32,
        cumulativeOverflow: Int64,
        numberOfLines: Int32,
        numberOfScrollbackLines: Int32,
        gridLinesUsed: Int32
    ) -> VT100GridAbsCoordRange? {
        guard line >= cumulativeOverflow && line <= cumulativeOverflow + Int64(numberOfLines) else {
            return nil
        }
        if singleLine {
            return VT100GridAbsCoordRangeMake(0, line, width, line)
        }
        var absLimit = line + Int64(height) - 1
        let maxAbsLimit = cumulativeOverflow + Int64(numberOfScrollbackLines) + Int64(gridLinesUsed)
        if absLimit >= maxAbsLimit {
            absLimit = maxAbsLimit - 1
        }
        if column < 0 {
            return VT100GridAbsCoordRangeMake(0, line, width, absLimit)
        }
        return VT100GridAbsCoordRangeMake(column, line, column + 1, absLimit)
    }

    static func shouldPushHostChange(
        hostChangedInTree: Bool,
        lastPushedHostname: String?,
        newHostname: String,
        lastPushedLocality: VT100RemoteHostLocality,
        newLocality: VT100RemoteHostLocality,
        lastPushedLocalityVerified: Bool,
        newLocalityVerified: Bool
    ) -> Bool {
        let pushedValueDiffers =
            lastPushedHostname == nil ||
            lastPushedHostname != newHostname ||
            lastPushedLocality != newLocality ||
            lastPushedLocalityVerified != newLocalityVerified
        return hostChangedInTree || pushedValueDiffers
    }

    static func promptCaptureRange(for promptRange: VT100GridAbsCoordRange) -> VT100GridAbsCoordRange {
        var captureRange = promptRange
        let lastRow = promptRange.end.y - (promptRange.end.x == 0 ? 1 : 0)
        let firstRow = lastRow - 3
        if firstRow > captureRange.start.y {
            captureRange.start = VT100GridAbsCoordMake(0, firstRow)
        }
        return captureRange
    }

    static func shouldSniffPaths(in range: VT100GridCoordRange) -> Bool {
        (range.end.y - range.start.y) <= 5
    }
}

extension VT100ScreenMutableState {
    @objc(clearBufferSavingPrompt:)
    func clearBufferSavingPrompt(_ savePrompt: Bool) {
        RLog("clear buffer saving prompt")
        let linesToSave = savePrompt ? numberOfLinesToPreserveWhenClearingScreen() : 0
        let mark = lastPromptMark
        let detectedByTrigger = mark?.promptDetectedByTrigger ?? false
        var newCommandStart = VT100GridCoordMake(-1, -1)
        if commandStartCoord.x >= 0 {
            newCommandStart = VT100ScreenBufferClearPolicy.preservedCommandStartAfterClear(
                commandStartCoord: commandStartCoord,
                currentPromptRange: currentPromptRange
            )
            commandWasAborted()
        }
        lastCommandOutputRange = VT100GridAbsCoordRangeMake(-1, -1, -1, -1)

        DLog("Erase interval tree objects above grid")
        let absRangeToClear = VT100GridAbsCoordRangeMake(
            0,
            0,
            width(),
            Int64(numberOfScrollbackLines()) + cumulativeScrollbackOverflow
        )
        let intervalToClear = interval(for: absRangeToClear)
        mutableMarkCache.eraseUpTo(location: intervalToClear.limit - 1)
        _ = removeIntervalTreeObjects(
            inAbsRange: absRangeToClear,
            exceptAbsCoordRange: VT100GridAbsCoordRangeMake(-1, -1, -1, -1)
        )

        clearAndResetScreenSavingLines(linesToSave)
        clearScrollbackBuffer()
        clearKittyImages()
        redrawSoon()

        if savePrompt && newCommandStart.x >= 0 {
            _ = setPromptStartLine(numberOfScrollbackLines(), detectedByTrigger: detectedByTrigger, aid: nil)
            commandDidStart(atScreenCoord: newCommandStart)
        }
        terminal?.resetSavedCursorPositions()
    }

    @objc(reallyClearFromAbsoluteLineToEnd:)
    func reallyClearFromAbsoluteLine(toEnd unsafeAbsLine: Int64) {
        let cursorCoord = VT100GridCoordMake(
            currentGrid.cursor.x,
            currentGrid.cursor.y + numberOfScrollbackLines()
        )
        let totalScrollbackOverflow = cumulativeScrollbackOverflow
        let absLine = VT100ScreenBufferClearPolicy.clampedClearFromAbsoluteLine(
            unsafeAbsLine,
            cumulativeOverflow: totalScrollbackOverflow
        )
        let absCursorCoord = VT100GridAbsCoordFromCoord(cursorCoord, totalScrollbackOverflow)
        let extractor = iTermTextExtractor(dataSource: self)
        let cursorLineRange = extractor.range(
            forWrappedLineEncompassing: cursorCoord,
            respectContinuations: true,
            maxChars: 100000
        )
        let combinedRange = NSRange(
            location: Int(cursorLineRange.coordRange.start.y),
            length: Int(cursorLineRange.coordRange.end.y - cursorLineRange.coordRange.start.y + 1)
        )
        let savedLine = extractor.combinedLines(in: combinedRange)
            .removingTrailingNullsAndHardNewline()

        let firstScreenAbsLine = Int64(numberOfScrollbackLines()) + totalScrollbackOverflow
        clearGridFromLine(toEnd: Int32(max(0, absLine - firstScreenAbsLine)))
        clearScrollbackBuffer(fromLine: Int32(absLine - cumulativeScrollbackOverflow))

        let coordRange = VT100GridCoordRangeMake(
            0,
            Int32(absLine - totalScrollbackOverflow),
            width(),
            numberOfScrollbackLines() + height()
        )
        let marksToMove = removeIntervalTreeObjects(in: coordRange, exceptCoordRange: cursorLineRange.coordRange)
        if absCursorCoord.y >= absLine {
            let cursorLineInterval = interval(for: cursorLineRange.coordRange)
            for obj in intervalTree.objects(in: cursorLineInterval) {
                if !marksToMove.contains(where: { ($0 as AnyObject) === (obj as AnyObject) }) {
                    marksToMove.add(obj)
                }
            }

            currentGrid.cursor = VT100GridCoordMake(
                0,
                Int32(absLine - totalScrollbackOverflow) - numberOfScrollbackLines()
            )
            appendScreenChars(
                savedLine.line,
                length: savedLine.length,
                externalAttributeIndex: savedLine.eaIndex,
                continuation: savedLine.continuation,
                rtlFound: savedLine.metadata.rtlFound.boolValue,
                lineAttribute: savedLine.metadata.lineAttribute
            )

            let numberOfLinesRemoved = absCursorCoord.y - absLine
            if numberOfLinesRemoved > 0 {
                for rawObj in marksToMove {
                    guard let obj = rawObj as? IntervalTreeObject,
                          let oldInterval = obj.entry?.interval else {
                        continue
                    }
                    var range = self.coordRange(for: oldInterval)
                    range.start.y -= Int32(numberOfLinesRemoved)
                    range.end.y -= Int32(numberOfLinesRemoved)
                    let newInterval = interval(for: range)
                    let removed = removeObject(fromIntervalTree: obj)
                    it_assert(removed, "Expected object removal during clearFromAbsoluteLineToEnd")
                    mutableIntervalTree().add(obj, with: newInterval)

                    if let annotation = obj as? PTYAnnotationReading {
                        addSideEffect({ delegate in
                            delegate.screenDidAddNote(annotation, focus: false, visible: true)
                        }, name: "really clear from absline to end 1")
                    }
                    let objType = iTermIntervalTreeObjectTypeForObject(obj)
                    let newLine = Int(Int64(range.start.y) + totalScrollbackOverflow)
                    addIntervalTreeSideEffect({ observer in
                        observer.intervalTreeDidAddObject(of: objType, onLine: newLine)
                    }, name: "really clear from absline to end")
                }
            }
        } else {
            for rawObj in marksToMove {
                if let obj = rawObj as? IntervalTreeObject {
                    _ = removeObject(fromIntervalTree: obj)
                }
            }
        }
        reloadMarkCache()

        let overflow = cumulativeScrollbackOverflow
        let intervalConverter: @convention(block) (IntervalTreeImmutableObject) -> VT100GridAbsCoordRange = { obj in
            guard let interval = obj.entry?.interval else {
                return VT100GridAbsCoordRangeMake(-1, -1, -1, -1)
            }
            let range = self.coordRange(for: interval)
            return VT100GridAbsCoordRangeFromCoordRange(range, overflow)
        }
        RCClearToEndNotification.post(
            guid: uniqueIdentifier,
            absY: absLine,
            intervalConverter: intervalConverter
        )

        addSideEffect({ delegate in
            delegate.screenRemoveSelection()
            delegate.screenDidClearFromAbsoluteLine(toEnd: absLine)
        }, name: "really clear from absline to end 2")
        setNeedsRedraw()
    }

    @objc(commandDidEndWithRange:)
    func commandDidEnd(with range: VT100GridCoordRange) {
        var mark: VT100ScreenMarkReading?
        if range.start.x != -1 {
            mark = screenMark(onLine: Int32(lastPromptLine - cumulativeScrollbackOverflow))
        }

        let extractor = iTermTextExtractor(dataSource: self)
        var command = extractor.content(
            in: VT100GridWindowedRangeMake(range, 0, 0),
            excludingSubranges: mark?.excludedSubranges
        )
        if command == nil && range.start.x != -1 {
            command = ""
        }
        RLog("FinalTerm: Command of length \(command?.count ?? 0) ended with range \(VT100GridCoordRangeDescription(range))")

        if let command {
            let trimmedCommand = command.trimmingCharacters(in: .whitespaces)
            if !trimmedCommand.isEmpty, let existingMark = mark, existingMark.firstLineOfCommand == nil {
                let commandRange = VT100GridAbsCoordRangeFromCoordRange(range, cumulativeScrollbackOverflow)
                let outputStart = VT100ScreenPromptAndCommandPolicy.normalizedOutputStart(
                    cursor: currentGrid.cursor,
                    scrollbackLines: linebuffer.numLines(withWidth: currentGrid.size.width),
                    cumulativeOverflow: cumulativeScrollbackOverflow
                )
                let firstLine = VT100ScreenPromptAndCommandPolicy.firstLinePreview(of: command)
                mutableIntervalTree().mutate(existingMark) { obj in
                    if let screenMark = obj as? VT100ScreenMark {
                        screenMark.firstLineOfCommand = firstLine
                        screenMark.fullCommand = command
                        screenMark.commandRange = commandRange
                        screenMark.outputStart = outputStart
                    }
                }
            }
        }

        let remoteHost = command != nil
            ? (self.remoteHost(onLine: range.end.y).flatMap { doppelganger(of: $0) } as? VT100RemoteHostReading)
            : nil
        let workingDirectory = command != nil ? self.workingDirectory(onLine: range.end.y) : nil
        let markToSend: VT100ScreenMarkReading? = command != nil
            ? (mark.flatMap { doppelganger(of: $0) } as? VT100ScreenMarkReading)
            : nil

        let absRange = VT100GridAbsCoordRangeFromCoordRange(range, cumulativeScrollbackOverflow)
        let keyReportingFlags = terminalKeyReportingFlags

        if VT100ScreenPromptAndCommandPolicy.shouldUsePausedSideEffectForCommandEnd(
            secureEventInputEnabled: isSecureEventInputEnabled(),
            autoComposerEnabled: config?.autoComposerEnabled ?? false
        ) {
            addPausedSideEffect({ [weak self] delegate, unpauser in
                guard self != nil else {
                    return
                }
                delegate.screenDidExecuteCommand(
                    command,
                    absRange: absRange,
                    onHost: remoteHost,
                    inDirectory: workingDirectory,
                    mark: markToSend,
                    keyReportingFlags: keyReportingFlags,
                    paused: true
                )
                unpauser.unpause()
            }, name: "command did end with range")
        } else {
            addSideEffect({ [weak self] delegate in
                guard self != nil else {
                    return
                }
                delegate.screenDidExecuteCommand(
                    command,
                    absRange: absRange,
                    onHost: remoteHost,
                    inDirectory: workingDirectory,
                    mark: markToSend,
                    keyReportingFlags: keyReportingFlags,
                    paused: false
                )
            }, name: "command did end with range")
        }
    }

    @objc func removeInaccessibleIntervalTreeObjects() {
        let lastDeadLocation = VT100ScreenBufferClearPolicy.lastDeadIntervalLocation(
            cumulativeOverflow: cumulativeScrollbackOverflow,
            width: width()
        )
        guard lastDeadLocation > 0 else {
            return
        }
        mutableMarkCache.eraseUpTo(location: lastDeadLocation - 1)
        let deadInterval = Interval(location: 0, length: lastDeadLocation + 1)
        for obj in intervalTree.objects(in: deadInterval) {
            if let limit = obj.entry?.interval.limit,
               limit <= lastDeadLocation,
               let mutableObj = obj as? IntervalTreeObject {
                let removed = removeObject(fromIntervalTree: mutableObj)
                it_assert(removed, "Expected inaccessible object removal to succeed")
                reclaimPortholesCarried(byPermanentlyRemovedFold: mutableObj)
            }
        }
    }

    @objc(removeNamedMark:)
    func removeNamedMark(_ mark: VT100ScreenMark) {
        guard mutableIntervalTree().contains(mark),
              let interval = mark.entry?.interval else {
            return
        }
        let range = absCoordRange(for: interval)
        _ = mutableIntervalTree().remove(mark)
        namedMarks.removeAll { obj in
            obj === mark
        }
        namedMarksDirty = true
        if mutableMarkCache[Int(range.end.y)] === mark {
            mutableMarkCache.remove(mark: mark, line: Int(range.end.y))
        }
        removeBookmarkAnnotation(for: mark, atAbsLine: range.end.y)
    }

    @objc(addBookmarkAnnotationForMark:)
    func addBookmarkAnnotation(for mark: VT100ScreenMark) {
        guard let name = mark.name, let interval = mark.entry?.interval else {
            return
        }
        let line = absCoordRange(for: interval).end.y
        let absRange = VT100GridAbsCoordRangeMake(0, line, width(), line)
        let annotation = PTYAnnotation(forBookmarkWithGUID: mark.guid)
        annotation.stringValue = PTYAnnotation.bookmarkText(for: name)
        addAnnotation(
            annotation,
            in: VT100GridCoordRangeFromAbsCoordRange(absRange, cumulativeScrollbackOverflow),
            focus: false,
            visible: true
        )
    }

    @objc(removeBookmarkAnnotationForMark:atAbsLine:)
    func removeBookmarkAnnotation(for mark: VT100ScreenMark, atAbsLine line: Int64) {
        let identifier = PTYAnnotation.uniqueIDForBookmark(withGUID: mark.guid)
        for note in annotations(onAbsLine: line) {
            if note.uniqueID == identifier, let annotation = note as? PTYAnnotation {
                removeAnnotation(annotation)
                return
            }
        }
        for object in intervalTree.allObjects() {
            if let annotation = object as? PTYAnnotation, annotation.uniqueID == identifier {
                removeAnnotation(annotation)
                return
            }
        }
    }

    @discardableResult
    @objc(setPromptStartLine:detectedByTrigger:aid:)
    func setPromptStartLine(
        _ line: Int32,
        detectedByTrigger: Bool,
        aid: String?
    ) -> VT100ScreenMark? {
        RLog("FinalTerm: prompt started on line \(line). aid=\(aid ?? "")")
        fakePromptDetectedAbsLine = -1
        let newLastPromptLine = Int64(line) + cumulativeScrollbackOverflow
        lastPromptLine = newLastPromptLine
        assignCurrentCommandEndDate()

        let lineStyle = config?.useLineStyleMarks ?? false
        if lineStyle {
            removeUnusedPromptMark(onLine: line - 1)
        }
        let existing = screenMark(onLine: line) as? VT100ScreenMark
        let mark: VT100ScreenMark?
        if let existing, existing.firstLineOfCommand == nil {
            mark = existing
        } else {
            mark = addScreenMark(onLine: line)
        }

        let currentStack = openAidStack.compactMap { $0 as? String }
        let bookkeeping = VT100ScreenPromptAndCommandPolicy.promptAidBookkeeping(
            previousAid: mark?.aid,
            newAid: aid,
            newAidAlreadyInRegistry: aid.map { marksByAid[$0] != nil } ?? false,
            openAidStack: currentStack
        )
        if let dropAid = bookkeeping.aidToDropFromReuse {
            marksByAid.removeObject(forKey: dropAid)
            openAidStack.remove(dropAid)
        }
        if bookkeeping.shouldRemoveCollisionFromStack, let aid {
            openAidStack.remove(aid)
        }

        if let mark {
            let promptRange = VT100GridAbsCoordRangeMake(0, newLastPromptLine, 0, newLastPromptLine)
            mutableIntervalTree().mutate(mark) { obj in
                guard let screenMark = obj as? VT100ScreenMark else {
                    return
                }
                screenMark.isPrompt = true
                screenMark.promptRange = promptRange
                screenMark.promptDetectedByTrigger = detectedByTrigger
                screenMark.lineStyle = lineStyle
                screenMark.kind = .initial
                screenMark.aid = aid
                screenMark.parentAid = bookkeeping.parentAid
                screenMark.ancestorAids = bookkeeping.ancestorAids
                screenMark.excludedSubranges = nil
            }
            if let aid {
                marksByAid[aid] = mark
                openAidStack.add(aid)
            }
        }
        didUpdatePromptLocation()
        addSideEffect({ delegate in
            delegate.screenPromptDidStart(atLine: line)
        }, name: "set prompt start line detected by trigger")
        DLog("After setPromptStartLine:\n\(intervalTreeDump())")
        return mark
    }

    @discardableResult
    @objc(promptDidStartAt:wasInCommand:detectedByTrigger:freshLine:aid:)
    func promptDidStart(
        at initialCoord: VT100GridAbsCoord,
        wasInCommand: Bool,
        detectedByTrigger: Bool,
        freshLine: Bool,
        aid: String?
    ) -> VT100ScreenMark? {
        DLog("FinalTerm: promptDidStartAt freshLine=\(freshLine)")
        var coord = initialCoord
        var didAnything = false
        if freshLine && initialCoord.x > 0 && (config?.shouldPlacePromptAtFirstColumn ?? false) {
            appendCarriageReturnLineFeed()
            coord.x = 0
            coord.y += 1
            didAnything = true
        }
        if !wasInCommand {
            didAnything = true
            let newlines = insertNewlinesBeforeAddingPromptMark(afterPrompt: false)
            if newlines > 0 {
                coord.x = 0
                coord.y += Int64(newlines)
            }
        }
        if VT100ScreenPromptAndCommandPolicy.shouldShortCircuitPromptStart(
            didAnything: didAnything,
            detectedByTrigger: detectedByTrigger,
            currentPromptStart: currentPromptRange.start,
            newCoord: coord
        ) {
            DLog("Re-setting prompt mark. Short circuit.")
            return nil
        }
        shellIntegrationInstalled = true
        lastCommandOutputRange = VT100GridAbsCoordRangeMake(
            startOfRunningCommandOutput.x,
            startOfRunningCommandOutput.y,
            coord.x,
            coord.y
        )
        currentPromptRange = VT100GridAbsCoordRangeMake(coord.x, coord.y, coord.x, coord.y)

        let line: Int32 = detectedByTrigger
            ? Int32(initialCoord.y)
            : numberOfScrollbackLines() + cursorY() - 1
        let mark = setPromptStartLine(line, detectedByTrigger: detectedByTrigger, aid: aid)
        if iTermAdvancedSettingsModel.resetSGROnPrompt() {
            terminal?.resetGraphicRendition()
        }
        if hasNextPromptBlock() {
            addPausedSideEffect({ [weak self] _, unpauser in
                if let block = self?.consumeNextPromptBlock() {
                    block()
                }
                unpauser.unpause()
            }, name: "prompt did start")
        }
        return mark
    }

    @objc func commandRangeDidChange() {
        assertOnMutationThread()
        let current = commandRange
        DLog("FinalTerm: command changed \(VT100GridCoordRangeDescription(previousCommandRangeValue())) -> \(VT100GridCoordRangeDescription(current))")
        recordPreviousCommand(current)
        let haveCommand = current.start.x >= 0 && haveCommand(in: current)
        if haveCommand {
            let mark = screenMark(onLine: Int32(lastPromptLine - cumulativeScrollbackOverflow))
            let commandRange = VT100GridAbsCoordRangeFromCoordRange(current, cumulativeScrollbackOverflow)
            let previouslyHadCommand = hadCommandFlag()
            if let mark {
                let promptRange = VT100GridAbsCoordRangeMake(
                    0,
                    lastPromptLine,
                    current.start.x,
                    mark.commandRange.end.y
                )
                mutableIntervalTree().mutate(mark) { obj in
                    guard let screenMark = obj as? VT100ScreenMark else {
                        return
                    }
                    screenMark.commandRange = commandRange
                    if !previouslyHadCommand {
                        screenMark.promptRange = promptRange
                    }
                }
            }
        }
        setHadCommandFlag(haveCommand)
    }

    @objc(setWorkingDirectory:onAbsLine:pushed:token:)
    func setWorkingDirectory(
        _ workingDirectory: String?,
        onAbsLine absLine: Int64,
        pushed: Bool,
        token: iTermOrderedToken?
    ) {
        let bigLine = max(0, absLine - cumulativeScrollbackOverflow)
        guard bigLine < Int64(INT_MAX) else {
            return
        }
        let line = Int32(bigLine)
        if let token, workingDirectory == nil {
            let queue = mutationQueue()
            addSideEffect({ [weak self] delegate in
                delegate.screenGetWorkingDirectory { path in
                    if let path {
                        queue.async {
                            self?.setWorkingDirectory(path, onAbsLine: absLine, pushed: pushed, token: token)
                        }
                    }
                }
            }, name: "set pwd 1")
            return
        }

        if let workingDirectory, !workingDirectory.isEmpty,
           let workingDirectoryObj = VT100WorkingDirectory(directory: workingDirectory) {
            let previousWorkingDirectory = workingDirectoryObjectOnOr(beforeLine: line)
            if previousWorkingDirectory?.workingDirectory == workingDirectory,
               let prev = previousWorkingDirectory,
               let prevInterval = prev.entry?.interval {
                var range = coordRange(for: prevInterval)
                let removed = removeObject(fromIntervalTree: prev)
                it_assert(removed, "Expected previous working directory removal")
                range.end = VT100GridCoordMake(width(), line)
                mutableIntervalTree().add(prev, with: interval(for: range))
            } else {
                let range = VT100GridCoordRangeMake(currentGrid.cursorX, line, width(), line)
                mutableIntervalTree().add(workingDirectoryObj, with: interval(for: range))
            }
        }
        let remoteHost = self.remoteHost(onLine: line).flatMap { doppelganger(of: $0) } as? VT100RemoteHostReading
        let pushType = VT100ScreenPromptAndCommandPolicy.workingDirectoryPushType(
            pushed: pushed,
            hasToken: token != nil
        )
        addSideEffect({ delegate in
            let accepted = token?.commit() ?? true
            delegate.screenLogWorkingDirectory(
                onAbsoluteLine: absLine,
                remoteHost: remoteHost,
                withDirectory: workingDirectory,
                pushType: pushType,
                accepted: accepted
            )
        }, name: "set pwd 2")
    }

    @objc func swapOnscreenIntervalTreeObjects() {
        let historyLines = numberOfScrollbackLines()
        let origin = interval(for: VT100GridCoordRangeMake(0, historyLines, 1, historyLines))

        let formerlyInPrimary = removeNotesOnScreen(
            from: mutableIntervalTree(),
            offset: -origin.location,
            screenOrigin: historyLines
        )
        let revealedObjects = moveNotesOnScreen(
            from: mutableSavedIntervalTree(),
            to: mutableIntervalTree(),
            offset: origin.location,
            screenOrigin: Int32(-cumulativeScrollbackOverflow)
        )
        mutableSavedIntervalTree().removeAllObjects()

        for tuple in formerlyInPrimary {
            if let obj = tuple.firstObject, let newInterval = tuple.secondObject {
                mutableSavedIntervalTree().add(obj, with: newInterval)
            }
        }

        let primaryMutDS = progenitorRCDataSource()
        let savedMutDS = savedTreeMutationThreadDataSource as? ResilientCoordinateDataSource
        var primaryToSaved: [IntervalTreeObject] = []
        for tuple in formerlyInPrimary {
            if let obj = tuple.firstObject {
                primaryToSaved.append(obj)
                if let savedMutDS {
                    rebindResilientCoordinates(on: obj, to: savedMutDS)
                }
            }
        }
        for obj in revealedObjects {
            rebindResilientCoordinates(on: obj, to: primaryMutDS)
        }

        let primaryMainDS = mainRCDataSource()
        let savedMainDS = savedTreeMainThreadDataSource as? ResilientCoordinateDataSource
        for progenitor in primaryToSaved {
            if let savedMainDS, let doppel = doppelganger(of: progenitor) {
                rebindResilientCoordinates(on: doppel, to: savedMainDS)
            }
        }
        for progenitor in revealedObjects {
            if let primaryMainDS, let doppel = doppelganger(of: progenitor) {
                rebindResilientCoordinates(on: doppel, to: primaryMainDS)
            }
        }

        for ito in revealedObjects {
            if let doppel = doppelganger(of: ito) as? IntervalTreeImmutableObject,
               let entryInterval = ito.entry?.interval {
                let type = iTermIntervalTreeObjectTypeForObject(doppel)
                let line = absCoordRange(for: entryInterval).start.y
                addIntervalTreeSideEffect({ observer in
                    observer.intervalTreeDidUnhideObject(doppel, of: type, onLine: Int(line))
                }, name: "swap onscreen interval tree objects 1")
            }
        }
        for tuple in formerlyInPrimary {
            if let ito = tuple.firstObject,
               let doppel = doppelganger(of: ito) as? IntervalTreeImmutableObject,
               let entryInterval = ito.entry?.interval {
                let type = iTermIntervalTreeObjectTypeForObject(doppel)
                let line = absCoordRange(for: entryInterval).start.y
                addIntervalTreeSideEffect({ observer in
                    observer.intervalTreeDidHide(doppel, of: type, onLine: Int(line))
                }, name: "swap onscreen interval tree objects 2")
            }
        }
    }

    @objc(handleTriggerDetectedPromptAt:)
    func handleTriggerDetectedPrompt(at inputRange: VT100GridAbsCoordRange) {
        var range = inputRange
        RLog("handleTriggerDetectedPromptAt: \(VT100GridAbsCoordRangeDescription(range))")
        clearTriggerDidDetectPrompt()
        if fakePromptDetectedAbsLine == -2 {
            setReturnCodeOfLastCommand(0)
        }

        if config?.useLineStyleMarks == true {
            if VT100ScreenPromptAndCommandPolicy.shouldScrollWholeScreenForTriggerPrompt(
                rangeStartY: range.start.y,
                numberOfLines: numberOfLines(),
                cumulativeOverflow: cumulativeScrollbackOverflow
            ) {
                incrementOverflow(by: currentGrid.scrollWholeScreenUp(
                    into: linebuffer,
                    unlimitedScrollback: unlimitedScrollback
                ))
            } else {
                currentGrid.moveCursorDown(1)
            }
            let scrollbackLines = numberOfScrollbackLines()
            let gridRow = Int32(range.start.y - Int64(scrollbackLines) - cumulativeScrollbackOverflow)
            currentGrid.scroll(
                VT100GridRectMake(0, gridRow, width(), height() - gridRow),
                downBy: 1,
                softBreak: false
            )
            range.start.y += 1
            range.end.y += 1
        }

        range.start.x = 0
        let mark = promptDidStart(
            at: range.start,
            wasInCommand: true,
            detectedByTrigger: true,
            freshLine: true,
            aid: nil
        )
        mark?.promptDetectedByTrigger = true
        fakePromptDetectedAbsLine = range.start.y

        var ok: ObjCBool = false
        var coord = VT100GridCoordFromAbsCoord(range.end, cumulativeScrollbackOverflow, &ok)
        coord.y -= numberOfScrollbackLines()
        if ok.boolValue {
            promptEndedAndCommandStarted(at: coord, shortCircuitDups: false)
        } else {
            DLog("Range end is invalid \(VT100GridAbsCoordRangeDescription(range)), overflow=\(cumulativeScrollbackOverflow)")
        }
    }

    // MARK: - Buffer Clear, Alt Screen, Marks & Shell Integration (Wave 28)

    @objc func clearScrollbackBuffer() {
        let history = numberOfScrollbackLines()

        // Remove all interval tree marks above the grid.
        removeIntervalTreeObjects(in: VT100GridCoordRangeMake(0, 0, width(), history))
        removeInaccessibleIntervalTreeObjects()

        // Move all remaining (i.e., on-grid) interval tree objects up.
        mutableIntervalTree().bulkMoveObjects(intervalTree.allObjects()) { [self] object in
            let currentRange = absCoordRange(for: object.entry?.interval)
            let shifted = VT100ScreenBufferClearPolicy.shiftedAbsCoordRangeAfterScrollbackClear(
                currentRange,
                historyLines: history
            )
            return interval(for: shifted)
        }

        linebuffer.clear()
        resetScrollbackOverflow()
        // The bulkMoveObjects above rewrote every surviving fold's absolute coordinate, so the cached
        // bottommost-fold line is stale.
        markFoldCacheDirty()
        currentGrid.markAllCharsDirty(true, updateTimestamps: true)
        reloadMarkCache()
        lastCommandMark = nil
        // Aid registry: every removed mark's entry was already dropped via
        // willRemoveScreenMarksFromIntervalTree: as the removes fired above.
        addPausedSideEffect({ delegate, unpauser in
            delegate.screenResetTailFind()
            delegate.screenClearHighlights()
            delegate.screenRemoveSelection()
            delegate.screenDidClearScrollbackBuffer()
            delegate.screenRefreshFindOnPageView()
            unpauser.unpause()
        }, name: "clear scrollback buffer")
    }

    @objc(clearAndResetScreenSavingLines:)
    func clearAndResetScreenSavingLines(_ linesToSave: Int32) {
        DLog("clear grid. numberOfScrollbackLines=\(numberOfScrollbackLines()), cumulative overflow=\(cumulativeScrollbackOverflow)")
        clearTriggerLine()
        let x = currentGrid.cursorX
        incrementOverflow(by: currentGrid.reset(
            with: linebuffer,
            unlimitedScrollback: unlimitedScrollback,
            preserveCursorLine: linesToSave > 0,
            additionalLinesToSave: max(0, linesToSave - 1)
        ))
        currentGrid.cursorX = x
        currentGrid.cursorY = linesToSave - 1
        let scrollback = numberOfScrollbackLines()
        DLog("will remove interval tree objects in grid. numberOfScrollbackLines=\(scrollback), cumulative overflow=\(cumulativeScrollbackOverflow)")
        removeIntervalTreeObjects(in: VT100GridCoordRangeMake(
            0,
            scrollback,
            width(),
            scrollback + height()
        ))
        DLog("done clearing grid")
    }

    @objc func removeLastLine() {
        DLog("BEGIN removeLastLine with cursor at \(VT100GridCoordDescription(currentGrid.cursor))")
        let preHocNumberOfLines = linebuffer.numberOfWrappedLines(withWidth: width())
        let numberOfLinesAppended = currentGrid.appendLines(
            currentGrid.numberOfLinesUsed(),
            to: linebuffer
        )
        if numberOfLinesAppended <= 0 {
            return
        }
        // removeLastRawLine below can shift fold coordinates (this is a grid->buffer->grid reshuffle, not a
        // plain line move), so the cached bottommost-fold line must be recomputed.
        markFoldCacheDirty()
        // clearAllWithChar: because restoreScreenFromLineBuffer: sets metadata
        // only on the lines it restores, and numberOfLinesToPop can be smaller than
        // the number appended.
        currentGrid.clearAll(with: currentGrid.defaultChar)
        linebuffer.removeLastRawLine()
        let postHocNumberOfLines = linebuffer.numberOfWrappedLines(withWidth: width())
        let numberOfLinesToPop = max(0, postHocNumberOfLines - preHocNumberOfLines)

        currentGrid.restoreScreen(
            from: linebuffer,
            withDefaultChar: currentGrid.defaultChar,
            maxLinesToRestore: numberOfLinesToPop
        )
        let y = VT100ScreenBufferClearPolicy.cursorYAfterRemoveLastLine(
            cursorX: currentGrid.cursorX,
            cursorY: currentGrid.cursorY,
            linesAppended: numberOfLinesAppended,
            linesToPop: numberOfLinesToPop
        )
        currentGrid.cursorX = 0
        let numberOfLinesRemoved = max(0, numberOfLinesAppended - numberOfLinesToPop)
        DLog("numLinesAppended=\(numberOfLinesAppended) numLinesToPop=\(numberOfLinesToPop) numLinesRemoved=\(numberOfLinesRemoved) y<-\(y)")
        currentGrid.cursorY = y
        DLog("Cursor at \(VT100GridCoordDescription(currentGrid.cursor))")
    }

    @objc func clearForComposer() {
        guard isPromptStateMachineEnteringCommand() else {
            return
        }
        guard terminal?.softAlternateScreenMode != true else {
            return
        }
        guard (config?.desiredComposerRows?.int32Value ?? 0) > 0 else {
            return
        }
        guard let mark = lastPromptMark, let interval = mark.entry?.interval else {
            return
        }
        let absRange = absCoordRange(for: interval)
        let scrollback = numberOfScrollbackLines()
        guard let count = VT100ScreenBufferClearPolicy.scrollCountForComposerClear(
            markEndAbsY: absRange.end.y,
            scrollbackLines: scrollback,
            totalScrollbackOverflow: totalScrollbackOverflow()
        ) else {
            // Mark begins above screen.
            return
        }

        // Move the prompt mark to the top of the grid.
        for _ in 0..<count {
            incrementOverflow(by: currentGrid.scrollWholeScreenUp(
                into: linebuffer,
                unlimitedScrollback: unlimitedScrollback
            ))
        }

        // Add a bunch of blank lines to history so that it can then be moved down.
        // Note that this causes the interval tree objects to be misaligned.
        let gridWidth = width()
        for _ in 0..<count {
            linebuffer.append(ScreenCharArray.emptyLine(ofLength: gridWidth), width: gridWidth)
        }

        // Move the interval tree objects to be next to the prompt again.
        shiftIntervalTreeObjects(
            in: VT100GridCoordRangeMake(0, scrollback - count, gridWidth, scrollback),
            startingAfter: scrollback - count - 1,
            downByLines: count
        )
        // Move content down so prompt ends at the bottom of the screen.
        currentGrid.cursorY -= count
        movePromptUnderComposerIfNeeded()
    }

    @objc func activateBell() {
        let audibleBell = config?.audibleBell ?? false
        let flashBell = config?.flashBell ?? false
        let showBellIndicator = config?.showBellIndicator ?? false
        let quell = shouldQuellBell()
        addSideEffect({ delegate in
            delegate.screenActivateBellAudibly(
                audibleBell,
                visibly: flashBell,
                showIndicator: showBellIndicator,
                quell: quell
            )
        }, name: "activate bell")
    }

    @objc func shouldQuellBell() -> Bool {
        let now = Date.timeIntervalSinceReferenceDate
        let result = VT100ScreenBufferClearPolicy.shouldQuellBell(
            now: now,
            lastBell: lastBell,
            rateLimit: iTermAdvancedSettingsModel.bellRateLimit()
        )
        if !result {
            lastBell = now
        }
        return result
    }

    @objc func showAltBuffer() {
        if currentGrid === altGrid {
            return
        }
        let oldKeyReportingFlags = terminalKeyReportingFlags
        let activeAltGrid: VT100Grid
        if let existing = altGrid {
            activeAltGrid = existing
        } else {
            let newAltGrid = makeAltGridWithPrimaryGridSize()
            if let terminal {
                newAltGrid.defaultChar = terminal.defaultChar
            }
            altGrid = newAltGrid
            activeAltGrid = newAltGrid
        }

        resetTemporaryDoubleBuffer()
        primaryGrid.savedDefaultChar = primaryGrid.defaultChar
        hideOnScreenNotesAndTruncateSpanners()
        currentGrid = activeAltGrid
        currentGrid.cursor = primaryGrid.cursor

        swapOnscreenIntervalTreeObjects()
        // The swap moved on-screen folds between the primary and saved interval trees.
        markFoldCacheDirty()
        reloadMarkCache()

        currentGrid.markAllCharsDirty(true, updateTimestamps: false)
        invalidateCommandStartCoordWithoutSideEffects()
        // currentGrid selects which key-reporting stack contributes the effective flags.
        if oldKeyReportingFlags != terminalKeyReportingFlags {
            terminalKeyReportingFlagsDidChange(false)
        }
        addPausedSideEffect({ delegate, unpauser in
            delegate.screenRemoveSelection()
            delegate.screenScheduleRedrawSoon()
            unpauser.unpause()
        }, name: "show alt buffer")
    }

    @objc func showPrimaryBuffer() {
        if currentGrid !== altGrid {
            return
        }
        let oldKeyReportingFlags = terminalKeyReportingFlags
        resetTemporaryDoubleBuffer()
        hideOnScreenNotesAndTruncateSpanners()
        currentGrid = primaryGrid
        invalidateCommandStartCoordWithoutSideEffects()
        swapOnscreenIntervalTreeObjects()
        // The swap restored the primary buffer's on-screen folds into the live interval tree.
        markFoldCacheDirty()
        reloadMarkCache()

        currentGrid.markAllCharsDirty(true, updateTimestamps: false)
        if oldKeyReportingFlags != terminalKeyReportingFlags {
            terminalKeyReportingFlagsDidChange(false)
        }
        addPausedSideEffect({ delegate, unpauser in
            delegate.screenRemoveSelection()
            delegate.screenScheduleRedrawSoon()
            unpauser.unpause()
        }, name: "show primary buffer")
    }

    @objc func hideOnScreenNotesAndTruncateSpanners() {
        let screenOrigin = numberOfScrollbackLines()
        let screenRange = VT100GridCoordRangeMake(0, screenOrigin, width(), screenOrigin + height())
        let screenInterval = interval(for: screenRange)

        let objects = mutableIntervalTree().mutableObjects(in: screenInterval)
        var updates: [(Interval, IntervalTreeObject)] = []
        for note in objects {
            guard let noteInterval = note.entry?.interval,
                  let newLength = VT100ScreenBufferClearPolicy.truncatedSpannerLength(
                      noteLocation: noteInterval.location,
                      screenIntervalLocation: screenInterval.location
                  ) else {
                continue
            }
            let newInterval = Interval(location: noteInterval.location, length: newLength)
            updates.append((newInterval, note))
        }
        let objectsToRemove = updates.map { $0.1 }
        mutableIntervalTree().bulkRemoveObjects(objectsToRemove)
        for (newInterval, note) in updates {
            mutableIntervalTree().add(note, with: newInterval)
        }

        mutableIntervalTree().bulkMutate(intervalTree.objects(in: screenInterval)) { note in
            (note as? PTYAnnotation)?.hide()
        }
        // Force annotations frames to be updated.
        addPausedSideEffect({ _, unpauser in
            unpauser.unpause()
        }, name: "hide on-screen notes and truncate spanners")
        setNeedsRedraw()
    }

    @discardableResult
    @objc(addMark:onLine:singleLine:)
    func addMark(_ mark: iTermMark, onLine line: Int64, singleLine oneLine: Bool) -> iTermMarkProtocol? {
        return addMark(mark, onLine: line, column: -1, singleLine: oneLine)
    }

    @discardableResult
    @objc(addMark:onLine:column:singleLine:)
    func addMark(
        _ mark: iTermMark,
        onLine line: Int64,
        column: Int32,
        singleLine oneLine: Bool
    ) -> iTermMarkProtocol? {
        if let screenMark = mark as? VT100ScreenMark {
            assignSelf(asMarkDelegate: screenMark)
            screenMark.sessionGuid = config?.sessionGuid ?? ""
        }
        guard let absRange = VT100ScreenPromptAndCommandPolicy.markAbsCoordRange(
            line: line,
            column: column,
            singleLine: oneLine,
            width: width(),
            height: height(),
            cumulativeOverflow: cumulativeScrollbackOverflow,
            numberOfLines: numberOfLines(),
            numberOfScrollbackLines: numberOfScrollbackLines(),
            gridLinesUsed: currentGrid.numberOfLinesUsed()
        ) else {
            return nil
        }
        DLog("addMarkStartingAtAbsoluteLine: \(mark)")
        mutableIntervalTree().add(mark, with: interval(for: absRange))
        if let screenMark = mark as? VT100ScreenMark {
            mutableMarkCache[Int(absRange.end.y)] = screenMark
        }

        let objectType = iTermIntervalTreeObjectTypeForObject(mark)
        let absLine = Int(absRange.start.y)
        DLog("Add mark \(mark) with abs range \(VT100GridAbsCoordRangeDescription(absRange))")
        addIntervalTreeSideEffect({ observer in
            observer.intervalTreeDidAddObject(of: objectType, onLine: absLine)
        }, name: "add mark on line")
        setNeedsRedraw()
        if let screenMark = mark as? VT100ScreenMark, screenMark.name != nil {
            namedMarks.append(screenMark)
            namedMarksDirty = true
        }
        return mark
    }

    @objc(didRemoveObjectFromIntervalTree:formerInterval:)
    func didRemoveObjectFromIntervalTree(_ obj: IntervalTreeObject, formerInterval interval: Interval?) {
        if obj is VT100ScreenMark {
            DLog("Removed \(obj) from:\n\(Thread.callStackSymbols)")
        }
        if obj is FoldMark {
            markFoldCacheDirty()
        }
        let range = absCoordRange(for: interval)
        let type = iTermIntervalTreeObjectTypeForObject(obj)
        if type != .unknown {
            let line = Int(range.start.y)
            addIntervalTreeSideEffect({ observer in
                observer.intervalTreeDidRemoveObject(of: type, onLine: line)
            }, name: "did remove object from interval tree")
        }
    }

    @objc(reclaimPortholesCarriedByPermanentlyRemovedFold:)
    func reclaimPortholesCarried(byPermanentlyRemovedFold obj: IntervalTreeObject) {
        guard let foldMark = obj as? FoldMark else {
            return
        }
        for saved in foldMark.savedITOs ?? [] {
            let carried = saved.object
            if iTermIntervalTreeObjectTypeForObject(carried) != .porthole {
                continue
            }
            guard let doppel = doppelganger(of: carried) as? IntervalTreeImmutableObject else {
                continue
            }
            addIntervalTreeSideEffect({ observer in
                observer.intervalTreeDidPermanentlyRemoveHiddenObject(doppel, of: .porthole)
            }, name: "fold destroyed: reclaim carried porthole")
        }
    }

    @objc(willRemoveScreenMarksFromIntervalTree:)
    func willRemoveScreenMarks(fromIntervalTree objects: [VT100ScreenMark]) {
        let totalScrollbackOverflow = cumulativeScrollbackOverflow
        let keys = objects.map { obj -> Int in
            Int(totalScrollbackOverflow + Int64(coordRange(for: obj.entry?.interval).end.y))
        }
        mutableMarkCache.remove(marks: objects, lines: keys)
        for screenMark in objects {
            lastCommandMark = nil
            if screenMark.name != nil {
                namedMarks.removeAll { item in
                    item === screenMark
                }
                namedMarksDirty = true
            }
            if let aid = screenMark.aid, (marksByAid[aid] as? VT100ScreenMark) === screenMark {
                DLog("willRemoveScreenMarks: dropping aid=\(aid) for removed mark \(screenMark)")
                marksByAid.removeObject(forKey: aid)
                openAidStack.remove(aid)
            }
        }
    }

    @objc(promptMarkOnLine:)
    func promptMark(onLine line: Int32) -> VT100ScreenMark? {
        let interval = self.interval(for: VT100GridCoordRangeMake(0, line, width(), line))
        for ito in intervalTree.objects(in: interval) {
            if let mark = ito as? VT100ScreenMark,
               mark.isPrompt,
               coordRange(for: mark.entry?.interval).start.y == line {
                return mark
            }
        }
        return nil
    }

    @objc(promptMarksBelowLine:)
    func promptMarks(belowLine line: Int32) -> [VT100ScreenMark] {
        DLog("Search for all marks below line \(line)")
        let interval = self.interval(for: VT100GridCoordRangeMake(0, line, 0, line))
        let enumerator = intervalTree.forwardLimitEnumerator(at: interval.location)
        var marks: [VT100ScreenMark] = []
        while let objects = enumerator.nextObject() as? [Any] {
            for obj in objects {
                if let mark = obj as? VT100ScreenMark, mark.isPrompt {
                    marks.append(mark)
                }
            }
        }
        DLog("Found \(marks.count) prompt marks")
        return marks
    }

    @objc(removePromptMarksBelowLine:)
    func removePromptMarks(belowLine line: Int32) {
        DLog("removePromptMarksBelowLine:\(line)")
        for obj in promptMarks(belowLine: line) {
            DLog("remove \(obj)")
            if obj === lastCommandMark {
                DLog("This was the last command mark")
                lastCommandMark = nil
            }
            let removed = removeObject(fromIntervalTree: obj)
            it_assert(removed, "Failed to remove prompt mark \(obj)")
        }
    }

    @objc(moveNotesOnScreenFrom:to:offset:screenOrigin:)
    func moveNotesOnScreen(
        from source: IntervalTree,
        to dest: IntervalTree,
        offset: Int64,
        screenOrigin: Int32
    ) -> [IntervalTreeObject] {
        let screenRange = VT100GridCoordRangeMake(0, screenOrigin, width(), screenOrigin + height())
        DLog("  moveNotes: looking in range \(VT100GridCoordRangeDescription(screenRange))")
        let sourceInterval = interval(for: screenRange)
        lastCommandMark = nil
        var objectsMoved: [IntervalTreeObject] = []
        for obj in source.mutableObjects(in: sourceInterval) {
            guard let existingInterval = obj.entry?.interval else {
                continue
            }
            DLog("  found note with interval \(existingInterval). Remove \(obj)")
            let removed = source.remove(obj)
            it_assert(removed, "Failed to remove note \(obj) from source interval tree")
            let newInterval = Interval(location: existingInterval.location + offset, length: existingInterval.length)
            DLog("  new interval is \(newInterval)")
            dest.add(obj, with: newInterval)
            objectsMoved.append(obj)
        }
        return objectsMoved
    }

    @objc(removeNotesOnScreenFrom:offset:screenOrigin:)
    func removeNotesOnScreen(
        from source: IntervalTree,
        offset: Int64,
        screenOrigin: Int32
    ) -> [iTermTuple<IntervalTreeObject, Interval>] {
        let screenRange = VT100GridCoordRangeMake(0, screenOrigin, width(), screenOrigin + height())
        DLog("  removeNotes: looking in range \(VT100GridCoordRangeDescription(screenRange))")
        let sourceInterval = interval(for: screenRange)
        lastCommandMark = nil
        var objects: [iTermTuple<IntervalTreeObject, Interval>] = []
        for obj in source.objects(in: sourceInterval) {
            guard let mutableObj = obj as? IntervalTreeObject,
                  let existingInterval = mutableObj.entry?.interval else {
                continue
            }
            DLog("  found note with interval \(existingInterval). Remove \(mutableObj)")
            let removed = source.remove(mutableObj)
            it_assert(removed, "Failed to remove note \(mutableObj) from source interval tree")
            let newInterval = Interval(location: existingInterval.location + offset, length: existingInterval.length)
            DLog("  new interval is \(newInterval)")
            objects.append(iTermTuple(object: mutableObj, andObject: newInterval))
        }
        return objects
    }

    @objc func reloadMarkCache() {
        DLog("Reload mark cache")
        let totalScrollbackOverflow = cumulativeScrollbackOverflow
        mutableMarkCache.removeAll()
        resetBlockStartAbsLineCache()
        for obj in intervalTree.allObjects() {
            if let mark = obj as? VT100ScreenMark {
                let range = coordRange(for: mark.entry?.interval)
                mutableMarkCache[Int(totalScrollbackOverflow + Int64(range.end.y))] = mark
                continue
            }
            if let blockMark = obj as? BlockMark {
                let blockAbsRange = absCoordRange(for: blockMark.entry?.interval)
                DLog("Record block \(blockMark.blockID) as starting at line \(blockAbsRange.start.y)")
                setBlockStartAbsLine(blockAbsRange.start.y, forBlockID: blockMark.blockID)
                continue
            }
        }
        addIntervalTreeSideEffect({ observer in
            observer.intervalTreeDidReset()
        }, name: "reload mark cache")
    }

    @objc(currentDirectoryReallyDidChangeTo:onAbsLine:completion:)
    func currentDirectoryReallyDidChange(
        to dir: String?,
        onAbsLine cursorAbsLine: Int64,
        completion: @escaping () -> Void
    ) {
        DLog("currentDirectoryReallyDidChangeTo:\(dir ?? "(nil)") onAbsLine:\(cursorAbsLine)")
        shouldExpectWorkingDirectoryUpdates = true
        let currentDir = workingDirectory(onLine: Int32(cursorAbsLine - cumulativeScrollbackOverflow))
        let willChange = (dir != currentDir)
        setWorkingDirectory(dir, onAbsLine: cursorAbsLine, pushed: true, token: nil)
        if willChange {
            let line = numberOfScrollbackLines() + cursorY()
            let remoteHost = self.remoteHost(onLine: line).flatMap { doppelganger(of: $0) } as? VT100RemoteHostReading
            let queue = mutationQueue()
            addUnmanagedPausedSideEffect({ delegate, unpauser in
                delegate.screenCurrentDirectoryDidChange(to: dir, remoteHost: remoteHost)
                queue.async {
                    completion()
                    unpauser.unpause()
                }
            }, name: "pwd really did change")
        } else {
            completion()
        }
    }

    @objc(currentDirectoryDidChangeTo:completion:)
    func currentDirectoryDidChange(to dir: String?, completion: @escaping () -> Void) {
        DLog("\(self): currentDirectoryDidChangeTo:\(dir ?? "(nil)")")
        addSideEffect({ delegate in
            delegate.screenSetPreferredProxyIcon(nil)
        }, name: "pwd did change 1")

        let cursorLine = numberOfLines() - height() + currentGrid.cursorY
        let cursorAbsLine = cumulativeScrollbackOverflow + Int64(cursorLine)
        if let dir, !dir.isEmpty {
            currentDirectoryReallyDidChange(to: dir, onAbsLine: cursorAbsLine, completion: completion)
            return
        }

        let token = currentDirectoryDidChangeOrderEnforcer.newToken()
        DLog("Fetching directory asynchronously with token \(token)")
        addSideEffect({ [weak self] delegate in
            delegate.screenGetWorkingDirectory { workingDirectory in
                DLog("For token \(token), the working directory is \(workingDirectory ?? "(nil)")")
                if !token.commit() {
                    return
                }
                self?.performBlockAsynchronously { _, mutableState, _ in
                    mutableState.currentDirectoryReallyDidChange(
                        to: workingDirectory,
                        onAbsLine: cursorAbsLine,
                        completion: completion
                    )
                }
            }
        }, name: "pwd did change 2")
    }

    @objc(setHost:user:viaSSHIntegration:locality:localityVerified:completion:)
    func setHost(
        _ host: String?,
        user: String?,
        viaSSHIntegration: Bool,
        locality: VT100RemoteHostLocality,
        localityVerified: Bool,
        completion: @escaping () -> Void
    ) {
        DLog("setHost:\(host ?? "(nil)") user:\(user ?? "(nil)") viaSSHIntegration:\(viaSSHIntegration) locality:\(locality.rawValue) verified:\(localityVerified) \(self)")
        let currentHost = remoteHost(onLine: numberOfLines())
        let cursorLine = numberOfLines() - height() + currentGrid.cursorY
        let rawHost = setRemoteHost(
            host,
            user: user,
            locality: locality,
            localityVerified: localityVerified,
            onLine: cursorLine
        )
        let remoteHostObj = (doppelganger(of: rawHost) as? VT100RemoteHostReading) ?? rawHost
        let hostChangedInTree = !remoteHostObj.isEqual(toRemoteHost: currentHost)
        let newHostname = remoteHostObj.hostname ?? ""
        if VT100ScreenPromptAndCommandPolicy.shouldPushHostChange(
            hostChangedInTree: hostChangedInTree,
            lastPushedHostname: lastPushedHostnameValue(),
            newHostname: newHostname,
            lastPushedLocality: lastPushedLocalityValue(),
            newLocality: locality,
            lastPushedLocalityVerified: lastPushedLocalityVerifiedValue(),
            newLocalityVerified: localityVerified
        ) {
            recordLastPushedHost(newHostname, locality: locality, verified: localityVerified)
            let line = numberOfScrollbackLines() + cursorY()
            let pwd = workingDirectory(onLine: line)
            let queue = mutationQueue()
            addUnmanagedPausedSideEffect({ delegate, unpauser in
                delegate.screenCurrentHostDidChange(
                    remoteHostObj,
                    pwd: pwd,
                    viaSSHIntegration: viaSSHIntegration
                )
                queue.async {
                    completion()
                    unpauser.unpause()
                }
            }, name: "set host/user/ssh")
        } else {
            completion()
        }
    }

    @discardableResult
    @objc(setRemoteHost:user:locality:localityVerified:onLine:)
    func setRemoteHost(
        _ host: String?,
        user: String?,
        locality: VT100RemoteHostLocality,
        localityVerified: Bool,
        onLine line: Int32
    ) -> VT100RemoteHostReading {
        let remoteHostObj = VT100RemoteHost(
            username: user,
            hostname: host,
            locality: locality,
            localityVerified: localityVerified
        )
        let range = VT100GridCoordRangeMake(0, line, width(), line)
        DLog("setRemoteHost:\(remoteHostObj)")
        mutableIntervalTree().add(remoteHostObj, with: interval(for: range))
        return remoteHostObj
    }

    @objc(setReturnCodeOfLastCommand:)
    func setReturnCodeOfLastCommand(_ returnCode: Int32) {
        DLog("FinalTerm: terminalReturnCodeOfLastCommandWas:\(returnCode)")
        let mark = lastCommandMark
        let doppel = mark.flatMap { doppelganger(of: $0) } as? VT100ScreenMarkReading
        DLog("Set return code for mark \(String(describing: mark)) to \(returnCode)")
        if let mark, let mutableMark = mark as? IntervalTreeObject {
            DLog("FinalTerm: setting code on mark \(mark)")
            let line = Int(Int64(coordRange(for: mutableMark.entry?.interval).start.y) + cumulativeScrollbackOverflow)
            let originalType = iTermIntervalTreeObjectTypeForObject(mark)
            mutableIntervalTree().mutate(mutableMark) { obj in
                (obj as? VT100ScreenMark)?.code = returnCode
            }
            let type = iTermIntervalTreeObjectTypeForObject(mark)
            addIntervalTreeSideEffect({ observer in
                observer.intervalTreeDidRemoveObject(of: originalType, onLine: line)
                observer.intervalTreeDidAddObject(of: type, onLine: line)
            }, name: "set rc 0")
            let remoteHost = self.remoteHost(onLine: numberOfLines()).flatMap { doppelganger(of: $0) } as? VT100RemoteHostReading
            if let doppel {
                addSideEffect({ delegate in
                    delegate.screenDidUpdateReturnCode(forMark: doppel, remoteHost: remoteHost)
                }, name: "set rc 1")
            }
        } else {
            DLog("No last command mark found.")
        }
        // Snapshot the key reporting flags now, on the mutation thread, as of the FTCS D token. (Issue 13015.)
        let keyReportingFlags = terminalKeyReportingFlags
        addSideEffect({ delegate in
            delegate.screenCommandDidExit(
                withCode: returnCode,
                keyReportingFlags: keyReportingFlags,
                mark: doppel
            )
        }, name: "set rc 2")
    }

    @objc func commandWasAborted() {
        let screenMark = lastPromptMark
        var hadMark = false
        var abortLine: Int32 = 0
        var outputRange = VT100GridCoordRangeMake(0, 0, 0, 0)
        var command: String?
        if let screenMark, let mutableMark = screenMark as? VT100ScreenMark {
            hadMark = true
            let lineRange = lineNumberRange(of: mutableMark.entry?.interval)
            abortLine = lineRange.location
            outputRange = rangeOfOutput(forCommandMark: screenMark)
            command = content(in: screenMark.commandRange).map { $0.stringValue }.joined(separator: "\n")

            DLog("Removing last command mark \(screenMark)")
            let relativeLine = coordRange(for: mutableMark.entry?.interval).start.y
            let absLine = Int(Int64(relativeLine) + cumulativeScrollbackOverflow)
            let objectType = iTermIntervalTreeObjectTypeForObject(screenMark)
            addIntervalTreeSideEffect({ observer in
                observer.intervalTreeDidRemoveObject(of: objectType, onLine: absLine)
            }, name: "command was aborted 1")
            DLog("Command was aborted. Remove \(screenMark)")
            _ = mutableIntervalTree().remove(mutableMark)
            _ = mutableSavedIntervalTree().remove(mutableMark)
            mutableMarkCache.remove(mark: mutableMark, line: Int(relativeLine))
        }
        invalidateCommandStartCoordWithoutSideEffects()
        didUpdatePromptLocation()
        commandDidEnd(with: VT100GridCoordRangeMake(-1, -1, -1, -1))
        if hadMark, let screenMark {
            addSideEffect({ delegate in
                delegate.screenCommandDidAbort(
                    onLine: abortLine,
                    outputRange: outputRange,
                    command: command ?? "",
                    mark: screenMark
                )
            }, name: "command was aborted 2")
        }
        pruneAidRegistry()
    }

    @objc(promptEndedAndCommandStartedAt:shortCircuitDups:)
    func promptEndedAndCommandStarted(
        at commandStartLocation: VT100GridCoord,
        shortCircuitDups: Bool
    ) {
        DLog("FinalTerm: terminalCommandDidStart")
        let promptRange = VT100GridAbsCoordRangeMake(
            currentPromptRange.start.x,
            currentPromptRange.start.y,
            commandStartLocation.x,
            Int64(commandStartLocation.y) + Int64(numberOfScrollbackLines()) + cumulativeScrollbackOverflow
        )
        DLog("Prompt range is \(VT100GridAbsCoordRangeDescription(promptRange))")
        if shortCircuitDups && VT100GridAbsCoordRangeEquals(currentPromptRange, promptRange) {
            DLog("Re-setting end-of-prompt. Short circuit.")
            return
        }
        let captureRange = VT100ScreenPromptAndCommandPolicy.promptCaptureRange(for: promptRange)
        let promptText = content(in: captureRange).filter { sca in
            let trimmed = (sca.stringValue as NSString).trimmingTrailingWhitespace()
            return !trimmed.isEmpty
        }
        currentPromptRange = promptRange
        commandDidStart(atScreenCoord: commandStartLocation)
        let line = numberOfScrollbackLines() + commandStartLocation.y
        let rawMark = updatePromptMarkRangesForPromptEnding(onLine: line, promptText: promptText)
        let mark = rawMark.flatMap { doppelganger(of: $0) } as? VT100ScreenMarkReading
        notifyPromptStateMachineDidCapturePrompt(promptText)
        addMarksForPaths(in: captureRange)
        if let mark {
            addSideEffect({ delegate in
                delegate.screenPromptDidEnd(withMark: mark)
            }, name: "prompt ended and command started")
        }
    }

    @objc(addMarksForPathsInRange:)
    func addMarksForPaths(in absRange: VT100GridAbsCoordRange) {
        let extractor = iTermTextExtractor(dataSource: self)
        let offset = totalScrollbackOverflow()
        let range = VT100GridCoordRangeFromAbsCoordRange(absRange, offset)
        if !VT100ScreenPromptAndCommandPolicy.shouldSniffPaths(in: range) {
            DLog("Range is too long: \(VT100GridAbsCoordRangeDescription(absRange)) (\(VT100GridCoordRangeDescription(range)))")
            return
        }
        let sniffer = PathSniffer(
            extractor: extractor,
            range: range,
            remoteHost: lastRemoteHost,
            offset: offset,
            pwd: currentWorkingDirectory() ?? "",
            width: width(),
            queue: mutationQueue()
        )
        sniffer.delegate = self
        sniffer.sniff()
        if sniffer.hasSideEffects {
            sniffer.executeSideEffects(statter: self)
        }
    }

    @objc
    func kittyImageControllerSessionIsRemote() -> Bool {
        return lastRemoteHost?.localityState == .remote
    }

    @objc(contentInRange:)
    func content(in range: VT100GridAbsCoordRange) -> [ScreenCharArray] {
        var result: [ScreenCharArray] = []
        let offset = cumulativeScrollbackOverflow
        var y = range.start.y
        while y <= range.end.y {
            if y < offset {
                y += 1
                continue
            }
            let sca = screenCharArray(forLine: Int32(y - offset))
            sca.makeSafe()
            var adjusted = sca
            if y == range.end.y {
                adjusted = adjusted.removingLast(adjusted.length - range.end.x)
            }
            if y == range.start.y {
                adjusted = adjusted.removingFirst(range.start.x)
            }
            result.append(adjusted)
            y += 1
        }
        return result
    }

    @discardableResult
    @objc(updatePromptMarkRangesForPromptEndingOnLine:promptText:)
    func updatePromptMarkRangesForPromptEnding(
        onLine line: Int32,
        promptText: [ScreenCharArray]
    ) -> VT100ScreenMarkReading? {
        guard let mark = lastPromptMark, let mutableMark = mark as? IntervalTreeObject else {
            return nil
        }
        let x = currentGrid.cursor.x
        let y = Int64(line) + cumulativeScrollbackOverflow
        mutableIntervalTree().mutate(mutableMark) { obj in
            guard let screenMark = obj as? VT100ScreenMark else {
                return
            }
            screenMark.promptRange = VT100GridAbsCoordRangeMake(
                screenMark.promptRange.start.x,
                screenMark.promptRange.end.y,
                x,
                y
            )
            screenMark.commandRange = VT100GridAbsCoordRangeMake(x, y, x, y)
            screenMark.promptText = promptText
        }
        return mark
    }

    @objc func commandDidEnd() {
        DLog("FinalTerm: terminalCommandDidEnd")
        currentPromptRange = VT100GridAbsCoordRangeMake(0, 0, 0, 0)
        _ = commandDidEnd(at: VT100GridAbsCoordMake(
            currentGrid.cursor.x,
            Int64(currentGrid.cursor.y) + Int64(numberOfScrollbackLines()) + cumulativeScrollbackOverflow
        ))
    }

    @discardableResult
    @objc(commandDidEndAtAbsCoord:)
    func commandDidEnd(at coord: VT100GridAbsCoord) -> Bool {
        DLog("commandDidEndAtAbsCoord self.commandStartCoord.x=\(commandStartCoord.x)")
        if commandStartCoord.x != -1 {
            didUpdatePromptLocation()
            commandDidEnd(with: commandRange)
            invalidateCommandStartCoord()
            startOfRunningCommandOutput = coord
            // The command’s output begins here. Nothing has been appended to it yet.
            setAppendedTextSinceCommandExecutedFlag(false)
            return true
        }
        return false
    }
}

// MARK: - Wave 33 Pure Policies

enum VT100ScreenFoldAndIntervalTreePolicy {
    static func composerCommandLayout(
        command: String,
        startingAt startAbsCoord: VT100GridAbsCoord,
        cellLength: Int32,
        width: Int32
    ) -> (
        firstLine: String,
        fullCommand: String,
        commandRange: VT100GridAbsCoordRange,
        outputStart: VT100GridAbsCoord
    ) {
        let whitespaceAndNewlines = CharacterSet.whitespacesAndNewlines
        var scalars = command.unicodeScalars[...]
        while let last = scalars.last, whitespaceAndNewlines.contains(last) {
            scalars = scalars.dropLast()
        }
        let trimmed = String(scalars)
        let firstLine: String
        if let newlineIndex = trimmed.firstIndex(of: "\n") {
            firstLine = String(trimmed[..<newlineIndex])
        } else {
            firstLine = trimmed
        }
        let effectiveWidth = width > 0 ? width : 1
        let totalX = startAbsCoord.x + cellLength
        let endX = totalX % effectiveWidth
        let endY = startAbsCoord.y + Int64(totalX / effectiveWidth)
        let commandRange = VT100GridAbsCoordRangeMake(startAbsCoord.x, startAbsCoord.y, endX, endY)
        let outputStart = VT100GridAbsCoordMake(0, endY + 1)
        return (firstLine: firstLine, fullCommand: trimmed, commandRange: commandRange, outputStart: outputStart)
    }

    static func inferredEndOfCommandCoord(
        cursor: VT100GridCoord,
        scrollbackLines: Int32,
        cumulativeOverflow: Int64
    ) -> VT100GridAbsCoord {
        var y = Int64(cursor.y) + Int64(scrollbackLines) + cumulativeOverflow
        if cursor.x > 0 {
            // End of command was detected before the newline came in. This is the normal case.
            y += 1
        }
        return VT100GridAbsCoordMake(0, y)
    }

    static func fakePromptDetectedAbsLineAfterInfer(commandDidEnd: Bool) -> Int64 {
        return commandDidEnd ? -2 : -1
    }

    static func shouldEraseMarkCacheUpToRange(
        coordRangeToSaveStartX: Int32,
        absCoordRangeToClear: VT100GridAbsCoordRange
    ) -> Bool {
        return coordRangeToSaveStartX < 0 &&
            absCoordRangeToClear.start.y == 0 &&
            absCoordRangeToClear.start.x == 0
    }

    static func unfoldClampedRange(
        markRange: VT100GridAbsCoordRange,
        totalScrollbackOverflow: Int64
    ) -> VT100GridAbsCoordRange? {
        if markRange.end.y < totalScrollbackOverflow {
            return nil
        }
        var clamped = markRange
        if clamped.start.y <= totalScrollbackOverflow {
            clamped.start.y = totalScrollbackOverflow
        }
        return clamped
    }

    static func resizedMarkRanges(
        originalRange: VT100GridAbsCoordRange,
        newHeight: Int32,
        totalScrollbackOverflow: Int64
    ) -> (
        replaceRange: VT100GridAbsCoordRange,
        replacementIntervalRange: VT100GridAbsCoordRange
    )? {
        if originalRange.end.y < totalScrollbackOverflow {
            return nil
        }
        var replaceRange = originalRange
        replaceRange.start.y = max(totalScrollbackOverflow, replaceRange.start.y)
        var replacementIntervalRange = originalRange
        replacementIntervalRange.end.y = replacementIntervalRange.start.y + Int64(newHeight) - 1
        replacementIntervalRange.start.y = max(totalScrollbackOverflow, replacementIntervalRange.start.y)
        return (replaceRange: replaceRange, replacementIntervalRange: replacementIntervalRange)
    }

    static func blockMarkAbsCoordRange(
        relativeLocation: Int,
        relativeMax: Int,
        baseAbsLine: Int64,
        width: Int32
    ) -> VT100GridAbsCoordRange {
        return VT100GridAbsCoordRangeMake(
            0,
            Int64(relativeLocation) + baseAbsLine,
            width - 1,
            Int64(relativeMax - 1) + baseAbsLine
        )
    }

    static func bottommostFoldAbsLine(foldStartLines: [Int64]) -> Int64 {
        return foldStartLines.max() ?? -1
    }
}

// MARK: - Wave 33 Interval Tree, Shell Integration, Annotations, Folding & Portholes

extension VT100ScreenMutableState {
    // MARK: Interval Tree

    @objc(setName:forMark:)
    func setName(_ name: String?, for mark: VT100ScreenMark) {
        guard mutableIntervalTree().contains(mark) else {
            return
        }
        let hadName = mark.name != nil
        mutableIntervalTree().mutate(mark) { mutableObj in
            if let mutableMark = mutableObj as? VT100ScreenMark {
                mutableMark.name = name
            }
        }
        let guid = mark.guid
        namedMarks.removeAll { obj in
            guard let reading = obj as? VT100ScreenMarkReading else {
                return false
            }
            return reading.guid == guid
        }
        if name != nil {
            namedMarks.append(mark)
        }
        namedMarksDirty = true
        if hadName {
            let endY = absCoordRange(for: mark.entry?.interval).end.y
            removeBookmarkAnnotation(for: mark, atAbsLine: endY)
        }
        if name != nil {
            addBookmarkAnnotation(for: mark)
        }
    }

    @discardableResult
    @objc(addMarkStartingAtAbsoluteLine:oneLine:ofClass:)
    func addMarkStarting(atAbsoluteLine line: Int64, oneLine: Bool, ofClass markClass: AnyClass) -> iTermMarkProtocol? {
        return addMarkStarting(atAbsoluteLine: line, oneLine: oneLine, ofClass: markClass, modifier: nil)
    }

    @discardableResult
    @objc(addMarkStartingAtAbsoluteLine:column:oneLine:ofClass:)
    func addMarkStarting(atAbsoluteLine line: Int64, column: Int32, oneLine: Bool, ofClass markClass: AnyClass) -> iTermMarkProtocol? {
        return addMarkStarting(atAbsoluteLine: line, column: column, oneLine: oneLine, ofClass: markClass, modifier: nil)
    }

    @discardableResult
    @objc(addMarkStartingAtAbsoluteLine:oneLine:ofClass:modifier:)
    func addMarkStarting(
        atAbsoluteLine line: Int64,
        oneLine: Bool,
        ofClass markClass: AnyClass,
        modifier: ((iTermMarkProtocol) -> Void)?
    ) -> iTermMarkProtocol? {
        return addMarkStarting(atAbsoluteLine: line, column: -1, oneLine: oneLine, ofClass: markClass, modifier: modifier)
    }

    @discardableResult
    @objc(addMarkStartingAtAbsoluteLine:column:oneLine:ofClass:modifier:)
    func addMarkStarting(
        atAbsoluteLine line: Int64,
        column: Int32,
        oneLine: Bool,
        ofClass markClass: AnyClass,
        modifier: ((iTermMarkProtocol) -> Void)?
    ) -> iTermMarkProtocol? {
        let mark = makeMark(of: markClass)
        modifier?(mark)
        return addMark(mark, onLine: line, column: column, singleLine: oneLine)
    }

    @discardableResult
    @objc(removeObjectFromIntervalTree:)
    func removeObject(fromIntervalTree obj: IntervalTreeObject) -> Bool {
        DLog("Remove \(obj)")
        let formerInterval = obj.entry?.interval
        willRemoveObjects(fromIntervalTree: [obj])
        DLog("removeObjectFromIntervalTree: \(obj)")
        let removed = mutableIntervalTree().remove(obj)
        didRemoveObjectFromIntervalTree(obj, formerInterval: formerInterval)
        return removed
    }

    private func willRemoveObjects(fromIntervalTree objects: [IntervalTreeObject]) {
        let screenMarks = objects.compactMap { $0 as? VT100ScreenMark }
        willRemoveScreenMarks(fromIntervalTree: screenMarks)
        let annotations = objects.compactMap { $0 as? PTYAnnotation }
        willRemoveAnnotations(fromIntervalTree: annotations)
    }

    private func willRemoveAnnotations(fromIntervalTree objects: [PTYAnnotation]) {
        for obj in objects {
            mutableIntervalTree().mutate(obj) { mutableObj in
                if let mutableAnnotation = mutableObj as? PTYAnnotation {
                    mutableAnnotation.willRemove()
                }
            }
        }
    }

    @objc(removeObjectsFromIntervalTree:)
    func removeObjects(fromIntervalTree objects: [IntervalTreeObject]) {
        willRemoveObjects(fromIntervalTree: objects)
        for obj in objects {
            let formerInterval = obj.entry?.interval
            let removed = mutableIntervalTree().remove(obj)
            it_assert(removed, "Failed to remove object \(obj) from interval tree")
            didRemoveObjectFromIntervalTree(obj, formerInterval: formerInterval)
            // Permanent removal: reclaim any portholes carried by a removed fold.
            reclaimPortholesCarried(byPermanentlyRemovedFold: obj)
        }
    }

    @objc(removeIntervalTreeObjectsInRange:)
    func removeIntervalTreeObjects(in coordRange: VT100GridCoordRange) {
        _ = removeIntervalTreeObjects(
            in: coordRange,
            exceptCoordRange: VT100GridCoordRangeMake(-1, -1, -1, -1)
        )
    }

    @discardableResult
    @objc(removeIntervalTreeObjectsInRange:exceptCoordRange:)
    func removeIntervalTreeObjects(
        in coordRange: VT100GridCoordRange,
        exceptCoordRange coordRangeToSave: VT100GridCoordRange
    ) -> NSMutableArray {
        let absCoordRangeToClear = VT100GridAbsCoordRangeFromCoordRange(
            coordRange,
            cumulativeScrollbackOverflow
        )
        let absCoordRangeToSave: VT100GridAbsCoordRange
        if coordRangeToSave.start.x < 0 {
            absCoordRangeToSave = VT100GridAbsCoordRangeMake(-1, -1, -1, -1)
            if VT100ScreenFoldAndIntervalTreePolicy.shouldEraseMarkCacheUpToRange(
                coordRangeToSaveStartX: coordRangeToSave.start.x,
                absCoordRangeToClear: absCoordRangeToClear
            ) {
                let clearInterval = interval(for: absCoordRangeToClear)
                mutableMarkCache.eraseUpTo(location: clearInterval.location)
            }
        } else {
            absCoordRangeToSave = VT100GridAbsCoordRangeFromCoordRange(
                coordRangeToSave,
                cumulativeScrollbackOverflow
            )
        }
        return removeIntervalTreeObjects(
            inAbsRange: absCoordRangeToClear,
            exceptAbsCoordRange: absCoordRangeToSave
        )
    }

    @discardableResult
    @objc(removeIntervalTreeObjectsInAbsRange:exceptAbsCoordRange:)
    func removeIntervalTreeObjects(
        inAbsRange absCoordRange: VT100GridAbsCoordRange,
        exceptAbsCoordRange absCoordRangeToSave: VT100GridAbsCoordRange
    ) -> NSMutableArray {
        DLog("Remove interval tree objects in range \(VT100GridAbsCoordRangeDescription(absCoordRange))")
        let intervalToClear = interval(for: absCoordRange)
        let marksToMove = NSMutableArray()
        var marksToRemove: [IntervalTreeObject] = []

        if let objects = intervalTree.objects(in: intervalToClear) as? [IntervalTreeObject] {
            for obj in objects {
                let absMarkRange = self.absCoordRange(for: obj.entry?.interval)
                if VT100GridAbsCoordRangeContainsAbsCoord(absCoordRangeToSave, absMarkRange.start) {
                    marksToMove.add(obj)
                } else {
                    DLog("Remove \(obj) with range \(VT100GridAbsCoordRangeDescription(absMarkRange))")
                    marksToRemove.append(obj)
                }
            }
        }
        removeObjects(fromIntervalTree: marksToRemove)
        return marksToMove
    }

    // MARK: Shell Integration

    @objc func assignCurrentCommandEndDate() {
        guard let screenMark = lastCommandMark,
              screenMark.firstLineOfCommand != nil,
              screenMark.endDate == nil,
              let mutableMark = screenMark as? IntervalTreeObject else {
            return
        }
        let now = Date()
        mutableIntervalTree().mutate(mutableMark) { obj in
            if let mark = obj as? VT100ScreenMark {
                mark.endDate = now
            }
        }
    }

    @discardableResult
    @objc(addMarkOnLine:ofClass:)
    func addMark(onLine line: Int32, of markClass: AnyClass) -> iTermMarkProtocol? {
        return addMark(onLine: line, column: -1, of: markClass)
    }

    @discardableResult
    @objc(addMarkOnLine:column:ofClass:)
    func addMark(onLine line: Int32, column: Int32, of markClass: AnyClass) -> iTermMarkProtocol? {
        DLog("addMarkOnLine:\(line) ofClass:\(markClass)")
        guard let newMark = addMarkStarting(
            atAbsoluteLine: cumulativeScrollbackOverflow + Int64(line),
            column: column,
            oneLine: column < 0,
            ofClass: markClass
        ) else {
            return nil
        }
        if consumeAlertOnNextMark() {
            addPausedSideEffect({ delegate, unpauser in
                delegate.screenDidAdd(newMark, alert: true) {
                    unpauser.unpause()
                }
            }, name: "add mark on line/column of class 1")
        } else {
            addSideEffect({ delegate in
                delegate.screenDidAdd(newMark, alert: false) {}
            }, name: "add mark on line/column of class 2")
        }
        return newMark
    }

    @objc func didUpdatePromptLocation() {
        DLog("didUpdatePromptLocation \(self)")
        shouldExpectPromptMarks = true
    }

    @objc(removeUnusedPromptMarkOnLine:)
    func removeUnusedPromptMark(onLine line: Int32) {
        guard let mark = promptMark(onLine: line),
              !mark.hasCode,
              mark.firstLineOfCommand == nil,
              mark.lineStyle == (config?.useLineStyleMarks ?? false) else {
            return
        }
        removeObject(fromIntervalTree: mark)
        mutableMarkCache[Int(line)] = nil
    }

    @objc func intervalTreeDump() -> String {
        var lines: [String] = []
        let enumerator = intervalTree.forwardLocationEnumerator(at: 0)
        for case let objects as [IntervalTreeImmutableObject] in enumerator {
            for object in objects {
                guard let interval = object.entry?.interval else {
                    continue
                }
                lines.append("In range \(VT100GridAbsCoordRangeDescription(absCoordRange(for: interval))): \(object)")
            }
        }
        return lines.joined(separator: "\n")
    }

    @discardableResult
    @objc(insertNewlinesBeforeAddingPromptMarkAfterPrompt:)
    func insertNewlinesBeforeAddingPromptMark(afterPrompt: Bool) -> Int32 {
        guard config?.useLineStyleMarks ?? false else {
            return 0
        }
        var count: Int32 = 0
        if !afterPrompt {
            if !currentGrid.lineIsEmpty(currentGrid.cursor.y) {
                appendCarriageReturnLineFeed()
                count += 1
            }
        }
        appendCarriageReturnLineFeed()
        count += 1
        return count
    }

    @objc(setCoordinateOfCommandStart:)
    func setCoordinateOfCommandStart(_ coord: VT100GridAbsCoord) {
        commandStartCoord = coord
        didUpdatePromptLocation()
        commandRangeDidChange()
    }

    @objc func saveCursorLine() {
        let scrollbackLines = linebuffer.numLines(withWidth: currentGrid.size.width)
        addMark(onLine: scrollbackLines + currentGrid.cursor.y, of: VT100ScreenMark.self)
    }

    @objc(setCommandStartCoordWithoutSideEffects:)
    func setCommandStartCoordWithoutSideEffects(_ coord: VT100GridAbsCoord) {
        commandStartCoord = coord
    }

    @objc func invalidateCommandStartCoordWithoutSideEffects() {
        setCommandStartCoordWithoutSideEffects(VT100GridAbsCoordMake(-1, -1))
    }

    @objc func invalidateCommandStartCoord() {
        setCoordinateOfCommandStart(VT100GridAbsCoordMake(-1, -1))
    }

    @objc(commandDidStartAtScreenCoord:)
    func commandDidStart(atScreenCoord coord: VT100GridCoord) {
        commandDidStart(at: VT100GridAbsCoordMake(
            coord.x,
            Int64(coord.y) + Int64(numberOfScrollbackLines()) + cumulativeScrollbackOverflow
        ))
    }

    @objc(commandDidStartAt:)
    func commandDidStart(at coord: VT100GridAbsCoord) {
        setCoordinateOfCommandStart(coord)
    }

    @objc func commandDidStart() {
        promptEndedAndCommandStarted(at: currentGrid.cursor, shortCircuitDups: true)
    }

    @objc func didSendCommand() {
        DLog("didSendCommand (trigger-detected prompt path)")
        commandDidEnd()
    }

    @objc(composerWillSendCommand:startingAt:)
    func composerWillSendCommand(_ command: String, startingAt startAbsCoord: VT100GridAbsCoord) {
        notifyPromptStateMachineWillSendCommand()
        guard let mark = lastPromptMark,
              let mutableMark = mark as? IntervalTreeObject else {
            return
        }
        mutableIntervalTree().mutate(mutableMark) { [weak self] obj in
            guard let self, let screenMark = obj as? VT100ScreenMark else {
                return
            }
            self.setCommand(command, startingAt: startAbsCoord, in: screenMark)
        }
    }

    private func setCommand(
        _ command: String,
        startingAt startAbsCoord: VT100GridAbsCoord,
        in screenMark: VT100ScreenMark
    ) {
        let cellLen = lengthOfString(inCells: command)
        let layout = VT100ScreenFoldAndIntervalTreePolicy.composerCommandLayout(
            command: command,
            startingAt: startAbsCoord,
            cellLength: cellLen,
            width: width()
        )
        screenMark.firstLineOfCommand = layout.firstLine
        screenMark.fullCommand = layout.fullCommand
        screenMark.commandRange = layout.commandRange
        screenMark.outputStart = layout.outputStart
    }

    @objc func didInferEndOfCommand() {
        DLog("Inferring end of command")
        let coord = VT100ScreenFoldAndIntervalTreePolicy.inferredEndOfCommandCoord(
            cursor: currentGrid.cursor,
            scrollbackLines: linebuffer.numLines(withWidth: currentGrid.size.width),
            cumulativeOverflow: cumulativeScrollbackOverflow
        )
        let ended = commandDidEnd(at: coord)
        fakePromptDetectedAbsLine = VT100ScreenFoldAndIntervalTreePolicy.fakePromptDetectedAbsLineAfterInfer(
            commandDidEnd: ended
        )
    }

    // MARK: Annotations

    @discardableResult
    @objc(addNoteWithText:inAbsoluteRange:)
    func addNote(withText text: String, inAbsoluteRange absRange: VT100GridAbsCoordRange) -> PTYAnnotationReading? {
        let range = VT100GridCoordRangeFromAbsCoordRange(absRange, cumulativeScrollbackOverflow)
        if range.start.x < 0 {
            return nil
        }
        let annotation = PTYAnnotation()
        annotation.stringValue = text
        addAnnotation(annotation, in: range, focus: false, visible: true)
        return annotation
    }

    @objc(removeAnnotation:)
    func removeAnnotation(_ annotation: PTYAnnotation) {
        if intervalTree.contains(annotation) {
            lastCommandMark = nil
            DLog("removeannotation \(annotation)")
            let removed = removeObject(fromIntervalTree: annotation)
            it_assert(removed, "Failed to remove annotation from interval tree")
        } else if savedIntervalTree?.contains(annotation) == true {
            lastCommandMark = nil
            let removed = mutableSavedIntervalTree().remove(annotation)
            it_assert(removed, "Failed to remove annotation from saved interval tree")
        }
        setNeedsRedraw()
    }

    @objc(addAnnotation:inRange:focus:visible:)
    func addAnnotation(
        _ annotation: PTYAnnotationReading,
        in range: VT100GridCoordRange,
        focus: Bool,
        visible: Bool
    ) {
        guard let mutableAnnotation = annotation as? PTYAnnotation else {
            return
        }
        assignSelf(asAnnotationDelegate: mutableAnnotation)
        DLog("addAnnotation:inRange:focus:")
        mutableIntervalTree().add(mutableAnnotation, with: interval(for: range))
        currentGrid.markAllCharsDirty(true, updateTimestamps: false)
        let doppelganger = mutableAnnotation.doppelganger()
        let line = Int(Int64(range.start.y) + cumulativeScrollbackOverflow)
        addIntervalTreeSideEffect({ observer in
            observer.intervalTreeDidAddObject(of: .annotation, onLine: line)
        }, name: "add annotation 1")
        // Because -refresh gets called.
        addUnmanagedPausedSideEffect({ delegate, unpauser in
            delegate.screenDidAddNote(doppelganger, focus: focus, visible: visible)
            unpauser.unpause()
        }, name: "add annotation 2")
    }

    @objc(setStringValueOfAnnotation:to:)
    func setStringValue(ofAnnotation annotation: PTYAnnotationReading?, to stringValue: String) {
        DLog("Set progenitor \(String(describing: annotation)) to \(stringValue)")
        guard let annotation, let mutableObj = annotation as? IntervalTreeObject else {
            return
        }
        mutableIntervalTree().mutate(mutableObj) { obj in
            guard let mutableAnnotation = obj as? PTYAnnotation else {
                return
            }
            DLog("\(mutableAnnotation).stringValue=\(stringValue)")
            mutableAnnotation.setStringValueWithoutSideEffects(stringValue)
        }
    }

    // MARK: Folding & Portholes

    @objc(replaceMark:withLines:savedITOs:)
    func replaceMark(
        _ mark: iTermMark,
        withLines lines: [ScreenCharArray],
        savedITOs: [SavedIntervalTreeObject]
    ) {
        let rawRange = absCoordRange(for: mark.entry?.interval)
        guard let range = VT100ScreenFoldAndIntervalTreePolicy.unfoldClampedRange(
            markRange: rawRange,
            totalScrollbackOverflow: totalScrollbackOverflow()
        ) else {
            return
        }
        DLog("Unfold")
        DLog("Before unfold:")
        DLog("\(compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects())")
        let commandMark = mutableMarkCache[Int(range.start.y)] as? VT100ScreenMark
        let commandMarkInterval = commandMark?.entry?.interval.copy() as? Interval
        if let commandMark {
            mutableIntervalTree().remove(commandMark)
        }

        let currentWidth = width()
        let lb = LineBuffer()
        for sca in lines {
            lb.append(sca, width: currentWidth)
        }
        let numLines = lb.numLines(withWidth: currentWidth)
        let reflowed: [ScreenCharArray] = (0..<numLines).map { line in
            lb.screenCharArray(forLine: line, width: currentWidth, paddedTo: currentWidth, eligibleForDWC: false)
        }

        let reason: iTermLinesShiftedReason = (mark is PortholeMark) ? .portholeRemoved : .unfold
        _ = wave33Replace(
            range,
            withLines: reflowed,
            markProvider: { mark as? iTermWidthSavingMark },
            reason: reason,
            captureRemovedITOs: nil,
            captureRemovedLines: nil,
            beforeDeferred: nil
        )
        if mark.entry != nil {
            mutableIntervalTree().remove(mark)
        }
        addSavedIntervalTreeObjects(savedITOs, baseLine: range.start.y)

        // Re-show any porthole views that were hidden when this region was folded.
        for saved in savedITOs {
            let obj = saved.object
            guard iTermIntervalTreeObjectTypeForObject(obj) == .porthole,
                  let interval = obj.entry?.interval else {
                continue
            }
            let doppelganger = obj.doppelganger()
            let line = Int(absCoordRange(for: interval).start.y)
            addIntervalTreeSideEffect({ observer in
                observer.intervalTreeDidUnhideObject(doppelganger, of: .porthole, onLine: line)
            }, name: "unfold: unhide porthole")
        }

        if let commandMark, let commandMarkInterval {
            DLog("Add command mark \(commandMark) back at \(VT100GridAbsCoordRangeDescription(absCoordRange(for: commandMarkInterval)))")
            mutableIntervalTree().add(commandMark, with: commandMarkInterval)
        }

        if !(config?.unlimitedScrollback ?? false) {
            incrementOverflow(by: linebuffer.dropExcessLines(withWidth: currentWidth))
        }
        if config?.useLineStyleMarks ?? false {
            movePromptUnderComposerIfNeeded()
        }

        DLog("After unfold:")
        DLog("\(compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects())")
    }

    @discardableResult
    @objc(removeFoldsInRange:)
    func removeFolds(in foldRange: NSRange) -> Bool {
        let foldMarks = foldMarks(inAbsLineRange: foldRange, max: UInt.max).compactMap { $0 as? FoldMark }
        for mark in foldMarks {
            unfoldMark(mark)
        }
        setNeedsRedraw()
        return !foldMarks.isEmpty
    }

    private func unfoldMark(_ mark: FoldMark) {
        replaceMark(mark, withLines: mark.savedLines ?? [], savedITOs: mark.savedITOs ?? [])
        markFoldCacheDirty()
        reloadMarkCache()
        setNeedsRedraw()
    }

    @objc func recomputeBottommostFoldAbsLine() {
        let fullRange = NSRange(location: Int(cumulativeScrollbackOverflow), length: Int(numberOfLines()))
        let folds = foldMarks(inAbsLineRange: fullRange, max: UInt.max)
        let startLines = folds.map { fold in
            absCoordRange(for: fold.entry?.interval).start.y
        }
        setBottommostFoldAbsLine(VT100ScreenFoldAndIntervalTreePolicy.bottommostFoldAbsLine(foldStartLines: startLines))
    }

    @objc(replaceRange:withLine:promptLength:)
    func replaceRange(_ absRange: VT100GridAbsCoordRange, withLine line: ScreenCharArray, promptLength: Int) {
        replaceRange(absRange, withLines: [line], promptLength: promptLength, blockMarks: nil)
    }

    private func imageCodesUsed(in absRange: VT100GridAbsCoordRange) -> Set<Int32> {
        let range = VT100GridCoordRangeFromAbsCoordRange(absRange, cumulativeScrollbackOverflow)
        var gridRange = VT100GridRangeMake(range.start.y, range.end.y - range.start.y + 1)
        let foldMarks = foldMarks(in: gridRange)
        // Image marks occur below the image so search one extra line.
        gridRange.length += 1
        let imageMarks = imageMarks(in: gridRange)

        var codes = Set<Int32>()
        for imageMark in imageMarks {
            codes.insert(imageMark.imageCode.int32Value)
        }
        for foldMark in foldMarks {
            codes.formUnion(foldMark.imageCodes)
        }
        return codes
    }

    @objc(replaceRange:withLines:promptLength:blockMarks:)
    func replaceRange(
        _ absRange: VT100GridAbsCoordRange,
        withLines lines: [ScreenCharArray],
        promptLength: Int,
        blockMarks: [String: iTermRange]?
    ) {
        DLog("replaceRange:withLine: (fold)")
        var savedITOs: [SavedIntervalTreeObject] = []
        var savedLines: [ScreenCharArray] = []
        let imageCodes = imageCodesUsed(in: absRange)
        var createdFoldMark: FoldMark?
        let currentWidth = width()
        let markRange = wave33Replace(
            absRange,
            withLines: lines,
            markProvider: { createdFoldMark },
            reason: .fold,
            captureRemovedITOs: { removed in
                savedITOs = removed ?? []
            },
            captureRemovedLines: { removed in
                savedLines = removed ?? []
            },
            beforeDeferred: { markRange in
                guard VT100GridAbsCoordRangeIsValid(markRange) else {
                    return
                }
                if let blockMarks {
                    for (key, range) in blockMarks {
                        if self.blockMark(withID: key) != nil {
                            continue
                        }
                        let blockMark = BlockMark()
                        blockMark.blockID = key
                        let absCoordRange = VT100ScreenFoldAndIntervalTreePolicy.blockMarkAbsCoordRange(
                            relativeLocation: range.location,
                            relativeMax: range.max,
                            baseAbsLine: absRange.start.y,
                            width: currentWidth
                        )
                        let interval = self.interval(for: absCoordRange)
                        self.mutableIntervalTree().add(blockMark, with: interval)
                        self.setBlockStartAbsLine(absCoordRange.start.y, forBlockID: key)
                    }
                }
                if promptLength >= 0 {
                    let interval = self.interval(for: markRange)
                    let mark = FoldMark(
                        savedLines: savedLines,
                        savedITOs: savedITOs,
                        promptLength: promptLength,
                        imageCodes: imageCodes,
                        width: currentWidth
                    )
                    self.mutableIntervalTree().add(mark, with: interval)
                    createdFoldMark = mark
                    self.markFoldCacheDirty()
                }
            }
        )
        guard VT100GridAbsCoordRangeIsValid(markRange) else {
            return
        }
        if config?.useLineStyleMarks ?? false {
            movePromptUnderComposerIfNeeded()
        }
        setNeedsRedraw()
    }

    @objc(addSavedIntervalTreeObjects:baseLine:)
    func addSavedIntervalTreeObjects(_ savedITOs: [SavedIntervalTreeObject], baseLine: Int64) {
        let extractor = iTermTextExtractor(dataSource: self)
        for obj in savedITOs {
            let itoRange = obj.absCoordRange(baseLine: baseLine, extractor: extractor)
            DLog("Restore ito \(obj) to \(VT100GridAbsCoordRangeDescription(itoRange))")
            if let annotation = obj.object as? PTYAnnotation {
                addAnnotation(
                    annotation,
                    in: VT100GridCoordRangeFromAbsCoordRange(itoRange, totalScrollbackOverflow()),
                    focus: false,
                    visible: false
                )
            } else {
                mutableIntervalTree().add(obj.object, with: interval(for: itoRange))
            }
        }
    }

    @objc(replaceRange:withPorthole:ofHeight:)
    func replaceRange(
        _ absRange: VT100GridAbsCoordRange,
        withPorthole porthole: ObjCPorthole,
        ofHeight numLines: Int32
    ) {
        let lines = (0..<max(0, numLines)).map { _ in ScreenCharArray() }
        var savedITOs: [SavedIntervalTreeObject] = []
        var createdMark: PortholeMark?
        let currentWidth = width()
        let markRange = wave33Replace(
            absRange,
            withLines: lines,
            markProvider: { createdMark },
            reason: .portholeAdded,
            captureRemovedITOs: { removed in
                savedITOs = removed ?? []
            },
            captureRemovedLines: nil,
            beforeDeferred: { markRange in
                guard VT100GridAbsCoordRangeIsValid(markRange) else {
                    return
                }
                porthole.savedITOs = savedITOs
                let interval = self.interval(for: markRange)
                let mark = PortholeMark(porthole.uniqueIdentifier, width: currentWidth)
                self.mutableIntervalTree().add(mark, with: interval)
                createdMark = mark
            }
        )
        guard VT100GridAbsCoordRangeIsValid(markRange) else {
            return
        }
        if config?.useLineStyleMarks ?? false {
            movePromptUnderComposerIfNeeded()
        }
        addSideEffect({ delegate in
            delegate.screenDidAdd(porthole)
        }, name: "replace range with porthole")
    }

    @objc(changeHeightOfMark:to:)
    func changeHeight(of mark: iTermMark, to newHeight: Int32) {
        let rawRange = absCoordRange(for: mark.entry?.interval)
        guard let ranges = VT100ScreenFoldAndIntervalTreePolicy.resizedMarkRanges(
            originalRange: rawRange,
            newHeight: newHeight,
            totalScrollbackOverflow: totalScrollbackOverflow()
        ) else {
            return
        }
        let lines = (0..<max(0, newHeight)).map { _ in ScreenCharArray() }
        _ = wave33Replace(
            ranges.replaceRange,
            withLines: lines,
            markProvider: { mark as? iTermWidthSavingMark },
            reason: .portholeResized,
            captureRemovedITOs: nil,
            captureRemovedLines: nil,
            beforeDeferred: nil
        )
        let interval = interval(for: ranges.replacementIntervalRange)
        mutableIntervalTree().remove(mark)
        mutableIntervalTree().add(mark, with: interval)
        if config?.useLineStyleMarks ?? false {
            movePromptUnderComposerIfNeeded()
        }
    }
}
