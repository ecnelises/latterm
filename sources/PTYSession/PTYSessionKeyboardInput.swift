import AppKit
import Carbon

/// Encodes physical key events for the session's selected mapper and input mode.
@objc final class PTYSessionKeyboardInput: NSObject {
    struct OptionKeys: Equatable {
        let left: iTermOptionKeyBehavior
        let right: iTermOptionKeyBehavior

        init(profile: [AnyHashable: Any], metaSendsEscape: Bool) {
            func behavior(_ key: String) -> iTermOptionKeyBehavior? {
                (profile[key] as? NSNumber).flatMap { iTermOptionKeyBehavior(rawValue: $0.int32Value) }
            }
            let lhs = behavior(KEY_OPTION_KEY_SENDS) ?? .OPT_NORMAL
            let rhs = behavior(KEY_RIGHT_OPTION_KEY_SENDS)
            // Explicit ESC on either side takes precedence over DECSET 1036.
            let allowOverride = metaSendsEscape && lhs != .OPT_ESC && rhs != .OPT_ESC
            func changeable(_ key: String) -> Bool {
                allowOverride && iTermProfilePreferences.bool(forKey: key, inProfile: profile)
            }
            left = changeable(KEY_LEFT_OPTION_KEY_CHANGEABLE) ? .OPT_ESC : lhs
            // Older profiles omit the right key, which inherits the effective left key.
            right = changeable(KEY_RIGHT_OPTION_KEY_CHANGEABLE) ? .OPT_ESC : (rhs ?? left)
        }
    }

    static func abortsPasteWaitingForPrompt(_ event: NSEvent) -> Bool {
        if event.keyCode == kVK_Escape { return true }
        let modifiers = event.modifierFlags.intersection([.option, .shift, .command, .control])
        return modifiers == .control && event.characters == "\u{3}"
    }

    static func tmuxName(for event: NSEvent, beforeInputMethod: Bool, serverEncodesAllKeys: Bool,
                         mapper: iTermKeyMapper?, mode: iTermKeyMappingMode,
                         optionActsAsMeta: (Bool) -> Bool) -> String? {
        guard serverEncodesAllKeys else {
            // Older tmux gateways can re-encode only keys their mapper can name.
            return (mapper as? iTermTmuxControlModeKeyNaming)?.tmuxControlModeKeyName(for: event)
        }
        guard event.type == .keyDown, let characters = event.charactersIgnoringModifiers?.utf16,
              characters.count == 1, let first = characters.first else { return nil }
        // Give IMEs first access to every key that would also take the Cocoa byte path.
        if beforeInputMethod && mapper?.keyMapperString(forPreCocoaEvent: event) == nil { return nil }
        let modifyOtherKeys: Bool
        switch mode {
        case .standard: modifyOtherKeys = false
        case .modifyOtherKeys1, .modifyOtherKeys2: modifyOtherKeys = true
        case .csIu, .raw: return nil
        @unknown default: return nil
        }
        var flags = event.it_modifierFlags
        let meta = flags.contains(.option) && optionActsAsMeta(flags.contains(.rightOption))
        let code: UInt32
        let usesOptionForControlCode = event.it_isControlCodeWithOption
        if usesOptionForControlCode {
            flags.remove(.option)
        }
        if event.keyCode == kVK_Tab {
            code = 0x09
        } else if usesOptionForControlCode {
            // Option is required to reach some control codes on non-US layouts.
            code = UInt32(event.characters?.utf16.first ?? 0) + 0x40
        } else {
            code = UInt32(first)
        }
        return iTermTmuxControlModeKeyName(code, flags, meta, event.it_isNumericKeypadKey, modifyOtherKeys)
    }

    static func handlePostCocoa(_ event: NSEvent, session: PTYSession, mapper: iTermKeyMapper?,
                                modifiers: NSEvent.ModifierFlags, tryTmux: () -> Bool) {
        if !session.screen.terminalSoftAlternateScreenMode,
           modifiers.intersection([.command, .option, .shift, .control]).isEmpty,
           iTermProfilePreferences.bool(forKey: KEY_MOVEMENT_KEYS_SCROLL_OUTSIDE_INTERACTIVE_APPS, inProfile: session.profile ?? [:]),
           PTYSessionKeyBindings.handleMovementKey(event.keyCode, in: session.textview, exited: session.exited) {
            return
        }
        guard !session.exited else { return }
        if session.textview?.keyboardHandler.performsTextReplacement == true {
            _ = performTextReplacement(in: session)
        }
        // Some keys take the post-Cocoa path directly, including option-as-meta
        // keys and composition. Let tmux encode these when the IME didn't use them.
        guard !tryTmux(), let data = mapper?.keyMapperData(forPostCocoaEvent: event) else { return }
        session.writeLatin1EncodedData(data, broadcastAllowed: true, reporting: false)
    }

