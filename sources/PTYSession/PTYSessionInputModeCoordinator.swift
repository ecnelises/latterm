//
//  PTYSessionInputModeCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 3) to isolate key mappers,
//  meta-frustration detection, copy mode, shortcut navigation, and
//  pasteboard reporting delegates.
//

import Cocoa
import Carbon

enum PTYSessionMetaFrustrationPolicy {
    enum Action: Equatable {
        case changeThisProfile
        case changeAllProfiles
        case stopAsking
        case dismiss
    }

    struct PromptSpec: Equatable {
        let leftOrRight: String
        let profileKey: String
        let title: String
        let actions: [String]
        let allProfilesIndex: Int?
    }

    static func promptSpec(left: Bool, profileCount: Int) -> PromptSpec {
        let leftOrRight = left ? "left" : "right"
        let profileKey = left ? KEY_OPTION_KEY_SENDS : KEY_RIGHT_OPTION_KEY_SENDS
        let title = "You seem frustrated. Would you like the \(leftOrRight) option key to send esc+keystroke?"
        if profileCount == 1 {
            return PromptSpec(
                leftOrRight: leftOrRight,
                profileKey: profileKey,
                title: title,
                actions: ["Yes", "Stop Asking"],
                allProfilesIndex: nil
            )
        }
        return PromptSpec(
            leftOrRight: leftOrRight,
            profileKey: profileKey,
            title: title,
            actions: ["Change This Profile", "Change All Profiles", "Stop Asking"],
            allProfilesIndex: 1
        )
    }

    static func action(forSelection selection: Int32, profileCount: Int) -> Action {
        if selection < 0 {
            return .dismiss
        }
        if selection == 0 {
            return .changeThisProfile
        }
        if profileCount != 1 && selection == 1 {
            return .changeAllProfiles
        }
        return .stopAsking
    }
}

enum PTYSessionShortcutNavigationPolicy {
    struct ShortcutCandidate {
        let keyEquivalent: String
        let terminating: Bool
    }

    static func isCommandPrefix(_ characters: String, in candidates: [ShortcutCandidate]) -> Bool {
        return candidates.contains { candidate in
            guard !candidate.terminating else { return false }
            return candidate.keyEquivalent.lowercased().hasPrefix(characters)
        }
    }

    static func matchingIndex(forKeyEquivalent characters: String,
                              in candidates: [ShortcutCandidate]) -> Int? {
        return candidates.firstIndex { candidate in
            guard !candidate.terminating else { return false }
            return candidate.keyEquivalent.caseInsensitiveCompare(characters) == .orderedSame
        }
    }
}

enum PTYSessionCopyModeInitialStatePolicy {
    static func initialCursorCoord(cursorX: Int32,
                                   cursorY: Int32,
                                   scrollbackLines: Int32) -> VT100GridCoord {
        return VT100GridCoordMake(cursorX - 1, cursorY - 1 + scrollbackLines)
    }
}

enum PTYSessionPasteboardPolicy {
    enum Route: Equatable {
        case tmuxOSC52
        case directReport
        case ignore
    }

    struct PermissionDecision: Equatable {
        let allowed: Bool
        let permanently: Bool
    }

    static func route(isTmuxClient: Bool, tmuxShouldHandleOSC52Queries: Bool) -> Route {
        if tmuxShouldHandleOSC52Queries {
            return .tmuxOSC52
        }
        if !isTmuxClient {
            return .directReport
        }
        return .ignore
    }

    static func permissionDecision(forSelection selection: Int32) -> PermissionDecision {
        switch selection {
        case 0:
            return PermissionDecision(allowed: true, permanently: false)
        case 1:
            return PermissionDecision(allowed: true, permanently: true)
        case 2:
            return PermissionDecision(allowed: false, permanently: true)
        default:
            return PermissionDecision(allowed: false, permanently: false)
        }
    }
}

