//
//  TerminalWindowRestorationCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 3) to isolate restorable state
//  encoding/decoding policy, cached arrangement state, and class-level
//  arrangement transformation helpers.
//

import AppKit

@MainActor
@objc final class TerminalWindowRestorationCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    private var lastArrangement: [AnyHashable: Any]?

    // After dealloc starts, the restorable state should not be updated
    // because the window's state is a shambles.
    @objc var doNotSetRestorableState: Bool = false

    private var restorableStateInvalid: Bool = false

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    @objc func invalidate() {
        doNotSetRestorableState = true
        lastArrangement = nil
    }

    // MARK: - Pure Policy Helpers

    static func windowRestorationEnabled(
        isHotKeyWindow: Bool,
        openArrangementAtStartup: Bool,
        openNoWindowsAtStartup: Bool
    ) -> Bool {
        if isHotKeyWindow {
            return true
        }
        return !(openArrangementAtStartup || openNoWindowsAtStartup)
    }

    static func shouldSaveRestorableState(
        doNotSetRestorableState: Bool,
        windowRestorationEnabled: Bool,
        legacy: Bool,
        isHotKeyWindow: Bool,
        allTabsAreTmuxTabs: Bool
    ) -> Bool {
        if doNotSetRestorableState || !windowRestorationEnabled {
            return false
        }
        if legacy && isHotKeyWindow {
            return false
        }
        if allTabsAreTmuxTabs {
            return false
        }
        return true
    }

    @objc(expurgatedInitialProfile:)
    static func expurgatedInitialProfile(_ profile: [AnyHashable: Any]?) -> [AnyHashable: Any] {
        let source = profile ?? [:]
        let keys: [AnyHashable] = [
            KEY_CUSTOM_WINDOW_TITLE,
            KEY_USE_CUSTOM_WINDOW_TITLE,
            KEY_DISABLE_AUTO_FRAME
        ]
        var result: [AnyHashable: Any] = [:]
        for key in keys {
            if let value = source[key] {
                result[key] = value
            }
        }
        return result
    }

    // MARK: - Class-Level Arrangement Transforms

    @objc(registerSessionsInArrangement:)
    static func registerSessions(inArrangement arrangement: [AnyHashable: Any]) {
        for tabArrangement in arrangement[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? [] {
            PTYTab.registerSessions(in: tabArrangement)
        }
    }

    @objc(arrangement:passesTest:)
    static func arrangement(
        _ arrangement: [AnyHashable: Any],
        passesTest closure: ([AnyHashable: Any]) -> Bool
    ) -> Bool {
        for tabArrangement in arrangement[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? [] {
            if PTYTab.arrangement(tabArrangement, passesTest: closure) {
                return true
            }
        }
        return false
    }

    @objc(modifiedArrangement:mutator:)
    static func modifiedArrangement(
        _ arrangement: [AnyHashable: Any],
        mutator: @escaping ([AnyHashable: Any]) -> [AnyHashable: Any]
    ) -> [AnyHashable: Any] {
        var mutableArrangement = arrangement
        let tabs = (arrangement[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? []).map {
            PTYTab.modifiedArrangement($0, mutator: mutator)
        }
        mutableArrangement[TERMINAL_ARRANGEMENT_TABS] = tabs
        return mutableArrangement
    }

    @objc(repairedArrangement:replacingProfileWithGUID:withProfile:)
    static func repairedArrangement(
        _ arrangement: [AnyHashable: Any],
        replacingProfileWithGUID badGuid: String,
        withProfile goodProfile: [AnyHashable: Any]
    ) -> [AnyHashable: Any] {
        var mutableArrangement = arrangement
        let tabs = (arrangement[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? []).map {
            PTYTab.repairedArrangement($0, replacingProfileWithGUID: badGuid, withProfile: goodProfile)
        }
        mutableArrangement[TERMINAL_ARRANGEMENT_TABS] = tabs
        return mutableArrangement
    }

    @objc(repairedArrangement:replacingOldCWDOfSessionWithGUID:withOldCWD:)
    static func repairedArrangement(
        _ arrangement: [AnyHashable: Any],
        replacingOldCWDOfSessionWithGUID guid: String,
        withOldCWD replacementOldCWD: String
    ) -> [AnyHashable: Any] {
        var result = arrangement
        let tabs = (result[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? []).map {
            PTYTab.repairedArrangement($0, replacingOldCWDOfSessionWithGUID: guid, withOldCWD: replacementOldCWD)
        }
        result[TERMINAL_ARRANGEMENT_TABS] = tabs
        return result
    }

    @objc(repairedArrangement:profileMutator:)
    static func repairedArrangement(
        _ arrangement: [AnyHashable: Any],
        profileMutator: @escaping ([AnyHashable: Any]) -> [AnyHashable: Any]
    ) -> [AnyHashable: Any] {
        var result = arrangement
        let tabs = (result[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? []).map {
            PTYTab.repairedArrangement($0, profileMutator: profileMutator)
        }
        result[TERMINAL_ARRANGEMENT_TABS] = tabs
        return result
    }

    @objc(repairedArrangement:settingCustomLocale:)
    static func repairedArrangement(
        _ arrangement: [AnyHashable: Any],
        settingCustomLocale lang: String?
    ) -> [AnyHashable: Any] {
        var result = arrangement
        let tabs = (result[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? []).map {
            PTYTab.repairedArrangement($0, settingCustomLocale: lang)
        }
        result[TERMINAL_ARRANGEMENT_TABS] = tabs
        return result
    }

    @objc(arrangementForSessionWithGUID:inWindowArrangement:)
    static func arrangement(
        forSessionWithGUID sessionGUID: String,
        inWindowArrangement arrangement: [AnyHashable: Any]
    ) -> [AnyHashable: Any]? {
        for tabArrangement in arrangement[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? [] {
            if let dict = PTYTab.arrangement(forSessionWithGUID: sessionGUID, in: tabArrangement) {
                return dict
            }
        }
        return nil
    }

    // MARK: - Instance Restoration

    @objc func invalidateRestorableState() {
        terminal?.window?.invalidateRestorableState()
        restorableStateInvalid = true
    }

    @objc func getAndResetRestorableState() -> Bool {
        let result = restorableStateInvalid
        restorableStateInvalid = false
        return result
    }

    @objc func allTabsAreTmuxTabs() -> Bool {
        let tabs = terminal?.tabs() ?? []
        return tabs.allSatisfy { $0.isTmuxTab }
    }

    @objc func windowRestorationEnabled() -> Bool {
        Self.windowRestorationEnabled(
            isHotKeyWindow: terminal?.isHotKeyWindow() ?? false,
            openArrangementAtStartup: iTermPreferences.bool(forKey: kPreferenceKeyOpenArrangementAtStartup),
            openNoWindowsAtStartup: iTermPreferences.bool(forKey: kPreferenceKeyOpenNoWindowsAtStartup)
        )
    }

    @objc(shouldSaveRestorableStateLegacy:)
    func shouldSaveRestorableState(legacy: Bool) -> Bool {
        guard let terminal else {
            return false
        }
        if doNotSetRestorableState {
            return false
        }
        if !windowRestorationEnabled() {
            terminal.ptyWindow()?.setRestoreState(nil)
            return false
        }
        if legacy && terminal.isHotKeyWindow() {
            return false
        }
        if allTabsAreTmuxTabs() {
            terminal.ptyWindow()?.setRestoreState(nil)
            return false
        }
        return true
    }

    @objc(restoreArrangement:)
    func restoreArrangement(_ arrangement: [AnyHashable: Any]?) {
        guard let terminal else {
            return
        }
        if let arrangement {
            _ = terminal.loadArrangement(
                arrangement,
                named: nil,
                sessions: nil,
                partialAttachments: nil,
                largeContentProvider: nil
            )
        }
        terminal.restorableStateDecodePending = false
    }

    @objc(asyncRestoreArrangement:timeout:largeContentProvider:completion:)
    func asyncRestoreArrangement(
        _ arrangement: [AnyHashable: Any]?,
        timeout: @escaping ([Any]) -> Void,
        largeContentProvider: iTermLargeContentProvider?,
        completion: @escaping () -> Void
    ) {
        guard let terminal else {
            completion()
            return
        }
        terminal.openPartialAttachments(forArrangement: arrangement ?? [:], timeout: timeout) { [weak terminal] partialAttachments in
            guard let terminal else {
                completion()
                return
            }
            if let arrangement {
                _ = terminal.loadArrangement(
                    arrangement,
                    named: nil,
                    sessions: nil,
                    partialAttachments: partialAttachments,
                    largeContentProvider: largeContentProvider
                )
            }
            terminal.restorableStateDecodePending = false
            terminal.clearMiniaturizedSuppressMakeCurrentTerminal()
            completion()
        }
    }

    @objc(didDecodeRestorableState:)
    func didDecodeRestorableState(_ state: NSCoder) {
        let arrangement = state.decodeObject(forKey: kTerminalWindowStateRestorationWindowArrangementKey) as? [AnyHashable: Any]
        if iTermAdvancedSettingsModel.logRestorableStateSize(),
           let terminal,
           let arrangement,
           let log = (arrangement as NSDictionary).sizeInfo() {
            let path = String(format: "/tmp/statesize.window-%p.txt", terminal)
            try? log.write(toFile: path, atomically: false, encoding: .utf8)
        }
        restoreArrangement(arrangement)
    }

    @objc(willEncodeRestorableState:)
    func willEncodeRestorableState(_ state: NSCoder) {
        guard let terminal else {
            return
        }
        if iTermAdvancedSettingsModel.storeStateInSqlite() {
            state.encode(terminal.terminalGuid, forKey: iTermWindowStateKeyGUID)
            return
        }
        if !shouldSaveRestorableState(legacy: true) {
            terminal.ptyWindow()?.setRestoreState(nil)
            if terminal.isHotKeyWindow() {
                terminal.saveHotKeyWindowState()
            }
            return
        }
        if terminal.isWellFormed {
            let includeContents = iTermAdvancedSettingsModel.restoreWindowContents()
            lastArrangement = terminal.arrangementExcludingTmuxTabs(true, includingContents: includeContents)
        }
        terminal.ptyWindow()?.setRestoreState(lastArrangement as NSDictionary?)
    }
}
