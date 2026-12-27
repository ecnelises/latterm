//
//  VT100ScreenMutableStateSupportTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class VT100ScreenMutableStateSupportTests: XCTestCase {
    func testTmuxStateSnapshotMouseModePrecedence() {
        let none = VT100ScreenTmuxStateSnapshot.parse([:])
        XCTAssertEqual(none.mouseMode, .MOUSE_REPORTING_NONE)

        let anyOnly = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictMouseAnyMode: true,
        ])
        XCTAssertEqual(anyOnly.mouseMode, .MOUSE_REPORTING_ALL_MOTION)

        let buttonBeatsAny = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictMouseButtonMode: true,
            kStateDictMouseAnyMode: true,
        ])
        XCTAssertEqual(buttonBeatsAny.mouseMode, .MOUSE_REPORTING_BUTTON_MOTION)

        let standardBeatsAll = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictMouseStandardMode: true,
            kStateDictMouseButtonMode: true,
            kStateDictMouseAnyMode: true,
        ])
        XCTAssertEqual(standardBeatsAll.mouseMode, .MOUSE_REPORTING_NORMAL)
    }

    func testTmuxStateSnapshotMouseFormatPrecedence() {
        let xterm = VT100ScreenTmuxStateSnapshot.parse([:])
        XCTAssertEqual(xterm.mouseFormat, .MOUSE_FORMAT_XTERM)

        let utf8 = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictMouseUTF8Mode: true,
        ])
        XCTAssertEqual(utf8.mouseFormat, .MOUSE_FORMAT_XTERM_EXT)

        let sgrBeatsUTF8 = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictMouseSGRMode: true,
            kStateDictMouseUTF8Mode: true,
        ])
        XCTAssertEqual(sgrBeatsUTF8.mouseFormat, .MOUSE_FORMAT_SGR)
    }

    func testTmuxStateSnapshotTabStopsAndDefaults() {
        let empty = VT100ScreenTmuxStateSnapshot.parse([:])
        XCTAssertEqual(empty.tabStops.first, 8)
        XCTAssertEqual(empty.tabStops.last, 992)
        XCTAssertFalse(empty.tabStops.contains(0))

        let custom = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictTabstops: [NSNumber(value: 4), NSNumber(value: 19)],
        ])
        XCTAssertEqual(Array(custom.tabStops.prefix(5)), [4, 19, 24, 32, 40])
        XCTAssertEqual(custom.tabStops.last, 992)
    }

    func testTmuxStateSnapshotAltScreenSavedCursorAndScrollRegion() {
        let primaryOnly = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictSavedGrid: 0,
            kStateDictAltSavedCX: 10,
            kStateDictAltSavedCY: 5,
            kStateDictScrollRegionUpper: 2,
            kStateDictScrollRegionLower: 10,
        ])
        XCTAssertFalse(primaryOnly.inAltScreen)
        XCTAssertNil(primaryOnly.altSavedCursor)
        XCTAssertEqual(primaryOnly.scrollRegionRows.location, 2)
        XCTAssertEqual(primaryOnly.scrollRegionRows.length, 9)
        XCTAssertNil(primaryOnly.cursorVisibleOverride)
        XCTAssertNil(primaryOnly.wraparoundMode)

        let alt = VT100ScreenTmuxStateSnapshot.parse([
            kStateDictSavedGrid: 1,
            kStateDictAltSavedCX: 12,
            kStateDictAltSavedCY: 7,
            kStateDictCursorMode: 1,
            kStateDictWrapMode: 0,
        ])
        XCTAssertTrue(alt.inAltScreen)
        XCTAssertEqual(alt.altSavedCursor?.x, 12)
        XCTAssertEqual(alt.altSavedCursor?.y, 7)
        XCTAssertEqual(alt.cursorVisibleOverride, true)
        XCTAssertEqual(alt.wraparoundMode, false)
    }

    func testApplyTmuxPaneKeyModeUpdatesModifyOtherKeys() {
        let harness = TerminalTestHarness(width: 80, height: 24)
        harness.screen.performBlock(joinedThreads: { terminal, mutableState, _ in
            guard let terminal else {
                XCTFail("Expected terminal")
                return
            }
            mutableState.applyTmuxPaneKeyMode("Ext 2")
            XCTAssertEqual((terminal.sendModifiers[4] as? NSNumber)?.intValue, 2)

            mutableState.applyTmuxPaneKeyMode("Kitty 5")
            XCTAssertEqual((terminal.sendModifiers[4] as? NSNumber)?.intValue, 2)

            mutableState.applyTmuxPaneKeyMode("")
            XCTAssertEqual((terminal.sendModifiers[4] as? NSNumber)?.intValue, 2)

            mutableState.applyTmuxPaneKeyMode(nil)
            XCTAssertEqual((terminal.sendModifiers[4] as? NSNumber)?.intValue, 2)

            mutableState.applyTmuxPaneKeyMode("VT10x")
            XCTAssertEqual((terminal.sendModifiers[4] as? NSNumber)?.intValue, 0)
        })
    }

    func testSetTmuxStateAppliesModesAndTabStopsOnLiveScreen() {
        let harness = TerminalTestHarness(width: 80, height: 24)
        let state: [AnyHashable: Any] = [
            kStateDictCursorX: 7,
            kStateDictCursorY: 3,
            kStateDictScrollRegionUpper: 1,
            kStateDictScrollRegionLower: 20,
            kStateDictTabstops: [NSNumber(value: 5), NSNumber(value: 12)],
            kStateDictInsertMode: 1,
            kStateDictKCursorMode: 1,
            kStateDictKKeypadMode: 1,
            kStateDictMouseButtonMode: 1,
            kStateDictMouseAnyMode: 1,
            kStateDictMouseSGRMode: 1,
            kStateDictMouseUTF8Mode: 1,
            kStateDictBracketedPasteMode: 1,
            kStateDictPaneKeyMode: "Ext 1",
        ]
        harness.screen.performBlock(joinedThreads: { terminal, mutableState, _ in
            guard let terminal else {
                XCTFail("Expected terminal")
                return
            }
            mutableState.setTmux(state)
            XCTAssertEqual(mutableState.currentGrid.cursorX, 7)
            XCTAssertEqual(mutableState.currentGrid.cursorY, 3)
            XCTAssertEqual(mutableState.currentGrid.scrollRegionRows.location, 1)
            XCTAssertEqual(mutableState.currentGrid.scrollRegionRows.length, 20)
            XCTAssertTrue(mutableState.tabStops.contains(NSNumber(value: 5)))
            XCTAssertTrue(mutableState.tabStops.contains(NSNumber(value: 12)))
            XCTAssertTrue(mutableState.tabStops.contains(NSNumber(value: 16)))
            XCTAssertTrue(terminal.insertMode)
            XCTAssertTrue(terminal.cursorMode)
            XCTAssertTrue(terminal.keypadMode)
            XCTAssertEqual(terminal.mouseMode, .MOUSE_REPORTING_BUTTON_MOTION)
            XCTAssertEqual(terminal.mouseFormat, .MOUSE_FORMAT_SGR)
            XCTAssertTrue(terminal.bracketedPasteMode)
            XCTAssertEqual((terminal.sendModifiers[4] as? NSNumber)?.intValue, 1)
        })
    }

    func testHarmonious256ColorsProduces240ColorsInSRGBAndP3() {
        let base8 = (0..<8).map { i in
            iTermLABColor(l: CGFloat(i) * 10.0, a: CGFloat(i) - 3.0, b: CGFloat(3 - i))
        }
        let bg = iTermLABColor(l: 5.0, a: 0.0, b: 0.0)
        let fg = iTermLABColor(l: 95.0, a: 0.0, b: 0.0)

        let srgbColors = VT100ScreenColorPaletteBuilder.harmonious256Colors(
            base8: base8,
            background: bg,
            foreground: fg,
            useP3: false
        )
        XCTAssertEqual(srgbColors.count, 240)
        XCTAssertEqual(srgbColors.first?.colorSpace, .sRGB)
        XCTAssertLessThan(srgbColors[216].redComponent, srgbColors[239].redComponent)

        let p3Colors = VT100ScreenColorPaletteBuilder.harmonious256Colors(
            base8: base8,
            background: bg,
            foreground: fg,
            useP3: true
        )
        XCTAssertEqual(p3Colors.count, 240)
        XCTAssertEqual(p3Colors.first?.colorSpace, .displayP3)
        XCTAssertLessThan(p3Colors[216].redComponent, p3Colors[239].redComponent)
    }

    func testAidRegistryPruneDropsDeadAndOrphanEntries() {
        let result = VT100ScreenAidRegistryPolicy.planPrune(
            openAidStack: ["a", "dead", "missing", "b"],
            markEntryAliveByAid: [
                "a": true,
                "dead": false,
                "b": true,
                "orphan": true,
            ]
        )
        XCTAssertEqual(result.survivingStack, ["a", "b"])
        XCTAssertEqual(result.keysToRemove, ["dead", "orphan"])
    }

    func testAidRegistryRebuildDropsMissingMarksAndPreservesOrder() {
        let markA = VT100ScreenMark()
        let markC = VT100ScreenMark()
        let result = VT100ScreenAidRegistryPolicy.planRebuild(
            openAidStack: ["a", "b", "c"],
            treeMarksByAid: ["a": markA, "c": markC]
        )
        XCTAssertEqual(result.survivingStack, ["a", "c"])
        XCTAssertTrue(result.rebuiltMap["a"] === markA)
        XCTAssertNil(result.rebuiltMap["b"])
        XCTAssertTrue(result.rebuiltMap["c"] === markC)
    }

    func testHighlightColorConversionAndClamping() {
        let fgOnly = VT100ScreenHighlightColor.screenCharColors(
            foreground: NSColor(calibratedRed: 1.5, green: -0.2, blue: 0.5, alpha: 1.0),
            background: nil
        )
        XCTAssertEqual(fgOnly.fg.foregroundColorMode, UInt32(ColorMode24bit.rawValue))
        XCTAssertEqual(fgOnly.fg.foregroundColor, 255)
        XCTAssertEqual(fgOnly.fg.fgGreen, 0)
        XCTAssertGreaterThan(fgOnly.fg.fgBlue, 0)
        XCTAssertEqual(fgOnly.bg.backgroundColorMode, 0)

        let bgOnly = VT100ScreenHighlightColor.screenCharColors(
            foreground: nil,
            background: NSColor(calibratedRed: 0.0, green: 1.0, blue: 0.0, alpha: 1.0)
        )
        XCTAssertEqual(bgOnly.fg.foregroundColorMode, 0)
        XCTAssertEqual(bgOnly.bg.backgroundColorMode, UInt32(ColorMode24bit.rawValue))
        XCTAssertEqual(bgOnly.bg.bgGreen, 255)
    }

    func testSSHEndBannerFormattingFixesDoublePeriod() {
        XCTAssertEqual(
            VT100ScreenSSHEndBanner.message(terminatingCount: 1, newLocation: nil),
            "ssh exited."
        )
        XCTAssertEqual(
            VT100ScreenSSHEndBanner.message(terminatingCount: 1, newLocation: "laptop"),
            "ssh exited — now at laptop."
        )
        XCTAssertEqual(
            VT100ScreenSSHEndBanner.message(terminatingCount: 2, newLocation: nil),
            "2 ssh sessions ended."
        )
        XCTAssertEqual(
            VT100ScreenSSHEndBanner.message(terminatingCount: 3, newLocation: "workstation"),
            "3 ssh sessions ended — now at workstation."
        )
        XCTAssertEqual(
            VT100ScreenSSHEndBanner.message(terminatingCount: 0, newLocation: nil),
            "ssh exited."
        )
    }

    // MARK: - Wave 12

    func testTabStopPolicyInitialStopsAndBounds() {
        let defaults = VT100ScreenTabStopPolicy.initialTabStops(defaultWidth: 8)
        XCTAssertEqual(Array(defaults.prefix(4)), [0, 8, 16, 24])
        XCTAssertEqual(defaults.last, 992)

        let clamped = VT100ScreenTabStopPolicy.initialTabStops(defaultWidth: 0, windowWidth: 5)
        XCTAssertEqual(clamped, [0, 1, 2, 3, 4])

        XCTAssertEqual(
            VT100ScreenTabStopPolicy.tabStopAfter(column: 3, gridWidth: 80, tabStops: [8, 16]),
            8
        )
        XCTAssertEqual(
            VT100ScreenTabStopPolicy.tabStopAfter(column: 20, gridWidth: 80, tabStops: [8, 16]),
            79
        )
        XCTAssertEqual(
            VT100ScreenTabStopPolicy.tabStopAfter(column: 0, gridWidth: 1, tabStops: []),
            0
        )
    }

    func testTabStopPolicyBackTab() {
        let stops: Set<Int> = [0, 4, 12, 20]
        let single = VT100ScreenTabStopPolicy.cursorXAfterBackTab(from: 18, count: 1, tabStops: stops)
        XCTAssertEqual(single.cursorX, 12)
        XCTAssertTrue(single.moved)

        let multi = VT100ScreenTabStopPolicy.cursorXAfterBackTab(from: 18, count: 2, tabStops: stops)
        XCTAssertEqual(multi.cursorX, 4)
        XCTAssertTrue(multi.moved)

        let clamped = VT100ScreenTabStopPolicy.cursorXAfterBackTab(from: 3, count: 5, tabStops: stops)
        XCTAssertEqual(clamped.cursorX, 0)
        XCTAssertTrue(clamped.moved)

        let atZero = VT100ScreenTabStopPolicy.cursorXAfterBackTab(from: 0, count: 1, tabStops: stops)
        XCTAssertEqual(atZero.cursorX, 0)
        XCTAssertFalse(atZero.moved)

        let nonPositive = VT100ScreenTabStopPolicy.cursorXAfterBackTab(from: 10, count: 0, tabStops: stops)
        XCTAssertEqual(nonPositive.cursorX, 10)
        XCTAssertFalse(nonPositive.moved)
    }

    func testComposerLayoutPolicyContentEndRow() {
        XCTAssertNil(VT100ScreenComposerLayoutPolicy.contentEndRowBeforeComposer(gridHeight: 24, desiredComposerRows: nil))
        XCTAssertNil(VT100ScreenComposerLayoutPolicy.contentEndRowBeforeComposer(gridHeight: 1, desiredComposerRows: 1))
        XCTAssertEqual(VT100ScreenComposerLayoutPolicy.contentEndRowBeforeComposer(gridHeight: 24, desiredComposerRows: 5), 19)
        XCTAssertEqual(VT100ScreenComposerLayoutPolicy.contentEndRowBeforeComposer(gridHeight: 24, desiredComposerRows: 0), 22)
        XCTAssertEqual(VT100ScreenComposerLayoutPolicy.contentEndRowBeforeComposer(gridHeight: 24, desiredComposerRows: 50), 1)
    }

    func testRestoredBannerPolicyPreferredCursorAndRendition() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let msg = VT100ScreenRestoredBannerPolicy.sessionRestoredMessage(
            date: Date(timeIntervalSince1970: 0),
            formatter: formatter
        )
        XCTAssertEqual(msg, "Session Contents Restored on 1970-01-01")

        XCTAssertNil(VT100ScreenRestoredBannerPolicy.updatedPreferredCursorY(currentPreferredY: -1, cursorDeltaY: 1, gridHeight: 24))
        XCTAssertNil(VT100ScreenRestoredBannerPolicy.updatedPreferredCursorY(currentPreferredY: 23, cursorDeltaY: 1, gridHeight: 24))
        XCTAssertEqual(VT100ScreenRestoredBannerPolicy.updatedPreferredCursorY(currentPreferredY: 5, cursorDeltaY: 2, gridHeight: 24), 7)
        XCTAssertEqual(VT100ScreenRestoredBannerPolicy.updatedPreferredCursorY(currentPreferredY: 1, cursorDeltaY: -5, gridHeight: 24), 0)
        XCTAssertEqual(VT100ScreenRestoredBannerPolicy.updatedPreferredCursorY(currentPreferredY: 20, cursorDeltaY: 10, gridHeight: 24), 23)

        var saved = VT100GraphicRendition()
        saved.hasDualModeFg = true
        saved.hasDualModeBg = true
        let updated = VT100ScreenRestoredBannerPolicy.systemMessageRendition(from: saved)
        XCTAssertEqual(updated.fgColorMode, ColorModeAlternate)
        XCTAssertEqual(updated.fgColorCode, Int32(ALTSEM_SYSTEM_MESSAGE))
        XCTAssertEqual(updated.bgColorMode, ColorModeAlternate)
        XCTAssertEqual(updated.bgColorCode, Int32(ALTSEM_SYSTEM_MESSAGE))
        XCTAssertFalse(updated.hasDualModeFg.boolValue)
        XCTAssertFalse(updated.hasDualModeBg.boolValue)
    }

    func testBigDownloadPolicyThresholdCrossing() {
        XCTAssertFalse(VT100ScreenBigDownloadPolicy.crossesConfirmationThreshold(sizeBefore: 10, sizeAfter: 99, threshold: 100))
        XCTAssertTrue(VT100ScreenBigDownloadPolicy.crossesConfirmationThreshold(sizeBefore: 99, sizeAfter: 100, threshold: 100))
        XCTAssertFalse(VT100ScreenBigDownloadPolicy.crossesConfirmationThreshold(sizeBefore: 100, sizeAfter: 150, threshold: 100))
    }

    func testTokenDiscardPolicyPrecedence() {
        XCTAssertTrue(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: true, terminalEnabled: true, highPriority: true, isTmuxGateway: true,
            hasMuteCoprocess: false, suppressAllOutput: false, isSSHMeta: true
        ))
        XCTAssertTrue(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: false, terminalEnabled: false, highPriority: true, isTmuxGateway: true,
            hasMuteCoprocess: false, suppressAllOutput: false, isSSHMeta: true
        ))
        XCTAssertTrue(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: false, terminalEnabled: true, highPriority: false, isTmuxGateway: false,
            hasMuteCoprocess: true, suppressAllOutput: false, isSSHMeta: false
        ))
        XCTAssertFalse(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: false, terminalEnabled: true, highPriority: false, isTmuxGateway: false,
            hasMuteCoprocess: true, suppressAllOutput: false, isSSHMeta: true
        ))
        XCTAssertFalse(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: false, terminalEnabled: true, highPriority: true, isTmuxGateway: false,
            hasMuteCoprocess: true, suppressAllOutput: false, isSSHMeta: false
        ))
        XCTAssertFalse(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: false, terminalEnabled: true, highPriority: false, isTmuxGateway: true,
            hasMuteCoprocess: true, suppressAllOutput: false, isSSHMeta: false
        ))
        XCTAssertTrue(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: false, terminalEnabled: true, highPriority: false, isTmuxGateway: false,
            hasMuteCoprocess: false, suppressAllOutput: true, isSSHMeta: false
        ))
        XCTAssertFalse(VT100ScreenTokenDiscardPolicy.shouldDiscardToken(
            exited: false, terminalEnabled: true, highPriority: false, isTmuxGateway: false,
            hasMuteCoprocess: false, suppressAllOutput: false, isSSHMeta: false
        ))
    }

    func testTabStopsAndBackTabOnLiveScreen() {
        let harness = TerminalTestHarness(width: 80, height: 24)
        harness.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.tabStops.removeAllObjects()
            mutableState.currentGrid.cursorX = 5
            mutableState.setTabStopAtCursor()
            XCTAssertTrue(mutableState.haveTabStop(at: 5))

            mutableState.currentGrid.cursorX = 12
            mutableState.backTab(1)
            XCTAssertEqual(mutableState.currentGrid.cursorX, 5)

            mutableState.removeTabStopAtCursor()
            XCTAssertFalse(mutableState.haveTabStop(at: 5))

            mutableState.appendBannerMessage("Restored")
        })
        harness.sync()
        XCTAssertTrue(harness.screen.compactLineDumpWithHistory().contains("Restored"))
    }

    // MARK: - Wave 20: Host Resolution, OSC 7 & State Restoration

    func testHostResolutionParseUserAndHostHandlesUPNControlCharsAndEmptyHost() {
        let upn = VT100ScreenHostResolutionPolicy.parseUserAndHost(from: "alice@corp.com@host.example")
        XCTAssertEqual(upn, .init(user: "alice@corp.com", host: "host.example"))

        let withControl = VT100ScreenHostResolutionPolicy.parseUserAndHost(from: "bo\u{07}b@ex\u{1b}ample.com")
        XCTAssertEqual(withControl, .init(user: "bob", host: "example.com"))

        let emptyHost = VT100ScreenHostResolutionPolicy.parseUserAndHost(from: "alice@")
        XCTAssertEqual(emptyHost, .init(user: "alice", host: nil))

        let hostOnly = VT100ScreenHostResolutionPolicy.parseUserAndHost(from: "box.local")
        XCTAssertEqual(hostOnly, .init(user: nil, host: "box.local"))
    }

    func testHostResolutionLocalityPrecedenceAndLocalHostnameRemembering() {
        let sshOverrides = VT100ScreenHostResolutionPolicy.resolveHost(
            host: "localhost",
            user: "u",
            viaSSHIntegration: true,
            machineLocality: .localhost,
            lastHost: "prev",
            lastUser: "pu",
            lastLocality: .localhost,
            lastLocalityVerified: true,
            isThisMachine: { _ in true }
        )
        XCTAssertEqual(sshOverrides.locality, .remote)
        XCTAssertTrue(sshOverrides.localityVerified)
        XCTAssertNil(sshOverrides.rememberVerifiedLocalHostname)
        XCTAssertNil(sshOverrides.rememberLocalHostname)

        let verifiedLocal = VT100ScreenHostResolutionPolicy.resolveHost(
            host: "vpn.box",
            user: nil,
            viaSSHIntegration: false,
            machineLocality: .localhost,
            lastHost: "prev",
            lastUser: "pu",
            lastLocality: .remote,
            lastLocalityVerified: false,
            isThisMachine: { _ in false }
        )
        XCTAssertEqual(verifiedLocal.user, "pu")
        XCTAssertEqual(verifiedLocal.locality, .localhost)
        XCTAssertTrue(verifiedLocal.localityVerified)
        XCTAssertEqual(verifiedLocal.rememberVerifiedLocalHostname, "vpn.box")

        let backfilledHost = VT100ScreenHostResolutionPolicy.resolveHost(
            host: nil,
            user: "alice",
            viaSSHIntegration: false,
            machineLocality: .unknown,
            lastHost: "prev.local",
            lastUser: "bob",
            lastLocality: .remote,
            lastLocalityVerified: true,
            isThisMachine: { _ in true }
        )
        XCTAssertEqual(backfilledHost.host, "prev.local")
        XCTAssertEqual(backfilledHost.locality, .remote)
        XCTAssertTrue(backfilledHost.localityVerified)
        XCTAssertNil(backfilledHost.rememberLocalHostname)

        let matchedLocal = VT100ScreenHostResolutionPolicy.resolveHost(
            host: "my-mac.local",
            user: "me",
            viaSSHIntegration: false,
            machineLocality: .unknown,
            lastHost: nil,
            lastUser: nil,
            lastLocality: .unknown,
            lastLocalityVerified: false,
            isThisMachine: { $0 == "my-mac.local" }
        )
        XCTAssertEqual(matchedLocal.locality, .localhost)
        XCTAssertFalse(matchedLocal.localityVerified)
        XCTAssertEqual(matchedLocal.rememberLocalHostname, "my-mac.local")
    }

    func testOSC7Latin1FallbackPathAndMachineIDExtraction() {
        XCTAssertEqual(
            VT100ScreenOSC7Policy.latin1String(fromPercentEncodedPath: "/tmp/caf%E9"),
            "/tmp/caf\u{00E9}"
        )
        let latin1Components = URLComponents(string: "file://host/tmp/caf%E9?machineID=1:abc")!
        XCTAssertEqual(VT100ScreenOSC7Policy.path(from: latin1Components), "/tmp/caf\u{00E9}")
        XCTAssertEqual(VT100ScreenOSC7Policy.machineID(from: latin1Components), "1:abc")

        let bareTokenComponents = URLComponents(string: "file://host/tmp?machineID")!
        XCTAssertEqual(VT100ScreenOSC7Policy.machineID(from: bareTokenComponents), "")

        let noTokenComponents = URLComponents(string: "file://host/tmp/dir")!
        XCTAssertNil(VT100ScreenOSC7Policy.machineID(from: noTokenComponents))
    }

    func testOSC7NormalizationSameHostDifferentHostAndVerifiedEmptyAuthority() {
        let sameHost = VT100ScreenOSC7Policy.normalize(
            host: "BOX.local",
            user: "",
            machineLocality: .unknown,
            lastHostName: "box.local"
        )
        XCTAssertEqual(sameHost, .init(host: "BOX.local", user: nil))

        let differentHost = VT100ScreenOSC7Policy.normalize(
            host: "remote.example",
            user: nil,
            machineLocality: .unknown,
            lastHostName: "box.local"
        )
        XCTAssertEqual(differentHost, .init(host: "remote.example", user: ""))

        let verifiedEmptyAuthority = VT100ScreenOSC7Policy.normalize(
            host: "",
            user: nil,
            machineLocality: .localhost,
            lastHostName: "box.local"
        )
        XCTAssertEqual(verifiedEmptyAuthority, .init(host: nil, user: nil))
    }

    func testOSC7TokenlessWindowSuppressionAndShouldSetHost() {
        XCTAssertTrue(VT100ScreenOSC7Policy.shouldIgnoreTokenlessReport(
            machineLocality: .unknown, fromShellIntegration: false, verifiedWindowOpen: true
        ))
        XCTAssertFalse(VT100ScreenOSC7Policy.shouldIgnoreTokenlessReport(
            machineLocality: .unknown, fromShellIntegration: true, verifiedWindowOpen: true
        ))
        XCTAssertFalse(VT100ScreenOSC7Policy.shouldIgnoreTokenlessReport(
            machineLocality: .localhost, fromShellIntegration: false, verifiedWindowOpen: true
        ))
        XCTAssertFalse(VT100ScreenOSC7Policy.shouldIgnoreTokenlessReport(
            machineLocality: .unknown, fromShellIntegration: false, verifiedWindowOpen: false
        ))

        XCTAssertFalse(VT100ScreenOSC7Policy.shouldSetHost(host: "", user: nil, machineLocality: .unknown))
        XCTAssertTrue(VT100ScreenOSC7Policy.shouldSetHost(host: "h", user: nil, machineLocality: .unknown))
        XCTAssertTrue(VT100ScreenOSC7Policy.shouldSetHost(host: "", user: "", machineLocality: .unknown))
        XCTAssertTrue(VT100ScreenOSC7Policy.shouldSetHost(host: nil, user: nil, machineLocality: .remote))
    }

    func testStateRestorationPolicyGridKeyFallbackBannerSelectionAndAidSanitization() {
        XCTAssertFalse(VT100ScreenStateRestorationPolicy.hasValidGridPayload(in: [:]))
        XCTAssertTrue(VT100ScreenStateRestorationPolicy.hasValidGridPayload(in: ["PrimaryGrid": [:]]))
        XCTAssertTrue(VT100ScreenStateRestorationPolicy.hasValidGridPayload(in: ["PrimaryGridV2": [:]]))

        XCTAssertEqual(VT100ScreenStateRestorationPolicy.primaryGridKey(in: ["PrimaryGridV2": [:] ]), "PrimaryGridV2")
        XCTAssertEqual(VT100ScreenStateRestorationPolicy.primaryGridKey(in: ["PrimaryGrid": [:] ]), "PrimaryGrid")
        XCTAssertEqual(VT100ScreenStateRestorationPolicy.altGridKey(in: ["AltGridV2": [:] ]), "AltGridV2")
        XCTAssertEqual(VT100ScreenStateRestorationPolicy.altGridKey(in: ["AltGrid": [:] ]), "AltGrid")

        XCTAssertTrue(VT100ScreenStateRestorationPolicy.shouldSelectPrimaryGridAfterRestore(wasOnPrimary: true, includeRestorationBanner: false))
        XCTAssertTrue(VT100ScreenStateRestorationPolicy.shouldSelectPrimaryGridAfterRestore(wasOnPrimary: false, includeRestorationBanner: true))
        XCTAssertFalse(VT100ScreenStateRestorationPolicy.shouldSelectPrimaryGridAfterRestore(wasOnPrimary: false, includeRestorationBanner: false))

        XCTAssertEqual(VT100ScreenStateRestorationPolicy.sanitizedOpenAidStack(from: ["a", 42, "b"]), ["a", "b"])
        XCTAssertEqual(VT100ScreenStateRestorationPolicy.sanitizedOpenAidStack(from: "invalid"), [])
    }

    func testBufferClearPolicyPreservedCommandStartClampedLineAndDeadLocation() {
        let inactive = VT100ScreenBufferClearPolicy.preservedCommandStartAfterClear(
            commandStartCoord: VT100GridAbsCoordMake(-1, 5),
            currentPromptRange: VT100GridAbsCoordRangeMake(0, 10, 4, 10)
        )
        XCTAssertEqual(inactive.x, -1)
        XCTAssertEqual(inactive.y, -1)

        let multiLine = VT100ScreenBufferClearPolicy.preservedCommandStartAfterClear(
            commandStartCoord: VT100GridAbsCoordMake(3, 12),
            currentPromptRange: VT100GridAbsCoordRangeMake(0, 10, 3, 12)
        )
        XCTAssertEqual(multiLine.x, 3)
        XCTAssertEqual(multiLine.y, 2)

        XCTAssertEqual(VT100ScreenBufferClearPolicy.clampedClearFromAbsoluteLine(5, cumulativeOverflow: 10), 10)
        XCTAssertEqual(VT100ScreenBufferClearPolicy.clampedClearFromAbsoluteLine(15, cumulativeOverflow: 10), 15)
        XCTAssertEqual(VT100ScreenBufferClearPolicy.lastDeadIntervalLocation(cumulativeOverflow: 10, width: 80), 810)
    }

    func testPromptAndCommandPolicyPreviewOutputStartPushTypeShortCircuitAndTriggerScroll() {
        XCTAssertEqual(VT100ScreenPromptAndCommandPolicy.firstLinePreview(of: "echo hi\necho bye"), "echo hi")
        XCTAssertEqual(VT100ScreenPromptAndCommandPolicy.firstLinePreview(of: "ls"), "ls")

        let wrapped = VT100ScreenPromptAndCommandPolicy.normalizedOutputStart(
            cursor: VT100GridCoordMake(4, 2), scrollbackLines: 10, cumulativeOverflow: 5
        )
        XCTAssertEqual(wrapped.x, 0)
        XCTAssertEqual(wrapped.y, 18)

        let colZero = VT100ScreenPromptAndCommandPolicy.normalizedOutputStart(
            cursor: VT100GridCoordMake(0, 2), scrollbackLines: 10, cumulativeOverflow: 5
        )
        XCTAssertEqual(colZero.x, 0)
        XCTAssertEqual(colZero.y, 17)

        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldUsePausedSideEffectForCommandEnd(secureEventInputEnabled: true, autoComposerEnabled: false))
        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldUsePausedSideEffectForCommandEnd(secureEventInputEnabled: false, autoComposerEnabled: true))
        XCTAssertFalse(VT100ScreenPromptAndCommandPolicy.shouldUsePausedSideEffectForCommandEnd(secureEventInputEnabled: false, autoComposerEnabled: false))

        XCTAssertEqual(VT100ScreenPromptAndCommandPolicy.workingDirectoryPushType(pushed: false, hasToken: true), .pull)
        XCTAssertEqual(VT100ScreenPromptAndCommandPolicy.workingDirectoryPushType(pushed: true, hasToken: true), .weakPush)
        XCTAssertEqual(VT100ScreenPromptAndCommandPolicy.workingDirectoryPushType(pushed: true, hasToken: false), .strongPush)

        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldShortCircuitPromptStart(
            didAnything: false, detectedByTrigger: false,
            currentPromptStart: VT100GridAbsCoordMake(0, 10), newCoord: VT100GridAbsCoordMake(0, 10)
        ))
        XCTAssertFalse(VT100ScreenPromptAndCommandPolicy.shouldShortCircuitPromptStart(
            didAnything: true, detectedByTrigger: false,
            currentPromptStart: VT100GridAbsCoordMake(0, 10), newCoord: VT100GridAbsCoordMake(0, 10)
        ))

        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldScrollWholeScreenForTriggerPrompt(
            rangeStartY: 34, numberOfLines: 25, cumulativeOverflow: 10
        ))
        XCTAssertFalse(VT100ScreenPromptAndCommandPolicy.shouldScrollWholeScreenForTriggerPrompt(
            rangeStartY: 33, numberOfLines: 25, cumulativeOverflow: 10
        ))
    }

    func testPromptAidBookkeepingHandlesReuseDropCollisionAndAncestorSnapshot() {
        let reuse = VT100ScreenPromptAndCommandPolicy.promptAidBookkeeping(
            previousAid: "old", newAid: "new", newAidAlreadyInRegistry: false, openAidStack: ["root", "old"]
        )
        XCTAssertEqual(reuse, .init(aidToDropFromReuse: "old", shouldRemoveCollisionFromStack: false, parentAid: "root", ancestorAids: ["root"]))

        let collision = VT100ScreenPromptAndCommandPolicy.promptAidBookkeeping(
            previousAid: nil, newAid: "dup", newAidAlreadyInRegistry: true, openAidStack: ["root", "dup", "child"]
        )
        XCTAssertEqual(collision, .init(aidToDropFromReuse: nil, shouldRemoveCollisionFromStack: true, parentAid: "child", ancestorAids: ["root", "child"]))

        let cleared = VT100ScreenPromptAndCommandPolicy.promptAidBookkeeping(
            previousAid: "old", newAid: nil, newAidAlreadyInRegistry: false, openAidStack: ["old"]
        )
        XCTAssertEqual(cleared, .init(aidToDropFromReuse: "old", shouldRemoveCollisionFromStack: false, parentAid: nil, ancestorAids: nil))
    }

    func testWave28BufferClearComposerSpannerAndBellPolicies() {
        let shifted = VT100ScreenBufferClearPolicy.shiftedAbsCoordRangeAfterScrollbackClear(
            VT100GridAbsCoordRangeMake(4, 15, 20, 18),
            historyLines: 10
        )
        XCTAssertEqual(shifted.start.x, 4)
        XCTAssertEqual(shifted.start.y, 5)
        XCTAssertEqual(shifted.end.x, 20)
        XCTAssertEqual(shifted.end.y, 8)

        let partialClamp = VT100ScreenBufferClearPolicy.shiftedAbsCoordRangeAfterScrollbackClear(
            VT100GridAbsCoordRangeMake(4, 5, 12, 12),
            historyLines: 10
        )
        XCTAssertEqual(partialClamp.start.x, 0)
        XCTAssertEqual(partialClamp.start.y, 0)
        XCTAssertEqual(partialClamp.end.x, 12)
        XCTAssertEqual(partialClamp.end.y, 2)

        let fullClamp = VT100ScreenBufferClearPolicy.shiftedAbsCoordRangeAfterScrollbackClear(
            VT100GridAbsCoordRangeMake(4, 2, 12, 8),
            historyLines: 10
        )
        XCTAssertEqual(fullClamp.start.x, 0)
        XCTAssertEqual(fullClamp.start.y, 0)
        XCTAssertEqual(fullClamp.end.x, 0)
        XCTAssertEqual(fullClamp.end.y, 0)

        XCTAssertEqual(
            VT100ScreenBufferClearPolicy.cursorYAfterRemoveLastLine(cursorX: 0, cursorY: 5, linesAppended: 6, linesToPop: 4),
            3
        )
        XCTAssertEqual(
            VT100ScreenBufferClearPolicy.cursorYAfterRemoveLastLine(cursorX: 3, cursorY: 5, linesAppended: 6, linesToPop: 4),
            4
        )
        XCTAssertEqual(
            VT100ScreenBufferClearPolicy.cursorYAfterRemoveLastLine(cursorX: 0, cursorY: 1, linesAppended: 6, linesToPop: 2),
            0
        )
        XCTAssertEqual(
            VT100ScreenBufferClearPolicy.cursorYAfterRemoveLastLine(cursorX: 0, cursorY: 5, linesAppended: 4, linesToPop: 6),
            5
        )

        XCTAssertNil(VT100ScreenBufferClearPolicy.scrollCountForComposerClear(markEndAbsY: 100, scrollbackLines: 40, totalScrollbackOverflow: 60))
        XCTAssertEqual(VT100ScreenBufferClearPolicy.scrollCountForComposerClear(markEndAbsY: 105, scrollbackLines: 40, totalScrollbackOverflow: 60), 4)

        XCTAssertNil(VT100ScreenBufferClearPolicy.truncatedSpannerLength(noteLocation: 500, screenIntervalLocation: 500))
        XCTAssertNil(VT100ScreenBufferClearPolicy.truncatedSpannerLength(noteLocation: 501, screenIntervalLocation: 500))
        XCTAssertEqual(VT100ScreenBufferClearPolicy.truncatedSpannerLength(noteLocation: 420, screenIntervalLocation: 500), 79)

        XCTAssertTrue(VT100ScreenBufferClearPolicy.shouldQuellBell(now: 10.125, lastBell: 10.0, rateLimit: 0.25))
        XCTAssertFalse(VT100ScreenBufferClearPolicy.shouldQuellBell(now: 10.25, lastBell: 10.0, rateLimit: 0.25))
        XCTAssertFalse(VT100ScreenBufferClearPolicy.shouldQuellBell(now: 10.5, lastBell: 10.0, rateLimit: 0.25))
    }

    func testWave28MarkRangeHostPushPromptCaptureAndPathSniffPolicies() {
        XCTAssertNil(VT100ScreenPromptAndCommandPolicy.markAbsCoordRange(
            line: 9, column: -1, singleLine: false, width: 80, height: 24,
            cumulativeOverflow: 10, numberOfLines: 40, numberOfScrollbackLines: 20, gridLinesUsed: 20
        ))
        XCTAssertNil(VT100ScreenPromptAndCommandPolicy.markAbsCoordRange(
            line: 51, column: -1, singleLine: false, width: 80, height: 24,
            cumulativeOverflow: 10, numberOfLines: 40, numberOfScrollbackLines: 20, gridLinesUsed: 20
        ))

        let single = VT100ScreenPromptAndCommandPolicy.markAbsCoordRange(
            line: 15, column: 5, singleLine: true, width: 80, height: 24,
            cumulativeOverflow: 10, numberOfLines: 40, numberOfScrollbackLines: 20, gridLinesUsed: 20
        )
        XCTAssertEqual(single?.start.x, 0)
        XCTAssertEqual(single?.start.y, 15)
        XCTAssertEqual(single?.end.x, 80)
        XCTAssertEqual(single?.end.y, 15)

        let fullScreen = VT100ScreenPromptAndCommandPolicy.markAbsCoordRange(
            line: 12, column: -1, singleLine: false, width: 80, height: 10,
            cumulativeOverflow: 10, numberOfLines: 40, numberOfScrollbackLines: 20, gridLinesUsed: 20
        )
        XCTAssertEqual(fullScreen?.start.x, 0)
        XCTAssertEqual(fullScreen?.start.y, 12)
        XCTAssertEqual(fullScreen?.end.x, 80)
        XCTAssertEqual(fullScreen?.end.y, 21)

        let singleCellClamped = VT100ScreenPromptAndCommandPolicy.markAbsCoordRange(
            line: 40, column: 7, singleLine: false, width: 80, height: 24,
            cumulativeOverflow: 10, numberOfLines: 40, numberOfScrollbackLines: 20, gridLinesUsed: 20
        )
        XCTAssertEqual(singleCellClamped?.start.x, 7)
        XCTAssertEqual(singleCellClamped?.start.y, 40)
        XCTAssertEqual(singleCellClamped?.end.x, 8)
        XCTAssertEqual(singleCellClamped?.end.y, 49)

        XCTAssertFalse(VT100ScreenPromptAndCommandPolicy.shouldPushHostChange(
            hostChangedInTree: false, lastPushedHostname: "host", newHostname: "host",
            lastPushedLocality: .localhost, newLocality: .localhost,
            lastPushedLocalityVerified: true, newLocalityVerified: true
        ))
        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldPushHostChange(
            hostChangedInTree: true, lastPushedHostname: "host", newHostname: "host",
            lastPushedLocality: .localhost, newLocality: .localhost,
            lastPushedLocalityVerified: true, newLocalityVerified: true
        ))
        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldPushHostChange(
            hostChangedInTree: false, lastPushedHostname: nil, newHostname: "host",
            lastPushedLocality: .localhost, newLocality: .localhost,
            lastPushedLocalityVerified: true, newLocalityVerified: true
        ))
        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldPushHostChange(
            hostChangedInTree: false, lastPushedHostname: "old", newHostname: "host",
            lastPushedLocality: .localhost, newLocality: .localhost,
            lastPushedLocalityVerified: true, newLocalityVerified: true
        ))
        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldPushHostChange(
            hostChangedInTree: false, lastPushedHostname: "host", newHostname: "host",
            lastPushedLocality: .localhost, newLocality: .remote,
            lastPushedLocalityVerified: true, newLocalityVerified: true
        ))
        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldPushHostChange(
            hostChangedInTree: false, lastPushedHostname: "host", newHostname: "host",
            lastPushedLocality: .localhost, newLocality: .localhost,
            lastPushedLocalityVerified: false, newLocalityVerified: true
        ))

        let shortPrompt = VT100ScreenPromptAndCommandPolicy.promptCaptureRange(
            for: VT100GridAbsCoordRangeMake(2, 10, 5, 13)
        )
        XCTAssertEqual(shortPrompt.start.x, 2)
        XCTAssertEqual(shortPrompt.start.y, 10)
        XCTAssertEqual(shortPrompt.end.x, 5)
        XCTAssertEqual(shortPrompt.end.y, 13)

        let longPromptEndNonZero = VT100ScreenPromptAndCommandPolicy.promptCaptureRange(
            for: VT100GridAbsCoordRangeMake(2, 10, 5, 20)
        )
        XCTAssertEqual(longPromptEndNonZero.start.x, 0)
        XCTAssertEqual(longPromptEndNonZero.start.y, 17)
        XCTAssertEqual(longPromptEndNonZero.end.x, 5)
        XCTAssertEqual(longPromptEndNonZero.end.y, 20)

        let longPromptEndZero = VT100ScreenPromptAndCommandPolicy.promptCaptureRange(
            for: VT100GridAbsCoordRangeMake(2, 10, 0, 20)
        )
        XCTAssertEqual(longPromptEndZero.start.x, 0)
        XCTAssertEqual(longPromptEndZero.start.y, 16)
        XCTAssertEqual(longPromptEndZero.end.x, 0)
        XCTAssertEqual(longPromptEndZero.end.y, 20)

        XCTAssertTrue(VT100ScreenPromptAndCommandPolicy.shouldSniffPaths(in: VT100GridCoordRangeMake(0, 10, 10, 15)))
        XCTAssertFalse(VT100ScreenPromptAndCommandPolicy.shouldSniffPaths(in: VT100GridCoordRangeMake(0, 10, 10, 16)))
    }

    func testWave33FoldAndIntervalTreePolicies() {
        let singleLine = VT100ScreenFoldAndIntervalTreePolicy.composerCommandLayout(
            command: "echo hi  \n",
            startingAt: VT100GridAbsCoordMake(75, 10),
            cellLength: 10,
            width: 80
        )
        XCTAssertEqual(singleLine.firstLine, "echo hi")
        XCTAssertEqual(singleLine.fullCommand, "echo hi")
        XCTAssertEqual(singleLine.commandRange.start.x, 75)
        XCTAssertEqual(singleLine.commandRange.start.y, 10)
        XCTAssertEqual(singleLine.commandRange.end.x, 5)
        XCTAssertEqual(singleLine.commandRange.end.y, 11)
        XCTAssertEqual(singleLine.outputStart.x, 0)
        XCTAssertEqual(singleLine.outputStart.y, 12)

        let multiLine = VT100ScreenFoldAndIntervalTreePolicy.composerCommandLayout(
            command: "ls -la\npwd\n  ",
            startingAt: VT100GridAbsCoordMake(2, 4),
            cellLength: 10,
            width: 80
        )
        XCTAssertEqual(multiLine.firstLine, "ls -la")
        XCTAssertEqual(multiLine.fullCommand, "ls -la\npwd")
        XCTAssertEqual(multiLine.commandRange.end.x, 12)
        XCTAssertEqual(multiLine.commandRange.end.y, 4)
        XCTAssertEqual(multiLine.outputStart.y, 5)

        let inferAtCol0 = VT100ScreenFoldAndIntervalTreePolicy.inferredEndOfCommandCoord(
            cursor: VT100GridCoordMake(0, 5),
            scrollbackLines: 20,
            cumulativeOverflow: 100
        )
        XCTAssertEqual(inferAtCol0.x, 0)
        XCTAssertEqual(inferAtCol0.y, 125)

        let inferPastCol0 = VT100ScreenFoldAndIntervalTreePolicy.inferredEndOfCommandCoord(
            cursor: VT100GridCoordMake(3, 5),
            scrollbackLines: 20,
            cumulativeOverflow: 100
        )
        XCTAssertEqual(inferPastCol0.x, 0)
        XCTAssertEqual(inferPastCol0.y, 126)

        XCTAssertEqual(VT100ScreenFoldAndIntervalTreePolicy.fakePromptDetectedAbsLineAfterInfer(commandDidEnd: true), -2)
        XCTAssertEqual(VT100ScreenFoldAndIntervalTreePolicy.fakePromptDetectedAbsLineAfterInfer(commandDidEnd: false), -1)

        XCTAssertTrue(VT100ScreenFoldAndIntervalTreePolicy.shouldEraseMarkCacheUpToRange(
            coordRangeToSaveStartX: -1,
            absCoordRangeToClear: VT100GridAbsCoordRangeMake(0, 0, 10, 5)
        ))
        XCTAssertFalse(VT100ScreenFoldAndIntervalTreePolicy.shouldEraseMarkCacheUpToRange(
            coordRangeToSaveStartX: 0,
            absCoordRangeToClear: VT100GridAbsCoordRangeMake(0, 0, 10, 5)
        ))
        XCTAssertFalse(VT100ScreenFoldAndIntervalTreePolicy.shouldEraseMarkCacheUpToRange(
            coordRangeToSaveStartX: -1,
            absCoordRangeToClear: VT100GridAbsCoordRangeMake(1, 0, 10, 5)
        ))
        XCTAssertFalse(VT100ScreenFoldAndIntervalTreePolicy.shouldEraseMarkCacheUpToRange(
            coordRangeToSaveStartX: -1,
            absCoordRangeToClear: VT100GridAbsCoordRangeMake(0, 1, 10, 5)
        ))

        XCTAssertNil(VT100ScreenFoldAndIntervalTreePolicy.unfoldClampedRange(
            markRange: VT100GridAbsCoordRangeMake(0, 2, 10, 4),
            totalScrollbackOverflow: 5
        ))
        let clampedUnfold = VT100ScreenFoldAndIntervalTreePolicy.unfoldClampedRange(
            markRange: VT100GridAbsCoordRangeMake(0, 3, 10, 8),
            totalScrollbackOverflow: 5
        )
        XCTAssertEqual(clampedUnfold?.start.y, 5)
        XCTAssertEqual(clampedUnfold?.end.y, 8)
        let fullUnfold = VT100ScreenFoldAndIntervalTreePolicy.unfoldClampedRange(
            markRange: VT100GridAbsCoordRangeMake(2, 10, 10, 12),
            totalScrollbackOverflow: 5
        )
        XCTAssertEqual(fullUnfold?.start.y, 10)
        XCTAssertEqual(fullUnfold?.end.y, 12)

        XCTAssertNil(VT100ScreenFoldAndIntervalTreePolicy.resizedMarkRanges(
            originalRange: VT100GridAbsCoordRangeMake(0, 1, 10, 4),
            newHeight: 6,
            totalScrollbackOverflow: 5
        ))
        let partialResize = VT100ScreenFoldAndIntervalTreePolicy.resizedMarkRanges(
            originalRange: VT100GridAbsCoordRangeMake(0, 3, 10, 7),
            newHeight: 10,
            totalScrollbackOverflow: 5
        )
        XCTAssertEqual(partialResize?.replaceRange.start.y, 5)
        XCTAssertEqual(partialResize?.replaceRange.end.y, 7)
        XCTAssertEqual(partialResize?.replacementIntervalRange.start.y, 5)
        XCTAssertEqual(partialResize?.replacementIntervalRange.end.y, 12)
        let shrinkResize = VT100ScreenFoldAndIntervalTreePolicy.resizedMarkRanges(
            originalRange: VT100GridAbsCoordRangeMake(0, 10, 10, 18),
            newHeight: 3,
            totalScrollbackOverflow: 5
        )
        XCTAssertEqual(shrinkResize?.replaceRange.start.y, 10)
        XCTAssertEqual(shrinkResize?.replaceRange.end.y, 18)
        XCTAssertEqual(shrinkResize?.replacementIntervalRange.start.y, 10)
        XCTAssertEqual(shrinkResize?.replacementIntervalRange.end.y, 12)

        let blockRange = VT100ScreenFoldAndIntervalTreePolicy.blockMarkAbsCoordRange(
            relativeLocation: 2,
            relativeMax: 6,
            baseAbsLine: 40,
            width: 80
        )
        XCTAssertEqual(blockRange.start.x, 0)
        XCTAssertEqual(blockRange.start.y, 42)
        XCTAssertEqual(blockRange.end.x, 79)
        XCTAssertEqual(blockRange.end.y, 45)

        XCTAssertEqual(VT100ScreenFoldAndIntervalTreePolicy.bottommostFoldAbsLine(foldStartLines: []), -1)
        XCTAssertEqual(VT100ScreenFoldAndIntervalTreePolicy.bottommostFoldAbsLine(foldStartLines: [3, 42, 17, 42]), 42)
    }
}