    @objc(performTextReplacementInSession:)
    static func performTextReplacement(in session: PTYSession) -> Bool {
        session.naggingController.cancelTextReplacementOffer()
        let manager = iTermTextReplacementManager.shared
        guard manager.hasReplacements, manager.anyReplacementIsEligible else { return false }
        let cursor = VT100GridCoordMake(session.screen.cursorX() - 1,
                                        session.screen.numberOfScrollbackLines() + session.screen.cursorY() - 1)
        let extractor = iTermTextExtractor(dataSource: session.screen)
        guard let word = extractor.fastWord(at: extractor.predecessor(of: cursor))?.trimmingCharacters(in: .whitespaces),
              let replacement = manager.applyReplacements(to: word), manager.shouldReplace(shortcut: word) else { return false }
        session.naggingController.offerTextReplacement {
            if let backspace = session.backspaceData {
                for _ in word { session.writeLatin1EncodedData(backspace, broadcastAllowed: true, reporting: false) }
            }
            session.writeTask(replacement)
        }
        return true
    }

    static func handleTouchBarEscape(_ event: NSEvent, showCursor: () -> Void) {
        // Touch Bar Esc reports keyboard type 198.
        guard event.keyCode == kVK_Escape, event.cgEvent?.getIntegerValueField(.keyboardEventKeyboardType) == 198,
              !event.isARepeat else { return }
        if iTermPreferences.bool(forKey: kPreferenceKeyEnableHapticFeedbackForEsc) {
            switch event.type {
            case .keyDown: iTermHapticActuator.shared().actuateTouchDownFeedback()
            case .keyUp: iTermHapticActuator.shared().actuateTouchUpFeedback()
            default: break
            }
        }
        if event.type == .keyDown && iTermPreferences.bool(forKey: kPreferenceKeyEnableSoundForEsc) {
            iTermSoundPlayer.keyClick().play()
        }
        showCursor()
    }

    private static let buckyKeys: [(NSEvent.ModifierFlags, String)] = [
        (.leftCommand, KEY_LEFT_COMMAND), (.rightCommand, KEY_RIGHT_COMMAND),
        (.leftControl, KEY_LEFT_CONTROL), (.rightControl, KEY_RIGHT_CONTROL), (.function, KEY_FUNCTION)
    ]

    @objc(buckyStringForEvent:mapper:profile:)
    static func buckyString(for event: NSEvent, mapper: iTermKeyMapper?, profile: [AnyHashable: Any]?) -> String? {
        guard let mapper, mapper.shouldHandleBuckyBits() else { return nil }
        let flags = event.modifierFlags
        guard buckyKeys.contains(where: { mask, key in
            flags.contains(mask) && iTermProfilePreferences.unsignedInteger(forKey: key, inProfile: profile ?? [:]) != iTermBuckyBit.regular.rawValue
        }) else { return nil }
        switch event.type {
        case .keyDown: return mapper.handleKeyDown(withBuckyBits: event)
        case .keyUp: return mapper.handleKeyUp(withBuckyBits: event)
        case .flagsChanged: return mapper.handleFlagsChanged(withBuckyBits: event)
        default: return nil
        }
    }

    @objc(backspaceForMapping:encoding:)
    static func backspace(mapping: [AnyHashable: Any]?, encoding: UInt) -> Data? {
        guard let action = iTermKeyMappings.action(for: iTermKeystroke.backspace(), keyMappings: mapping) else {
            return Data([0x7f])
        }
        let value: String
        switch action.keyAction {
        case .ACTION_HEX_CODE: return NSString.data(forHexCodes: action.parameter)
        case .ACTION_TEXT: value = action.parameter
        case .ACTION_VIM_TEXT, .ACTION_VIM_TEXT_NO_BROADCAST: value = (action.parameter as NSString).expandingVimSpecialCharacters()
        case .ACTION_ESCAPE_SEQUENCE: value = "\u{1b}" + action.parameter
        case .ACTION_SEND_C_H_BACKSPACE: value = "\u{8}"
        case .ACTION_SEND_C_QM_BACKSPACE: value = "\u{7f}"
        default: return nil
        }
        return value.data(using: String.Encoding(rawValue: encoding))
    }
}