@objc final class PTYSessionInputModeCoordinator: NSObject,
    iTermMetaFrustrationDetectorDelegate,
    ModernKeyMapperDelegate,
    iTermStandardKeyMapperDelegate,
    iTermTermkeyKeyMapperDelegate,
    iTermModifyOtherKeysMapperDelegate,
    iTermShortcutNavigationModeHandlerDelegate,
    iTermCopyModeHandlerDelegate,
    PasteboardReporterDelegate {

    private static let neverPromptOptionKeyDefaultsKey = "NoSyncNeverPromptToChangeOption"
    private static let metaFrustrationIdentifier = "OfferToChangeOptionKeyToSendESC"

    private weak var session: PTYSession?
    private let metaDetector = iTermMetaFrustrationDetector()
    @objc private(set) var keyMapper: iTermKeyMapper
    @objc var keyMappingMode: iTermKeyMappingMode = .standard {
        didSet { updateKeyMapper() }
    }

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        let standard = iTermStandardKeyMapper()
        keyMapper = standard
        super.init()
        standard.delegate = self
        metaDetector.delegate = self
    }

    @objc func updateKeyMapper() {
        guard let session else { return }
        updateKeyMapper(flags: session.screen.terminalKeyReportingFlags)
    }

    // Kitty reporting temporarily overrides the configured mode. Keep the
    // mapper alive across flag changes so it can pair key-down and key-up.
    func updateKeyMapper(flags: VT100TerminalKeyReportingFlags) {
        let previous = keyMapper
        if !flags.isEmpty {
            let modern = keyMapper as? ModernKeyMapper ?? ModernKeyMapper()
            modern.delegate = self
            modern.flags = flags
            keyMapper = modern
        } else {
            switch keyMappingMode {
            case .standard:
                let standard = keyMapper as? iTermStandardKeyMapper ?? iTermStandardKeyMapper()
                standard.delegate = self
                keyMapper = standard
            case .csIu:
                let termkey = keyMapper as? iTermTermkeyKeyMapper ?? iTermTermkeyKeyMapper()
                termkey.delegate = self
                termkey.flags = flags
                keyMapper = termkey
            case .raw:
                keyMapper = keyMapper as? iTermRawKeyMapper ?? iTermRawKeyMapper()
            case .modifyOtherKeys1:
                let mapper = keyMapper as? iTermModifyOtherKeysMapper1 ?? iTermModifyOtherKeysMapper1()
                mapper.delegate = self
                keyMapper = mapper
            case .modifyOtherKeys2:
                let mapper = keyMapper as? iTermModifyOtherKeysMapper2 ?? iTermModifyOtherKeysMapper2()
                mapper.delegate = self
                keyMapper = mapper
            @unknown default:
                it_assert(false, "Unexpected key mapping mode")
                return
            }
        }
        if keyMapper !== previous {
            session?.textview?.keyboardHandler.keyMapper = keyMapper
        }
    }

    private var hasFinalSelection: Bool {
        guard let selection = session?.textview?.selection else { return false }
        return selection.hasSelection && !selection.live
    }

    @objc(acceptKeyDown:uploading:directoryTracker:)
    @MainActor func acceptKeyDown(_ event: NSEvent, uploading: Bool, directoryTracker: iTermSessionDirectoryTracker) -> Bool {
        guard let session else { return false }
        session.swiftState.alertCoordinator.enableOffscreenMarkAlertsIfNeeded()
        let handler = session.modeHandler
        if hasFinalSelection && handler.copyModeHandler.shouldAutoEnter(with: event) {
            handler.enterCopyModeWithoutCleverness()
            handler.copyModeHandler.handleAutoEnteringEvent(event)
            return false
        }
        guard handler.mode == .default else {
            _ = handler.handle(event)
            return false
        }
        if event.keyCode == kVK_Return { session.screen.userDidPressReturn() }
        if event.it_modifierFlags.contains(.control), event.charactersIgnoringModifiers == "c" {
            if session.screen.terminalReceivingFile {
                session.naggingController.askAboutAbortingDownload()
            } else if uploading {
                session.naggingController.askAboutAbortingUpload()
                // The upload sends a directed interrupt only upon confirmation.
                // Queuing the original key would replay it after a declined prompt.
                return false
            }
        }
        session.swiftState.activityAndCadenceCoordinator.lastInput = Date.timeIntervalSinceReferenceDate
        directoryTracker.userDidPressKey()
        if session.view?.currentAnnouncement?.handleKeyDown(event) == true { return false }
        if session.isTmuxClient && session.tmuxPaused {
            session.setTmuxPaused(false, allowAutomaticUnpause: true)
            return false
        }
        metaDetector.didSendKeyEvent(event)
        if let paste = session.pasteHelper, paste.isWaitingForPrompt,
           PTYSessionKeyboardInput.abortsPasteWaitingForPrompt(event) {
            paste.abort()
            return false
        }
        session.cadenceController.didHandleKeystroke()
        return true
    }

    @objc(sendTmuxControlModeKeyEvent:beforeInputMethod:)
    func sendTmuxControlModeKeyEvent(_ event: NSEvent, beforeInputMethod: Bool) -> Bool {
        // The gateway can outlive the pane. A conductor owns its own key
        // encoding, and broadcasts must still visit the other recipients.
        guard let session, !session.exited, session.tmuxMode == TMUX_CLIENT, session.conductor == nil,
              let gateway = session.tmuxController?.gateway, gateway.serverSupportsExtendedKeys(),
              session.delegate?.realParentWindow()?.broadcastInput(to: session, fromSessionWithGUID: session.guid) != true
        else { return false }
        let name = PTYSessionKeyboardInput.tmuxName(for: event, beforeInputMethod: beforeInputMethod,
                                                   serverEncodesAllKeys: gateway.serverEncodesAllKeys(),
                                                   mapper: keyMapper, mode: keyMappingMode) { right in
            self.optionKey(right: right) != .OPT_NORMAL
        }
        guard let name else { return false }
        DLog("tmux -CC: sending key by name to pane \(session.tmuxPane)")
        gateway.sendKeyName(name, toWindowPane: session.tmuxPane)
        session.didSendKeystroke()
        return true
    }

    @objc(keyDown:cursorType:)
    func keyDown(_ event: NSEvent, cursorType: ITermCursorType) {
        guard let session else { return }
        PTYSessionKeyboardInput.handleTouchBarEscape(event) { session.showEscapeCursor(currentType: cursorType) }
        guard event.charactersIgnoringModifiers?.isEmpty == false else { return }
        if event.type == .keyDown {
            DLog("Key down code=\(event.keyCode) modifiers=\(event.it_modifierFlags.rawValue)")
            session.swiftState.terminalPolicyCoordinator.resumeOutputIfNeeded()
            if handleSpecialKey(event) { return }
        }
        regularKeyDown(event)
    }

    func regularKeyDown(_ event: NSEvent?) {
        guard let session, let event else { return }
        PTYSessionKeyboardInput.handlePostCocoa(event, session: session, mapper: keyMapper,
                                                modifiers: iTermApplication.shared().it_modifierFlags) {
            sendTmuxControlModeKeyEvent(event, beforeInputMethod: false)
        }
    }

    @objc func keyUp(_ event: NSEvent) {
        guard let session, session.screen.terminalReportKeyUp || keyMapper.keyMapperWantsKeyUp,
              let data = keyMapper.keyMapperData(forKeyUp: event) else { return }
        session.writeLatin1EncodedData(data, broadcastAllowed: true, reporting: false)
    }

    @objc func hasActionableKeyMapping(_ event: NSEvent) -> Bool {
        if hasFinalSelection && session?.modeHandler.shouldAutoEnter(with: event) == true { return false }
        return binding(for: event)?.isActionable == true
    }

    @objc func hasTextSendingKeyMapping(_ event: NSEvent) -> Bool {
        guard let action = binding(for: event) else { return false }
        // Ignore and bypass also reserve the shortcut against remapping.
        return action.keyAction == .ACTION_IGNORE || action.keyAction == .ACTION_BYPASS || action.sendsText
    }

    @objc func keyMapsToBypassAction(_ event: NSEvent) -> Bool {
        binding(for: event)?.keyAction == .ACTION_BYPASS
    }

    private func binding(for event: NSEvent) -> iTermKeyBindingAction? {
        iTermKeyMappings.action(for: iTermKeystroke.withEvent(event),
                                keyMappings: session?.profile?[KEY_KEYBOARD_MAP] as? [AnyHashable: Any])
    }

    /// The first handler to consume the event wins. Replay handles every key,
    /// while bindings can override unbound gateway commands and zoomed-pane input.
    func handleSpecialKey(_ event: NSEvent) -> Bool {
        guard let session else { return false }
        if handleZoomEscape(event) { return true }
        if session.delegate?.realParentWindow()?.inInstantReplay() == true {
            if event.characters?.utf16.first == 0x1b {
                _ = session.delegate?.realParentWindow()?.closeInstantReplay(session, orTerminateSession: true)
            } else {
                let count = event.it_modifierFlags.contains(.shift) ? 15 : 1
                switch event.charactersIgnoringModifiers?.utf16.first.map(Int.init) {
                case NSLeftArrowFunctionKey:
                    for _ in 0..<count { session.delegate?.realParentWindow()?.irPrev(session) }
                case NSRightArrowFunctionKey:
                    for _ in 0..<count { session.delegate?.realParentWindow()?.irNext(session) }
                default:
                    NSSound.beep()
                }
            }
            return true
        }
        if let binding = binding(for: event) {
            session.perform(binding, event: event)
            return true
        }
        if !session.exited && session.isTmuxGateway {
            session.handleTmuxGatewayCharacter(event.characters?.utf16.first ?? 0)
            return true
        }
        return session.textViewIsZoomedIn()
    }

    func handleZoomEscape(_ event: NSEvent) -> Bool {
        // Modified Escape remains available to user key bindings.
        guard let session, session.textViewIsZoomedIn(),
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              event.characters?.utf16.first == 0x1b else {
            return false
        }
        return session.unzoomIfPossible()
    }

    @objc func unzoomIfPossible() -> Bool {
        guard let session, session.textViewIsZoomedIn() else { return false }
        if let filter = session.filter, !filter.isEmpty {
            RLog("stopFiltering")
            session.stopFiltering()
        } else {
            RLog("Unzooming")
            session.delegate?.realParentWindow()?.replaceSyntheticActiveSessionWithLiveSessionIfNeeded()
        }
        return true
    }

    // MARK: - iTermMetaFrustrationDetector

    @objc func metaFrustrationDetectorDidDetectFrustrationForLeftOption() {
        maybeOfferToSetOptionAsEsc(left: true)
    }

    @objc func metaFrustrationDetectorDidDetectFrustrationForRightOption() {
        maybeOfferToSetOptionAsEsc(left: false)
    }

    private func maybeOfferToSetOptionAsEsc(left: Bool) {
        guard let session else { return }
        if session.isDivorced {
            return
        }
        if iTermUserDefaults.userDefaults().bool(forKey: Self.neverPromptOptionKeyDefaultsKey) {
            return
        }
        guard let currentProfile = session.profile,
              let model = ProfileModel.sharedInstance(),
              let bookmarks = model.bookmarks() else {
            return
        }
        let profileCount = bookmarks.count
        let spec = PTYSessionMetaFrustrationPolicy.promptSpec(left: left, profileCount: profileCount)
        if iTermProfilePreferences.integer(forKey: spec.profileKey, inProfile: currentProfile) != iTermOptionKeyBehavior.OPT_NORMAL.rawValue {
            return
        }
        guard let guid = currentProfile[KEY_GUID] as? String,
              let profileToChange = model.bookmark(withGuid: guid) else {
            return
        }

        let profileKey = spec.profileKey
        let announcement = iTermAnnouncementViewController.announcement(
            withTitle: spec.title,
            style: .warning,
            withActions: spec.actions,
            completion: { selection in
                switch PTYSessionMetaFrustrationPolicy.action(forSelection: selection,
                                                            profileCount: profileCount) {
                case .dismiss:
                    return
                case .changeThisProfile:
                    iTermProfilePreferences.setInt(
                        Int32(iTermOptionKeyBehavior.OPT_ESC.rawValue),
                        forKey: profileKey,
                        inProfile: profileToChange,
                        model: model
                    )
                case .changeAllProfiles:
                    let allBookmarks = model.bookmarks() ?? []
                    for profile in allBookmarks {
                        iTermProfilePreferences.setInt(
                            Int32(iTermOptionKeyBehavior.OPT_ESC.rawValue),
                            forKey: profileKey,
                            inProfile: profile,
                            model: model
                        )
                    }
                case .stopAsking:
                    iTermUserDefaults.userDefaults().set(true, forKey: Self.neverPromptOptionKeyDefaultsKey)
                }
            }
        )
        session.queueAnnouncement(announcement, identifier: Self.metaFrustrationIdentifier)
    }

    private var optionKeys: PTYSessionKeyboardInput.OptionKeys {
        let metaSendsEscape = iTermAdvancedSettingsModel.supportDecsetMetaSendsEscape() &&
            session?.screen.terminalMetaSendsEscape == true
        return .init(profile: session?.profile ?? [:], metaSendsEscape: metaSendsEscape)
    }

    @objc(optionKeyForRight:)
    func optionKey(right: Bool) -> iTermOptionKeyBehavior {
        let options = optionKeys
        return right ? options.right : options.left
    }

    // MARK: - ModernKeyMapperDelegate

    @objc(modernKeyMapperWillMapKey)
    func modernKeyMapperWillMapKey() -> ObjCModernKeyMapperConfiguration {
        guard let session else {
            return ObjCModernKeyMapperConfiguration(
                leftOptionKey: .OPT_NORMAL,
                rightOptionKey: .OPT_NORMAL,
                leftControlKey: .regular,
                rightControlKey: .regular,
                leftCommandKey: .regular,
                rightCommandKey: .regular,
                functionKey: .regular
            )
        }
        let options = optionKeys
        let profile = session.profile ?? [:]
        func buckyBit(_ key: String) -> iTermBuckyBit {
            let raw = iTermProfilePreferences.unsignedInteger(forKey: key, inProfile: profile)
            return iTermBuckyBit(rawValue: raw) ?? .regular
        }
        return ObjCModernKeyMapperConfiguration(
            leftOptionKey: options.left,
            rightOptionKey: options.right,
            leftControlKey: buckyBit(KEY_LEFT_CONTROL),
            rightControlKey: buckyBit(KEY_RIGHT_CONTROL),
            leftCommandKey: buckyBit(KEY_LEFT_COMMAND),
            rightCommandKey: buckyBit(KEY_RIGHT_COMMAND),
            functionKey: buckyBit(KEY_FUNCTION)
        )
    }

    @objc(modernKeyMapperDelegateStringEncoding)
    func modernKeyMapperDelegateStringEncoding() -> UInt {
        return session?.encoding ?? String.Encoding.utf8.rawValue
    }

    // MARK: - iTermStandardKeyMapperDelegate

    @objc(standardKeyMapperWillMapKey:)
    func standardKeyMapperWillMapKey(_ standardKeyMapper: iTermStandardKeyMapper) {
        guard let session, let output = session.screen.terminalOutput else { return }
        let configuration = iTermStandardKeyMapperConfiguration()
        configuration.outputFactory = output
        configuration.encoding = iTermProfilePreferences.unsignedInteger(
            forKey: KEY_CHARACTER_ENCODING,
            inProfile: session.profile ?? [:]
        )
        let options = optionKeys
        configuration.leftOptionKey = options.left
        configuration.rightOptionKey = options.right
        configuration.screenlike = session.isTmuxClient
        standardKeyMapper.configuration = configuration
    }

    // MARK: - iTermTermkeyKeyMapperDelegate

    @objc(termkeyKeyMapperWillMapKey:)
    func termkeyKeyMapperWillMapKey(_ termkeyKeyMaper: iTermTermkeyKeyMapper) {
        guard let session, let output = session.screen.terminalOutput else { return }
        let options = optionKeys
        let configuration = iTermTermkeyKeyMapperConfiguration(
            encoding: iTermProfilePreferences.unsignedInteger(
                forKey: KEY_CHARACTER_ENCODING,
                inProfile: session.profile ?? [:]
            ),
            leftOptionKey: options.left,
            rightOptionKey: options.right,
            applicationCursorMode: ObjCBool(output.cursorMode),
            applicationKeypadMode: ObjCBool(output.keypadMode)
        )
        termkeyKeyMaper.configuration = configuration
    }

    // MARK: - iTermModifyOtherKeysMapperDelegate

    @objc(modifiyOtherKeysDelegateEncoding:)
    func modifiyOtherKeysDelegateEncoding(_ sender: iTermModifyOtherKeysMapper) -> UInt {
        let encoding = session?.screen.terminalEncoding ?? String.Encoding.utf8.rawValue
        DLog("encoding=\(encoding)")
        return encoding
    }

    @objc(modifyOtherKeys:getOptionKeyBehaviorLeft:right:)
    func modifyOtherKeys(_ sender: iTermModifyOtherKeysMapper,
                         getOptionKeyBehaviorLeft left: UnsafeMutablePointer<iTermOptionKeyBehavior>,
                         right: UnsafeMutablePointer<iTermOptionKeyBehavior>) {
        let options = optionKeys
        left.pointee = options.left
        right.pointee = options.right
        DLog("left=\(left.pointee.rawValue) right=\(right.pointee.rawValue)")
    }

    @objc(modifyOtherKeysOutputFactory:)
    func modifyOtherKeysOutputFactory(_ sender: iTermModifyOtherKeysMapper) -> VT100Output {
        it_assert(session?.screen.terminalOutput != nil, "terminalOutput required")
        return session!.screen.terminalOutput!
    }

    @objc(modifyOtherKeysTerminalIsScreenlike:)
    func modifyOtherKeysTerminalIsScreenlike(_ sender: iTermModifyOtherKeysMapper) -> Bool {
        let screenlike = session?.isTmuxClient ?? false
        DLog("screenlike=\(screenlike)")
        return screenlike
    }

    // MARK: - iTermShortcutNavigationModeHandlerDelegate

    private func shortcutCandidates(from shortcuts: [ContentNavigationShortcut]) -> [PTYSessionShortcutNavigationPolicy.ShortcutCandidate] {
        return shortcuts.map { shortcut in
            PTYSessionShortcutNavigationPolicy.ShortcutCandidate(
                keyEquivalent: shortcut.keyEquivalent,
                terminating: shortcut.view?.terminating ?? false
            )
        }
    }

    @objc(shortcutNavigationCharactersAreCommandPrefix:)
    func shortcutNavigationCharactersAreCommandPrefix(_ characters: String) -> Bool {
        guard let shortcuts = session?.textview?.contentNavigationShortcuts as? [ContentNavigationShortcut] else {
            return false
        }
        return PTYSessionShortcutNavigationPolicy.isCommandPrefix(
            characters,
            in: shortcutCandidates(from: shortcuts)
        )
    }

    @objc(shortcutNavigationDidSetPrefix:)
    func shortcutNavigationDidSetPrefix(_ prefix: String?) {
        guard let shortcuts = session?.textview?.contentNavigationShortcuts as? [ContentNavigationShortcut] else {
            return
        }
        for shortcut in shortcuts {
            shortcut.view?.highlight(prefix: prefix)
        }
    }

    @objc(shortcutNavigationActionForKeyEquivalent:)
    func shortcutNavigationAction(forKeyEquivalent characters: String) -> ((NSEvent) -> Void)? {
        guard let shortcuts = session?.textview?.contentNavigationShortcuts as? [ContentNavigationShortcut] else {
            return nil
        }
        guard let index = PTYSessionShortcutNavigationPolicy.matchingIndex(
            forKeyEquivalent: characters,
            in: shortcutCandidates(from: shortcuts)
        ) else {
            return nil
        }
        return shortcuts[index].action
    }

    @objc func shortcutNavigationDidComplete() {
        guard let session else { return }
        session.textview?.removeContentNavigationShortcutsAndSearchResults(session.modeHandler.clearSelectionsOnExit)
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.shortcutNavigationMode = false
        })
    }

    @objc func shortcutNavigationDidBegin() {
        session?.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.shortcutNavigationMode = true
        })
    }

    // MARK: - iTermCopyModeHandlerDelegate

    @objc(copyModeHandlerDidChangeEnabledState:)
    func copyModeHandlerDidChangeEnabledState(_ handler: iTermCopyModeHandler) {
        guard let session else { return }
        session.textview?.requestDelegateRedraw()
        let enabled = handler.enabled
        if enabled {
            if let responder = session.mainResponder {
                session.textview?.window?.makeFirstResponder(responder)
            }
        } else {
            if session.haveAutoComposer() {
                session.composerManager.makeDropDownComposerFirstResponder()
            }
            if session.textview?.selection.live == true {
                session.textview?.selection.endLive()
            }
            session.screen.mutateAsynchronously { _, mutableState, _ in
                mutableState.scheduleTokenExecution()
            }
        }
        session.composerManager.temporarilyHidden = enabled
        session.screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.copyMode = enabled
        })
    }

    @objc(copyModeHandlerCreateState:)
    func copyModeHandlerCreateState(_ handler: iTermCopyModeHandler) -> iTermCopyModeStateProtocol {
        let state = iTermCopyModeState()
        guard let session else {
            return state
        }
        state.coord = PTYSessionCopyModeInitialStatePolicy.initialCursorCoord(
            cursorX: session.screen.cursorX(),
            cursorY: session.screen.cursorY(),
            scrollbackLines: session.screen.numberOfScrollbackLines()
        )
        state.numberOfLines = session.screen.numberOfLines()
        state.textView = session.textview

        if let textview = session.textview,
           textview.selection.allSubSelections.count == 1,
           let sub = textview.selection.allSubSelections.first {
            VT100GridAbsCoordRangeTryMakeRelative(
                sub.absRange.coordRange,
                session.screen.totalScrollbackOverflow()
            ) { range in
                if let responder = session.mainResponder {
                    textview.window?.makeFirstResponder(responder)
                }
                state.selecting = true
                state.start = range.start
                state.coord = range.end
            }
        }
        session.textview?.scrollLineNumberRange(intoView: VT100GridRangeMake(state.coord.y, 1))
        return state
    }

    @objc(copyModeHandlerRedraw:)
    func copyModeHandlerRedraw(_ handler: iTermCopyModeHandler) {
        session?.textview?.requestDelegateRedraw()
    }

    @objc(copyModeHandlerShowFindPanel:)
    func copyModeHandlerShowFindPanel(_ handler: iTermCopyModeHandler) {
        session?.showFindPanel()
    }

    @objc(copyModeHandler:revealCurrentLineInState:)
    func copyModeHandler(_ handler: iTermCopyModeHandler,
                         revealCurrentLineInState state: iTermCopyModeStateProtocol) {
        guard let copyModeState = iTermCopyModeState.cast(from: state) else {
            return
        }
        session?.textview?.scrollLineNumberRange(intoView: VT100GridRangeMake(copyModeState.coord.y, 1))
    }

    @objc(copyModeHandlerCopySelection:)
    func copyModeHandlerCopySelection(_ handler: iTermCopyModeHandler) {
        session?.textview?.copySelectionAccordingToUserPreferences()
    }

    private lazy var terminalPasteboardReporter: PasteboardReporter = {
        let reporter = PasteboardReporter()
        reporter.delegate = self
        return reporter
    }()

    @objc(requestTerminalPasteboardReport:completion:)
    func requestTerminalPasteboardReport(_ pasteboard: String, completion: @escaping () -> Void) {
        terminalPasteboardReporter.handleRequest(pasteboard: pasteboard, completion: completion)
    }

    // MARK: - PasteboardReporterDelegate

    @objc func pasteboardReporter(_ sender: PasteboardReporter, reportPasteboard pasteboard: String) {
        guard let session,
              let output = session.screen.terminalOutput,
              let data = output.reportPasteboard(pasteboard, contents: NSString.fromPasteboard() ?? "") else {
            return
        }
        let route = PTYSessionPasteboardPolicy.route(
            isTmuxClient: session.isTmuxClient,
            tmuxShouldHandleOSC52Queries: session.tmuxController?.shouldHandleOSC52Queries ?? false
        )
        switch route {
        case .tmuxOSC52:
            DLog("Handling OSC 52 query")
            session.writeLatin1EncodedData(data, broadcastAllowed: false, reporting: true)
        case .directReport:
            DLog("Non-tmux")
            session.screenSendReport(data)
        case .ignore:
            DLog("Ignore")
            return
        }
        session.view?.showUnobtrusiveMessage("Clipboard contents reported", duration: 3)
    }

    @objc func pasteboardReporterRequestPermission(_ sender: PasteboardReporter,
                                                   completion: @escaping (Bool, Bool) -> Void) {
        guard let session else {
            completion(false, false)
            return
        }
        let announcement = iTermAnnouncementViewController.announcement(
            withTitle: "Share clipboard contents with app in terminal?",
            style: .warning,
            withActions: ["Just Once", "Always", "Never"],
            completion: { selection in
                let decision = PTYSessionPasteboardPolicy.permissionDecision(forSelection: selection)
                completion(decision.allowed, decision.permanently)
            }
        )
        session.queueAnnouncement(announcement, identifier: UUID().uuidString)
    }
}
