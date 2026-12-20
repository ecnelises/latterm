import Carbon
import XCTest
@testable import iTerm2SharedARC

private final class KeyBindingRecordingSession: PTYSession {
    var sentText = [String]()
    var sentBytes = [Data]()
    var gateway = false
    var closed = false

    override var isTmuxGateway: Bool { gateway }
    override var exited: Bool { closed }
    override func writeTask(_ string: String) { sentText.append(string) }
    override func writeLatin1EncodedData(_ data: Data, broadcastAllowed: Bool, reporting: Bool) {
        XCTAssertTrue(broadcastAllowed)
        XCTAssertFalse(reporting)
        sentBytes.append(data)
    }
}

final class PTYSessionInputModeCoordinatorTests: XCTestCase {
    func testMapperTracksProfileModeAcrossTemporaryKittyReporting() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let input = session.swiftState.inputModeCoordinator
        session.sessionKeyMappingMode = .modifyOtherKeys1
        XCTAssertTrue(input.keyMapper is iTermModifyOtherKeysMapper1)
        session.sessionKeyMappingMode = .modifyOtherKeys2
        XCTAssertTrue(input.keyMapper is iTermModifyOtherKeysMapper2)
        session.sessionKeyMappingMode = .csIu
        XCTAssertTrue(input.keyMapper is iTermTermkeyKeyMapper)
        session.sessionKeyMappingMode = .raw
        XCTAssertTrue(input.keyMapper is iTermRawKeyMapper)

