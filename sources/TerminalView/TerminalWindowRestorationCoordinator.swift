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
    private var pendingDecode: UUID?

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
        pendingDecode = nil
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

    // MARK: - Window and tab restoration

    @objc(windowWithArrangement:named:sessions:forceOpeningHotKeyWindow:)
    static func window(arrangement: PTYTab.Arrangement, named name: String?,
                       sessions: [PTYSession]?, forceOpeningHotKeyWindow force: Bool) -> PseudoTerminal? {
        // Opening a hotkey window can be refused. Leave suspended sessions
        // untouched until a window actually exists to receive them.
        if sessions == nil && TerminalWindowTabRestoration(arrangement, sessions: nil) == nil { return nil }
        guard let window = PseudoTerminal.bareTerminal(arrangement: arrangement,
                                                        forceOpeningHotKeyWindow: force, restoring: false) else { return nil }
        let revived = sessions.map(TerminalWindowTabRestoration.revivableSessions)
        let loaded = window.loadArrangement(arrangement, named: name, sessions: revived,
                                            partialAttachments: nil, largeContentProvider: nil)
        if !loaded && window.numberOfTabs() == 0 {
            window.close()
            return nil
        }
        return window
    }

    @objc(restoreFrame:windowType:arrangement:screen:preferredScrollerWidth:)
    func restoreFrame(_ frame: NSRect, windowType: iTermWindowType, arrangement: PTYTab.Arrangement,
                      screen: TerminalWindowScreenAndMoveCoordinator, preferredScrollerWidth: CGFloat) {
        guard let terminal, let window = terminal.window else { return }
        if let width = Self.scrollerWidth(arrangement[TERMINAL_ARRANGEMENT_SCROLLER_WIDTH]) {
            screen.updateWidthAdjustment(savedScrollerWidth: width, preferredWidth: preferredScrollerWidth)
        }
        let restored: NSRect
        switch windowType {
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN, .WINDOW_TYPE_LION_FULL_SCREEN:
            return
        case .WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE:
            restored = terminal.windowPercentageWidth() >= 0 ? frame : screen.rectByAdjustingWidth(frame)
        case .WINDOW_TYPE_MAXIMIZED, .WINDOW_TYPE_COMPACT_MAXIMIZED:
            restored = frame
        case .WINDOW_TYPE_NORMAL, .WINDOW_TYPE_ACCESSORY, .WINDOW_TYPE_NO_TITLE_BAR, .WINDOW_TYPE_COMPACT:
            restored = WindowArrangementGeometry.sanitizedWindowFrame(screen.rectByAdjustingWidth(frame))
            screen.clearWidthAdjustment()
        case .WINDOW_TYPE_BOTTOM_CELLS, .WINDOW_TYPE_TOP_CELLS, .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS, .WINDOW_TYPE_CENTERED:
            restored = screen.rectByAdjustingWidth(frame)
        @unknown default:
            return
        }
        // AppKit can move an ordered window to a different display. Apply the
        // saved position first, then recalculate any screen-relative sizing.
        window.setFrame(restored, display: true)
        terminal.canonicalizeWindowFrame()
    }

    private static func scrollerWidth(_ value: Any?) -> CGFloat? {
        let width = (value as? NSNumber)?.doubleValue ?? (value as? NSString)?.doubleValue
        guard let width, width.isFinite, width >= 0 else { return nil }
        return width
    }

    @objc(selectTabFromArrangement:)
    func selectTab(from arrangement: PTYTab.Arrangement) {
        guard let view = terminal?.contentView?.tabView else { return }
        let value = arrangement[TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX]
        let index = (value as? NSNumber)?.intValue ?? (value as? NSString)?.integerValue ?? 0
        // Missing panes can change the tab indices during Undo Close. Prefer
        // the saved identity when the same tab is still available.
        if let layouts = arrangement[TERMINAL_ARRANGEMENT_TABS] as? [PTYTab.Arrangement],
           layouts.indices.contains(index), let guid = layouts[index][TAB_GUID] as? String,
           let tab = terminal?.tabs()?.first(where: { $0.stringUniqueIdentifier() == guid }),
           let item = tab.tabViewItem {
            view.selectTabViewItem(item)
        } else if (0..<view.numberOfTabViewItems).contains(index) {
            view.selectTabViewItem(at: index)
        }
    }

    static func windowID(_ saved: String, isUsed: (String) -> Bool) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        guard !saved.isEmpty, saved.unicodeScalars.allSatisfy(allowed.contains), !isUsed(saved) else {
            return "pty-\(UUID().uuidString)"
        }
        return saved
    }

    @objc(restoreIdentityAndContents:)
    func restoreIdentityAndContents(_ arrangement: PTYTab.Arrangement) {
        guard let terminal else { return }
        if let saved = arrangement[TERMINAL_GUID] as? String {
            terminal.terminalGuid = Self.windowID(saved) { iTermController.sharedInstance()?.terminal(withGuid: $0) != nil }
        }

        let sessions = terminal.allSessions() ?? []
        if let session = sessions.first,
           let archive = arrangement[TERMINAL_ARRANGEMENT_ARCHIVE] as? PTYTab.Arrangement,
           let width = archive["columns"] as? Int32, let height = archive["rows"] as? Int32,
           width > 0, height > 0 {
            _ = terminal.sessionInitiatedResize(session, width: width, height: height)
        } else {
            terminal.fitTabsToWindow()
        }

        // Restore cursors after the final grid size has been applied.
        for session in sessions {
            session.screen.performBlock(joinedThreads: { _, state, _ in
                state.restorePreferredCursorPositionIfPossible()
            })
        }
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
        pendingDecode = nil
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
        let request = UUID()
        pendingDecode = request
        guard let terminal, !terminal.closing, let arrangement,
              TerminalWindowTabRestoration(arrangement, sessions: nil) != nil else {
            pendingDecode = nil
            terminal?.restorableStateDecodePending = false
            terminal?.clearMiniaturizedSuppressMakeCurrentTerminal()
            completion()
            return
        }

        terminal.openPartialAttachments(forArrangement: arrangement, timeout: timeout) { [weak self, weak terminal] attachments in
            defer { completion() }
            // A newer decode owns the window and its pending flag. Unused
            // connections still belong to the orphan adopter.
            if let terminal, self?.pendingDecode == request, !terminal.closing {
                _ = terminal.loadArrangement(arrangement, named: nil, sessions: nil,
                                             partialAttachments: attachments, largeContentProvider: largeContentProvider)
            } else if !attachments.isEmpty {
                timeout(Array(attachments.values))
            }
            guard let self, let terminal, self.pendingDecode == request else { return }
            self.pendingDecode = nil
            terminal.clearMiniaturizedSuppressMakeCurrentTerminal()
            terminal.restorableStateDecodePending = false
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

    // MARK: - Duplicate Session & Tab Arrangement (Wave 15)

    @MainActor
    @objc func duplicateCurrentSession() {
        guard let terminal,
              let session = terminal.currentSession(),
              let currentTab = terminal.currentTab() else {
            return
        }
        let result = TerminalWindowDuplicateSessionPolicy.duplicatedProfile(
            from: session.profile ?? [:],
            hasSSHIdentity: session.sshIdentity != nil,
            sshSequence: session.sshCommandLineSequence ?? [],
            scopePath: session.genericScope.value(forVariableName: iTermVariableKeySessionPath) as? String,
            currentLocalWorkingDirectory: session.currentLocalWorkingDirectory,
            isDivorced: session.isDivorced
        )
        RLog("Will use profile:\n\(result.profile)")
        let tabArrangement = currentTab.arrangement(
            withOnlySession: session,
            profile: result.profile,
            saveProgram: false,
            pendingJumps: result.pendingJumps
        )
        guard let tabArrangement else {
            return
        }
        terminal.openTab(
            tabArrangement,
            named: "Unnamed arrangement",
            hasFlexibleView: false,
            viewMap: nil,
            sessionMap: nil,
            partialAttachments: nil,
            options: nil
        )
    }

    @MainActor
    @objc(createDuplicateOfTab:inTerminal:)
    func createDuplicate(of theTab: PTYTab, in destinationTerminal: PseudoTerminal?) {
        guard let terminal else {
            return
        }
        if let destinationTerminal {
            guard let arrangement = theTab.arrangementForDuplication() else {
                return
            }
            destinationTerminal.openTab(
                arrangement,
                named: nil,
                hasFlexibleView: theTab.isTmuxTab,
                viewMap: nil,
                sessionMap: nil,
                partialAttachments: nil,
                options: [PTYSessionArrangementOptionsForDuplication: true]
            )
            return
        }
        let copyOfTab = theTab.copy() as! PTYTab
        copyOfTab.updatePaneTitles()
        iTermSessionLauncher.launchBookmark(
            terminal.currentSession()?.profile,
            in: nil,
            style: .tab,
            withURL: nil,
            hotkeyWindowType: .none,
            makeKey: true,
            canActivate: true,
            respectTabbingMode: false,
            index: nil,
            command: nil,
            makeSession: { _, term, makeSessionCompletion in
                let sessions = copyOfTab.sessions() ?? []
                for session in sessions {
                    session.ignoreResizeNotifications = true
                }
                copyOfTab.setReportIdealSizeAsCurrent(true)
                term.append(copyOfTab)
                term.fitWindowToTabs()
                copyOfTab.setReportIdealSizeAsCurrent(false)
                for session in sessions {
                    session.ignoreResizeNotifications = false
                }
                makeSessionCompletion(copyOfTab.activeSession)
            },
            didMakeSession: nil,
            completion: nil
        )
    }

    @objc(saveTabAsWindowArrangement:)
    func saveTabAsWindowArrangement(makeArrangement: () -> [AnyHashable: Any]) {
        let arrangement = makeArrangement()
        WindowArrangements.name { name in
            if let name {
                WindowArrangements.setArrangement([arrangement], withName: name)
            }
        }
    }

    // MARK: - Wave 19: Tab Creation & Bookmark Reload

    static func tabCreationObjectType(existingTabCount: Int) -> iTermObjectType {
        return existingTabCount == 0 ? .windowObject : .tabObject
    }

    static func canCreateTab(layoutLocked: Bool, objectType: iTermObjectType) -> Bool {
        return !(layoutLocked && objectType == .tabObject)
    }

    static func profileForTabCreation(
        _ profile: [AnyHashable: Any],
        command: String?
    ) -> [AnyHashable: Any] {
        guard let command else {
            return profile
        }
        var copy = profile
        copy[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeCustomValue
        copy[KEY_COMMAND_LINE] = command
        return copy
    }

    static func directoryRecyclingSession(currentSession: PTYSession?) -> PTYSession? {
        guard let currentSession else {
            return nil
        }
        return currentSession.isTmuxClient ? currentSession.tmuxGateway : currentSession
    }

    @objc func sessionForDirectoryRecycling() -> PTYSession? {
        let currentSession = iTermController.sharedInstance()?.currentTerminal?.currentSession()
        return Self.directoryRecyclingSession(currentSession: currentSession)
    }

    @objc(asyncCreateTabWithProfile:withCommand:environment:tabIndex:didMakeSession:completion:)
    func asyncCreateTab(
        profile: [AnyHashable: Any],
        command: String?,
        environment: [AnyHashable: Any]?,
        tabIndex: NSNumber?,
        didMakeSession: ((PTYSession?) -> Void)?,
        completion: ((PTYSession?, Bool) -> Void)?
    ) {
        guard let currentSession = sessionForDirectoryRecycling() else {
            let newSession = createTab(
                profile: profile,
                command: command,
                environment: environment,
                tabIndex: tabIndex,
                previousDirectory: nil,
                parent: nil,
                completion: completion
            )
            didMakeSession?(newSession)
            return
        }
        let identity = (profile as NSDictionary).sshIdentity
        currentSession.initialDirectoryForNewSession(sshIdentity: identity) { [weak self, weak currentSession] pwd in
            RLog("Got local pwd so I can create a tab: \(pwd ?? "")")
            guard let self else {
                return
            }
            let newSession = self.createTab(
                profile: profile,
                command: command,
                environment: environment,
                tabIndex: tabIndex,
                previousDirectory: pwd,
                parent: currentSession,
                completion: completion
            )
            didMakeSession?(newSession)
        }
    }

    @objc(createTabWithProfile:withCommand:environment:tabIndex:previousDirectory:parent:completion:)
    func createTab(
        profile: [AnyHashable: Any],
        command: String?,
        environment: [AnyHashable: Any]?,
        tabIndex: NSNumber?,
        previousDirectory: String?,
        parent: PTYSession?,
        completion: ((PTYSession?, Bool) -> Void)?
    ) -> PTYSession? {
        guard let terminal else {
            return nil
        }
        let existingTabCount = terminal.contentView?.tabView?.numberOfTabViewItems ?? 0
        let objectType = Self.tabCreationObjectType(existingTabCount: existingTabCount)
        guard Self.canCreateTab(layoutLocked: terminal.layoutLocked, objectType: objectType) else {
            RLog("Layout is locked, refusing to add a tab")
            completion?(nil, false)
            return nil
        }
        let resolvedProfile = Self.profileForTabCreation(profile, command: command)
        guard let factory = terminal.sessionFactory else {
            return nil
        }
        let session = factory.newSession(withProfile: resolvedProfile, parent: parent)
        terminal.add(session, inTabAtIndex: tabIndex)
        factory.launchSession(
            session,
            objectType: objectType,
            in: terminal,
            previousDirectory: previousDirectory,
            environment: environment,
            ready: nil,
            completion: completion
        )
        if terminal.numberOfTabs() == 1 {
            terminal.customizeCollectionBehavior(forProfile: resolvedProfile)
        }
        return session
    }

    @objc func reloadBookmarks() {
        guard let terminal else {
            return
        }
        let tabs = terminal.tabs() ?? []
        for tab in tabs {
            tab.deferFontChanges = true
        }
        for session in terminal.allSessions() ?? [] {
            let oldName = session.profile?[KEY_NAME] as? String
            if session.reloadProfile() {
                terminal.tab(for: session)?.recheckBlur()
                let newName = session.profile?[KEY_NAME] as? String
                if newName != oldName {
                    session.profileNameDidChange(to: newName ?? "")
                }
                SessionEditorCoordinator.refresh(session)
            }
            session.updateStatusBarStyle()
        }
        for tab in tabs {
            tab.deferFontChanges = false
            tab.updatePaneTitles()
        }
        terminal.finishReloadBookmarksHotKeyAndToolbelt()
    }
}

enum TerminalWindowDuplicateSessionPolicy {
    struct DuplicatedProfileResult {
        let profile: [AnyHashable: Any]
        let pendingJumps: [SSHReconnectionInfoObjC]?
    }

    static func duplicatedProfile(
        from baseProfile: [AnyHashable: Any],
        hasSSHIdentity: Bool,
        sshSequence: [SSHReconnectionInfoObjC],
        scopePath: String?,
        currentLocalWorkingDirectory: String?,
        isDivorced: Bool,
        uuidGenerator: () -> String = { UUID().uuidString }
    ) -> DuplicatedProfileResult {
        var profile = baseProfile
        var pendingJumps: [SSHReconnectionInfoObjC]? = nil

        if hasSSHIdentity {
            if (profile[KEY_CUSTOM_COMMAND] as? String) == kProfilePreferenceCommandTypeSSHValue {
                if let initialDir = sshSequence.first?.initialDirectory {
                    profile[KEY_CUSTOM_DIRECTORY] = "Yes"
                    profile[KEY_WORKING_DIRECTORY] = initialDir
                }
            } else if let first = sshSequence.first {
                profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeSSHValue
                profile[KEY_COMMAND_LINE] = first.sshargs
                if let initialDir = first.initialDirectory {
                    profile[KEY_CUSTOM_DIRECTORY] = "Yes"
                    profile[KEY_WORKING_DIRECTORY] = initialDir
                }
            }
            pendingJumps = sshSequence
            if let pwd = scopePath {
                profile[KEY_CUSTOM_DIRECTORY] = kProfilePreferenceInitialDirectoryCustomValue
                profile[KEY_WORKING_DIRECTORY] = pwd
            }
        } else if let localDir = currentLocalWorkingDirectory {
            profile[KEY_CUSTOM_DIRECTORY] = "Yes"
            profile[KEY_WORKING_DIRECTORY] = localDir
        }

        if isDivorced || !(profile as NSDictionary).isEqual(to: baseProfile) {
            if !isDivorced && profile[KEY_ORIGINAL_GUID] == nil {
                profile[KEY_ORIGINAL_GUID] = profile[KEY_GUID]
            }
            profile[KEY_GUID] = uuidGenerator()
        }

        return DuplicatedProfileResult(profile: profile, pendingJumps: pendingJumps)
    }
}