        input.updateKeyMapper(flags: .init(rawValue: 1))
        let kitty = try XCTUnwrap(input.keyMapper as? ModernKeyMapper)
        XCTAssertTrue(kitty.delegate === input)
        input.updateKeyMapper(flags: .init(rawValue: 3))
        XCTAssertTrue(input.keyMapper === kitty)
        XCTAssertEqual(kitty.flags.rawValue, 3)
        XCTAssertEqual(session.sessionKeyMappingMode, .raw)
        input.updateKeyMapper(flags: [])
        XCTAssertTrue(input.keyMapper is iTermRawKeyMapper)
        session.sessionKeyMappingMode = .standard
        XCTAssertTrue(input.keyMapper is iTermStandardKeyMapper)
    }

    func testTerminalMetaOverrideRespectsExplicitEscAndRightOptionInheritance() {
        typealias Options = PTYSessionKeyboardInput.OptionKeys
        var profile: [AnyHashable: Any] = [
            KEY_OPTION_KEY_SENDS: iTermOptionKeyBehavior.OPT_META.rawValue,
            KEY_LEFT_OPTION_KEY_CHANGEABLE: true,
            KEY_RIGHT_OPTION_KEY_CHANGEABLE: false
        ]
        let inherited = Options(profile: profile, metaSendsEscape: false)
        XCTAssertEqual(inherited.left, .OPT_META)
        XCTAssertEqual(inherited.right, .OPT_META)
        let overridden = Options(profile: profile, metaSendsEscape: true)
        XCTAssertEqual(overridden.left, .OPT_ESC)
        XCTAssertEqual(overridden.right, .OPT_ESC)
        profile[KEY_RIGHT_OPTION_KEY_SENDS] = iTermOptionKeyBehavior.OPT_NORMAL.rawValue
        let independent = Options(profile: profile, metaSendsEscape: true)
        XCTAssertEqual(independent.left, .OPT_ESC)
        XCTAssertEqual(independent.right, .OPT_NORMAL)
        profile[KEY_RIGHT_OPTION_KEY_SENDS] = iTermOptionKeyBehavior.OPT_ESC.rawValue
        let explicit = Options(profile: profile, metaSendsEscape: true)
        XCTAssertEqual(explicit.left, .OPT_META)
        XCTAssertEqual(explicit.right, .OPT_ESC)
    }

    func testWaitingPasteAbortsOnlyForEscapeOrControlC() throws {
        func aborts(_ code: Int, _ text: String, _ flags: NSEvent.ModifierFlags) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                       timestamp: 0, windowNumber: 0, context: nil, characters: text,
                                                       charactersIgnoringModifiers: text, isARepeat: false,
                                                       keyCode: UInt16(code)))
            return PTYSessionKeyboardInput.abortsPasteWaitingForPrompt(event)
        }
        XCTAssertTrue(try aborts(kVK_Escape, "\u{1b}", [.option]))
        XCTAssertTrue(try aborts(kVK_ANSI_C, "\u{3}", [.control, .capsLock]))
        XCTAssertFalse(try aborts(kVK_ANSI_C, "\u{3}", [.control, .shift]))
        XCTAssertFalse(try aborts(kVK_ANSI_C, "c", [.control]))
        XCTAssertFalse(try aborts(kVK_ANSI_C, "\u{3}", []))
    }

    func testTerminalStateMenuDistinguishesPaneKeyModeAndLocalRawMode() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let pane = try XCTUnwrap(TmuxPaneKeyMode.mode(for: "Kitty 5"))
        let screen = session.screen
        XCTAssertTrue(PTYSessionTerminalStateMenu.checked(tag: 12, screen: screen, keyMode: .standard, pane: pane))
        XCTAssertFalse(PTYSessionTerminalStateMenu.checked(tag: 13, screen: screen, keyMode: .standard, pane: pane))
        XCTAssertTrue(PTYSessionTerminalStateMenu.checked(tag: 14, screen: screen, keyMode: .standard, pane: pane))
        XCTAssertFalse(PTYSessionTerminalStateMenu.checked(tag: 7, screen: screen, keyMode: .standard, pane: pane))
        XCTAssertTrue(PTYSessionTerminalStateMenu.checked(tag: 11, screen: screen, keyMode: .raw, pane: pane))
        XCTAssertFalse(PTYSessionTerminalStateMenu.enabled(tag: 12, tmuxClient: true, serverEncodesAllKeys: false))
        XCTAssertFalse(PTYSessionTerminalStateMenu.enabled(tag: 9, tmuxClient: true, serverEncodesAllKeys: true))
        XCTAssertTrue(PTYSessionTerminalStateMenu.enabled(tag: 7, tmuxClient: true, serverEncodesAllKeys: true))
    }

    func testTmuxNamingLeavesInputMethodAndExplicitEncodingsInControl() throws {
        func key(_ text: String, code: Int, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                           windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                                           isARepeat: false, keyCode: UInt16(code)))
        }
        func name(_ event: NSEvent, before: Bool = false, mode: iTermKeyMappingMode = .standard) -> String? {
            PTYSessionKeyboardInput.tmuxName(for: event, beforeInputMethod: before, serverEncodesAllKeys: true,
                                             mapper: nil, mode: mode) { _ in false }
        }
        let enter = try key("\r", code: kVK_Return)
        XCTAssertNil(name(enter, before: true))
        XCTAssertEqual(name(enter), "Enter")
        XCTAssertNil(name(enter, mode: .raw))
        XCTAssertNil(name(enter, mode: .csIu))
        XCTAssertNil(name(try key("ab", code: kVK_ANSI_A)))
        XCTAssertEqual(name(try key("\u{19}", code: kVK_Tab, modifiers: .shift)), "BTab")
    }

    func testSessionActionsSendTextAndRawBackspaceOnlyToALivePane() throws {
        let session = try XCTUnwrap(KeyBindingRecordingSession(synthetic: true))
        let text = try XCTUnwrap(iTermKeyBindingAction.withAction(.ACTION_TEXT, parameter: "abc",
                                                                  escaping: .none, applyMode: .currentSession))
        let backspace = try XCTUnwrap(iTermKeyBindingAction.withAction(.ACTION_SEND_C_QM_BACKSPACE, parameter: "",
                                                                       escaping: .none, applyMode: .currentSession))
        session.perform(text, event: nil)
        session.perform(backspace, event: nil)
        session.gateway = true
        session.perform(text, event: nil)
        session.perform(backspace, event: nil)
        session.gateway = false
        session.closed = true
        session.perform(text, event: nil)
        session.perform(backspace, event: nil)
        XCTAssertEqual(session.sentText, ["abc"])
        XCTAssertEqual(session.sentBytes, [Data([0x7f])])
    }

    func testKeyBindingsResolveFocusAndBroadcastFallbackBeforeDispatch() throws {
        let focused = try XCTUnwrap(PTYSession(synthetic: true))
        for mode: iTermActionApplyMode in [.currentSession, .broadcasting] {
            let action = try XCTUnwrap(iTermKeyBindingAction.withAction(.ACTION_TEXT, parameter: "x",
                                                                        escaping: .none, applyMode: mode))
            var received = [PTYSession]()
            XCTAssertTrue(PTYSessionKeyBindings.perform(action, focused: focused, event: nil) { target, binding, event in
                received.append(target)
                XCTAssertTrue(binding === action)
                XCTAssertNil(event)
            })
            XCTAssertEqual(received, [focused])
            XCTAssertFalse(PTYSessionKeyBindings.perform(action, focused: nil, event: nil) { _, _, _ in
                XCTFail("A text action with no target must go back to the responder chain")
            })
        }
    }

    func testGlobalIgnoreConsumesTheKeyAndBypassAllowsCocoaToHandleIt() throws {
        for (key, handled): (KEY_ACTION, Bool) in [(.ACTION_IGNORE, true), (.ACTION_BYPASS, false)] {
            let action = try XCTUnwrap(iTermKeyBindingAction.withAction(key, parameter: "",
                                                                        escaping: .none, applyMode: .currentSession))
            XCTAssertEqual(PTYSessionKeyBindings.perform(action, focused: nil, event: nil) { _, _, _ in
                XCTFail("A global action must not dispatch to a session")
            }, handled)
        }
    }

    func testOnlyUnmodifiedEscapeExitsZoom() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.inputModeCoordinator
        func key(_ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                           timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 53))
        }

        let escape = "\u{1b}"
        XCTAssertFalse(coordinator.handleZoomEscape(try key(escape)))
        session.live = try XCTUnwrap(PTYSession(synthetic: false))
        XCTAssertTrue(coordinator.handleZoomEscape(try key(escape)))
        XCTAssertTrue(coordinator.handleZoomEscape(try key(escape, .capsLock)))
        for modifier: NSEvent.ModifierFlags in [.command, .control, .option, .shift] {
            XCTAssertFalse(coordinator.handleZoomEscape(try key(escape, modifier)))
        }
        XCTAssertFalse(coordinator.handleZoomEscape(try key("x")))
    }

    func testMetaFrustrationPolicyPromptSpecAndActionsForSingleProfile() {
        let spec = PTYSessionMetaFrustrationPolicy.promptSpec(left: true, profileCount: 1)
        XCTAssertEqual(spec.leftOrRight, "left")
        XCTAssertEqual(spec.profileKey, KEY_OPTION_KEY_SENDS)
        XCTAssertEqual(spec.actions, ["Yes", "Stop Asking"])
        XCTAssertNil(spec.allProfilesIndex)

        XCTAssertEqual(PTYSessionMetaFrustrationPolicy.action(forSelection: -1, profileCount: 1), .dismiss)
        XCTAssertEqual(PTYSessionMetaFrustrationPolicy.action(forSelection: 0, profileCount: 1), .changeThisProfile)
        XCTAssertEqual(PTYSessionMetaFrustrationPolicy.action(forSelection: 1, profileCount: 1), .stopAsking)
    }

    func testMetaFrustrationPolicyPromptSpecAndActionsForMultipleProfiles() {
        let spec = PTYSessionMetaFrustrationPolicy.promptSpec(left: false, profileCount: 3)
        XCTAssertEqual(spec.leftOrRight, "right")
        XCTAssertEqual(spec.profileKey, KEY_RIGHT_OPTION_KEY_SENDS)
        XCTAssertEqual(spec.actions, ["Change This Profile", "Change All Profiles", "Stop Asking"])
        XCTAssertEqual(spec.allProfilesIndex, 1)

        XCTAssertEqual(PTYSessionMetaFrustrationPolicy.action(forSelection: -2, profileCount: 3), .dismiss)
        XCTAssertEqual(PTYSessionMetaFrustrationPolicy.action(forSelection: 0, profileCount: 3), .changeThisProfile)
        XCTAssertEqual(PTYSessionMetaFrustrationPolicy.action(forSelection: 1, profileCount: 3), .changeAllProfiles)
        XCTAssertEqual(PTYSessionMetaFrustrationPolicy.action(forSelection: 2, profileCount: 3), .stopAsking)
    }

    func testShortcutNavigationPolicyPrefixAndCaseInsensitiveMatches() {
        let candidates: [PTYSessionShortcutNavigationPolicy.ShortcutCandidate] = [
            .init(keyEquivalent: "ab", terminating: true),
            .init(keyEquivalent: "AC", terminating: false),
            .init(keyEquivalent: "b", terminating: false)
        ]

        XCTAssertFalse(PTYSessionShortcutNavigationPolicy.isCommandPrefix("ab", in: candidates))
        XCTAssertTrue(PTYSessionShortcutNavigationPolicy.isCommandPrefix("a", in: candidates))
        XCTAssertFalse(PTYSessionShortcutNavigationPolicy.isCommandPrefix("z", in: candidates))

        XCTAssertNil(PTYSessionShortcutNavigationPolicy.matchingIndex(forKeyEquivalent: "AB", in: candidates))
        XCTAssertEqual(PTYSessionShortcutNavigationPolicy.matchingIndex(forKeyEquivalent: "ac", in: candidates), 1)
        XCTAssertEqual(PTYSessionShortcutNavigationPolicy.matchingIndex(forKeyEquivalent: "B", in: candidates), 2)
    }

    func testCopyModeInitialCursorCoord() {
        let coord = PTYSessionCopyModeInitialStatePolicy.initialCursorCoord(cursorX: 5,
                                                                           cursorY: 12,
                                                                           scrollbackLines: 200)
        XCTAssertEqual(coord.x, 4)
        XCTAssertEqual(coord.y, 211)
    }

    func testPasteboardPolicyRoutesAndPermissionDecisions() {
        XCTAssertEqual(PTYSessionPasteboardPolicy.route(isTmuxClient: true, tmuxShouldHandleOSC52Queries: true), .tmuxOSC52)
        XCTAssertEqual(PTYSessionPasteboardPolicy.route(isTmuxClient: false, tmuxShouldHandleOSC52Queries: false), .directReport)
        XCTAssertEqual(PTYSessionPasteboardPolicy.route(isTmuxClient: true, tmuxShouldHandleOSC52Queries: false), .ignore)

        XCTAssertEqual(PTYSessionPasteboardPolicy.permissionDecision(forSelection: 0), .init(allowed: true, permanently: false))
        XCTAssertEqual(PTYSessionPasteboardPolicy.permissionDecision(forSelection: 1), .init(allowed: true, permanently: true))
        XCTAssertEqual(PTYSessionPasteboardPolicy.permissionDecision(forSelection: 2), .init(allowed: false, permanently: true))
        XCTAssertEqual(PTYSessionPasteboardPolicy.permissionDecision(forSelection: -1), .init(allowed: false, permanently: false))
    }
}
