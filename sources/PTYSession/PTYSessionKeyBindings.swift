import AppKit
import Carbon

extension PTYSession {
    @objc(invokeFunctionCall:scope:origin:)
    func invokeFunctionCall(_ invocation: String, scope: iTermVariableScope, origin: String) {
        PTYSessionKeyBindings.invoke(invocation, scope: scope, origin: origin, session: self)
    }
}

/// Resolves the apply mode before dispatching each binding. A global shortcut
/// can target live sessions even when a terminal window isn't focused.
@objc final class PTYSessionKeyBindings: NSObject {
    typealias DispatchAction = (PTYSession, iTermKeyBindingAction, NSEvent?) -> Void

    @objc(handleShortcutWithoutTerminal:)
    static func handleShortcutWithoutTerminal(_ event: NSEvent) -> Bool {
        let action = iTermKeyMappings.action(for: iTermKeystroke.withEvent(event),
                                             keyMappings: iTermKeyMappings.globalKeyMap())
        return dispatch(action, focused: nil, event: event)
    }

    @objc(dispatchAction:focusedSession:event:)
    @discardableResult
    static func dispatch(_ action: iTermKeyBindingAction?, focused: PTYSession?, event: NSEvent?) -> Bool {
        perform(action, focused: focused, event: event) { session, binding, keyEvent in
            performBinding(binding, in: session, event: keyEvent)
        }
    }

    @discardableResult
    static func perform(_ action: iTermKeyBindingAction?, focused: PTYSession?, event: NSEvent?,
                        dispatch: DispatchAction) -> Bool {
        guard let action else { return false }
        let sessions = targets(for: action.applyMode, focused: focused)
        if focused != nil || !sessions.isEmpty {
            for session in sessions {
                dispatch(session, action, event)
            }
            return !sessions.isEmpty
        }
        switch action.keyAction {
        case .ACTION_IGNORE:
            return true
        case .ACTION_TOGGLE_SETTING:
            guard !action.toggleSettingIsProfile else { return false }
            _ = PreferencePanel.sharedInstance().toggleSetting(action.toggleSettingKey)
        case .ACTION_COPY_OR_SEND:
            return NSApp.mainMenu?.performActionForItemWithSelector(#selector(NSText.copy(_:))) == true
        case .ACTION_PASTE_OR_SEND:
            return NSApp.mainMenu?.performActionForItemWithSelector(#selector(NSText.paste(_:))) == true
        case .ACTION_INVOKE_SCRIPT_FUNCTION:
            invoke(action.parameter, scope: .globals(), origin: "Key Binding", session: nil)
        case .ACTION_SELECT_MENU_ITEM:
            PTYSession.selectMenuItem(action.parameter)
        case .ACTION_NEW_TAB_WITH_PROFILE, .ACTION_NEW_WINDOW_WITH_PROFILE:
            let profile = ProfileModel.sharedInstance()?.bookmark(withGuid: action.parameter)
            iTermSessionLauncher.launchBookmark(profile, in: nil, respectTabbingMode: false, completion: nil)
        case .ACTION_UNDO:
            selectMenuItem(with: #selector(iTermApplicationDelegate.undo(_:)))
        case .ACTION_SEQUENCE:
            for subaction in (action.parameter as NSString).keyBindingActionsFromSequenceParameter() {
                perform(subaction, focused: nil, event: event, dispatch: dispatch)
            }
        default:
            // Includes Bypass Terminal, which lets Cocoa handle the shortcut.
            return false
        }
        return true
    }

    private static func targets(for mode: iTermActionApplyMode, focused: PTYSession?) -> [PTYSession] {
        switch mode {
        case .currentSession:
            return focused.map { [$0] } ?? []
        case .allSessions:
            return iTermController.sharedInstance()?.allSessions() ?? []
        case .unfocusedSessions:
            var sessions = iTermController.sharedInstance()?.allSessions() ?? []
            if let focused, let index = sessions.firstIndex(of: focused) {
                sessions.remove(at: index)
            }
            return sessions
        case .allInWindow:
            return focused?.delegate?.realParentWindow()?.allSessions() ?? []
        case .allInTab:
            return focused?.delegate?.sessions() ?? []
        case .broadcasting:
            guard let focused else { return [] }
            let recipients = focused.delegate?.realParentWindow()?.broadcastRecipients(for: focused) ?? []
            return recipients.isEmpty ? [focused] : recipients
        @unknown default:
            return []
        }
    }

    private static func performBinding(_ action: iTermKeyBindingAction, in session: PTYSession,
                               event: NSEvent?) {
        if performNavigation(action, in: session, event: event) { return }
        switch action.keyAction {
        case .ACTION_ESCAPE_SEQUENCE, .ACTION_HEX_CODE, .ACTION_TEXT, .ACTION_VIM_TEXT, .ACTION_VIM_TEXT_NO_BROADCAST,
             .ACTION_SEND_SNIPPET, .ACTION_COMPOSE, .ACTION_SEND_TMUX_COMMAND, .ACTION_RUN_COPROCESS,
             .ACTION_SEND_C_H_BACKSPACE, .ACTION_SEND_C_QM_BACKSPACE:
            if !session.exited && !session.isTmuxGateway {
                sendInput(action, to: session)
            }
        case .ACTION_SELECT_MENU_ITEM:
            PTYSession.selectMenuItem(action.parameter)
        case .ACTION_UNDO:
            selectMenuItem(with: #selector(iTermApplicationDelegate.undo(_:)))
        case .ACTION_IGNORE, .ACTION_BYPASS, .ACTION_IR_FORWARD, .ACTION_DO_NOT_REMAP_MODIFIERS, .ACTION_REMAP_LOCALLY:
            break
        case .ACTION_IR_BACKWARD:
            if session.exited || !session.isTmuxGateway {
                iTermController.sharedInstance()?.irAdvance(-1)
            }
        case .ACTION_NEW_WINDOW_WITH_PROFILE, .ACTION_NEW_TAB_WITH_PROFILE, .ACTION_SPLIT_HORIZONTALLY_WITH_PROFILE,
             .ACTION_SPLIT_VERTICALLY_WITH_PROFILE, .ACTION_SET_PROFILE, .ACTION_LOAD_COLOR_PRESET,
             .ACTION_TOGGLE_HOTKEY_WINDOW_PINNING:
            performProfileAction(action, in: session)
        case .ACTION_FIND_REGEX:
            session.view?.createFindDriverIfNeeded()
            session.view?.findDriver?.closeViewAndDoTemporarySearch(for: action.parameter, mode: .caseSensitiveRegex,
                                                                    extendResultsAcrossSoftBoundaries: false, progress: nil)
        case .FIND_AGAIN_DOWN: session.searchNext()
        case .FIND_AGAIN_UP: session.searchPrevious()
        case .ACTION_PASTE_SPECIAL, .ACTION_PASTE_SPECIAL_FROM_SELECTION:
            let text = action.keyAction == .ACTION_PASTE_SPECIAL_FROM_SELECTION
                ? iTermController.sharedInstance()?.lastSelectionPromise?.wait().maybeFirst as String?
                : NSString.fromPasteboard()
            if let text, !text.isEmpty {
                session.pasteHelper?.paste(text, stringConfig: action.parameter)
            }
        case .ACTION_MOVE_END_OF_SELECTION_LEFT, .ACTION_MOVE_START_OF_SELECTION_LEFT,
             .ACTION_MOVE_END_OF_SELECTION_RIGHT, .ACTION_MOVE_START_OF_SELECTION_RIGHT:
            let moveStart = action.keyAction == .ACTION_MOVE_START_OF_SELECTION_LEFT ||
                action.keyAction == .ACTION_MOVE_START_OF_SELECTION_RIGHT
            let moveLeft = action.keyAction == .ACTION_MOVE_END_OF_SELECTION_LEFT ||
                action.keyAction == .ACTION_MOVE_START_OF_SELECTION_LEFT
            if let unit = PTYTextViewSelectionExtensionUnit(rawValue: (action.parameter as NSString).integerValue) {
                session.textview?.move(moveStart ? .start : .end,
                                                        in: moveLeft ? .left : .right, by: unit)
            }
        case .ACTION_TOGGLE_MOUSE_REPORTING:
            session.setMouseReportingEnabled(!session.xtermMouseReporting)
        case .ACTION_INVOKE_SCRIPT_FUNCTION:
            session.invokeFunctionCall(action.parameter, scope: session.genericScope, origin: "Key Binding")
        case .ACTION_MOVE_TO_SPLIT_PANE:
            session.textViewMovePane()
        case .ACTION_SEQUENCE:
            var target: PTYSession = session
            for subaction in (action.parameter as NSString).keyBindingActionsFromSequenceParameter() {
                target.perform(subaction, event: event)
                // Opening or moving to another pane redirects subsequent actions.
                target = iTermController.sharedInstance()?.currentTerminal?.currentSession() ?? session
            }
        case .ACTION_COPY_OR_SEND:
            if session.hasSelection {
                session.textview?.copy(nil as Any?)
            } else {
                session.swiftState.inputModeCoordinator.regularKeyDown(NSApp.currentEvent)
            }
        case .ACTION_PASTE_OR_SEND:
            if let text = NSString.fromPasteboard(), !text.isEmpty {
                session.textview?.paste(NSApp.mainMenu?.itemWithSelector(#selector(NSText.paste(_:)), tag: 0))
            } else {
                session.swiftState.inputModeCoordinator.regularKeyDown(NSApp.currentEvent)
            }
        case .ACTION_COPY_INTERPOLATED_STRING:
            copyInterpolatedString(action.parameter, in: session)
        case .ACTION_ALERT_ON_NEXT_MARK:
            session.alertOnNextMark = true
        case .ACTION_COPY_MODE:
            if let error = session.performCopyModeCommands(action.parameter) {
                showCopyModeError(error, in: session)
            }
        case .ACTION_TOGGLE_SETTING:
            session.toggleSetting(action.toggleSettingKey, isProfile: action.toggleSettingIsProfile)
        default:
            XLog("Unknown key action \(action)")
        }
    }

    fileprivate static func invoke(_ invocation: String, scope: iTermVariableScope, origin: String,
                                   session: PTYSession?) {
        _ = iTermScriptFunctionCall.callFunction(invocation, timeout: Date.distantFuture.timeIntervalSinceNow,
                                                sideEffectsAllowed: true, scope: scope, retainSelf: true) {
            [weak session] _, error, _ in
            if let error {
                PTYSession.reportFunctionCallError(error, forInvocation: invocation, origin: origin,
                                                   window: session?.view?.window)
            }
        }
    }

    private static func showCopyModeError(_ message: String, in session: PTYSession) {
        guard !iTermUserDefaults.userDefaults().bool(forKey: "NoSyncSuppressCopyModeErrors") else { return }
        let identifier = "Copy Mode Error"
        let announcements = session.swiftState.announcementCoordinator
        guard !announcements.hasAnnouncement(withIdentifier: identifier) else { return }
        let warning = iTermAnnouncementViewController.announcement(withTitle: message, style: .warning,
                                                                   withActions: ["_OK"]) { _ in }
        announcements.queueAnnouncement(warning, identifier: identifier)
    }

    private static func sendInput(_ action: iTermKeyBindingAction,
                                  to session: PTYSession) {
        // Explicit scopes already enumerated their targets. Letting each target
        // broadcast again would repeat the input and could reach unrelated tabs.
        let broadcast = action.applyMode == .currentSession
        switch action.keyAction {
        case .ACTION_ESCAPE_SEQUENCE:
            session.sendEscapeSequence(action.parameter, broadcast: broadcast)
        case .ACTION_HEX_CODE:
            session.sendHexCode(action.parameter, broadcast: broadcast)
        case .ACTION_TEXT:
            session.sendText(action.parameter, escaping: action.escaping, broadcast: broadcast)
        case .ACTION_VIM_TEXT:
            session.sendText(action.parameter, escaping: action.vimEscaping, broadcast: broadcast)
        case .ACTION_VIM_TEXT_NO_BROADCAST:
            guard !action.parameter.isEmpty else { return }
            session.noteUserInput()
            let text = iTermKeyBindingAction.escapedText(action.parameter, mode: action.vimEscaping)
            session.routeTaskInput(text as NSString, encoding: session.screen.terminalEncoding, forceEncoding: false,
                                   canBroadcast: false, reporting: false)
        case .ACTION_SEND_SNIPPET:
            if let snippet = iTermSnippetsModel.sharedInstance().snippet(withActionKey: action.parameter) {
                session.sendText(snippet.value, escaping: snippet.escaping, broadcast: broadcast)
            }
        case .ACTION_COMPOSE:
            session.composerManager.show(withCommand: action.parameter)
        case .ACTION_SEND_TMUX_COMMAND:
            if session.isTmuxClient {
                session.tmuxController?.gateway?.sendCommand(action.parameter, responseTarget: nil, responseSelector: nil)
            }
        case .ACTION_RUN_COPROCESS:
            session.launchCoprocess(withCommand: action.parameter)
        case .ACTION_SEND_C_H_BACKSPACE, .ACTION_SEND_C_QM_BACKSPACE:
            let byte: UInt8 = action.keyAction == .ACTION_SEND_C_H_BACKSPACE ? 0x08 : 0x7f
            session.sendKeyBytes(Data([byte]), broadcast: broadcast)
        default:
            break
        }
    }

    private static func performProfileAction(_ action: iTermKeyBindingAction, in session: PTYSession) {
        let window = session.delegate?.realParentWindow()
        let model = ProfileModel.sharedInstance()
        switch action.keyAction {
        case .ACTION_NEW_WINDOW_WITH_PROFILE: window?.newWindow(withBookmarkGuid: action.parameter)
        case .ACTION_NEW_TAB_WITH_PROFILE: window?.newTab(withBookmarkGuid: action.parameter)
        case .ACTION_SPLIT_HORIZONTALLY_WITH_PROFILE, .ACTION_SPLIT_VERTICALLY_WITH_PROFILE:
            guard let window, let profile = model?.bookmark(withGuid: action.parameter) else { return }
            window.asyncSplitVertically(action.keyAction == .ACTION_SPLIT_VERTICALLY_WITH_PROFILE, before: false,
                                        profile: profile, targetSession: window.currentSession(), completion: nil, ready: nil)
        case .ACTION_SET_PROFILE:
            if let profile = model?.bookmark(withGuid: action.parameter) {
                session.setProfile(profile, preservingName: true)
            }
        case .ACTION_LOAD_COLOR_PRESET:
            session.setColorsFromPresetNamed(action.parameter)
            let profile = session.isDivorced
                ? (session.profile?[KEY_ORIGINAL_GUID] as? String).flatMap { model?.bookmark(withGuid: $0) }
                : session.profile
            if let profile {
                _ = model?.addColorPresetNamed(action.parameter, toProfile: profile)
            }
        case .ACTION_TOGGLE_HOTKEY_WINDOW_PINNING:
            guard let guid = session.originalProfile?[KEY_GUID] as? String,
                  let model, let shared = model.bookmark(withGuid: guid) else { return }
            let wasHidden = iTermProfilePreferences.bool(forKey: KEY_HOTKEY_AUTOHIDE, inProfile: session.profile ?? [:])
            iTermProfilePreferences.setBool(!wasHidden, forKey: KEY_HOTKEY_AUTOHIDE, inProfile: shared, model: model)
        default:
            break
        }
    }

    private static func copyInterpolatedString(_ expression: String, in session: PTYSession) {
        let evaluator = iTermExpressionEvaluator(strictInterpolatedString: expression, scope: session.genericScope)
        evaluator.evaluate(withTimeout: 5, sideEffectsAllowed: true) { [weak session] result in
            if let error = result.error {
                let message = "The key-binding action Copy Interpolated String “\(expression)” failed:\n\n\(error.localizedDescription)"
                iTermWarning.show(withTitle: message, actions: ["OK"], accessory: nil, identifier: nil,
                                  silenceable: .kiTermWarningTypePersistent, heading: "Error Evaluating Interpolated String",
                                  window: session?.view?.window)
                DLog("Error evaluating interpolated string “\(expression)”: \(error)")
                return
            }
            NSPasteboard.general.clearContents()
            if let value = result.value as? String {
                NSPasteboard.general.setString(value, forType: .string)
            }
        }
    }

    /// Window actions preserve the distinction between the pane's own window
    /// and actions that may fall back to the application's current window.
    private static func performNavigation(_ action: iTermKeyBindingAction, in session: PTYSession, event: NSEvent?) -> Bool {
        let delegate = session.delegate
        var parent: iTermWindowController? { delegate?.realParentWindow() }
        var window: iTermWindowController? { parent ?? iTermController.sharedInstance()?.currentTerminal }
        switch action.keyAction {
        case .ACTION_MOVE_TAB_LEFT: parent?.moveTabLeft(nil)
        case .ACTION_MOVE_TAB_RIGHT: parent?.moveTabRight(nil)
        case .ACTION_NEXT_MRU_TAB, .ACTION_PREVIOUS_MRU_TAB:
            parent?.tabView()?.cycleKeyDown(withModifiers: event?.it_modifierFlags.rawValue ?? 0,
                                            forwards: action.keyAction == .ACTION_NEXT_MRU_TAB)
        case .ACTION_NEXT_PANE: delegate?.nextSession()
        case .ACTION_PREVIOUS_PANE: delegate?.previousSession()
        case .ACTION_NEXT_SESSION: parent?.nextTab(nil)
        case .ACTION_PREVIOUS_SESSION: parent?.previousTab(nil)
        case .ACTION_NEXT_WINDOW: iTermController.sharedInstance()?.nextTerminal()
        case .ACTION_PREVIOUS_WINDOW: iTermController.sharedInstance()?.previousTerminal()
        case .ACTION_SELECT_PANE_LEFT: window?.selectPaneLeft(nil)
        case .ACTION_SELECT_PANE_RIGHT: window?.selectPaneRight(nil)
        case .ACTION_SELECT_PANE_ABOVE: window?.selectPaneUp(nil)
        case .ACTION_SELECT_PANE_BELOW: window?.selectPaneDown(nil)
        case .ACTION_SWAP_PANE_LEFT: window?.swapPaneLeft()
        case .ACTION_SWAP_PANE_RIGHT: window?.swapPaneRight()
        case .ACTION_SWAP_PANE_ABOVE: window?.swapPaneUp()
        case .ACTION_SWAP_PANE_BELOW: window?.swapPaneDown()
        case .ACTION_DECREASE_HEIGHT: window?.decreaseHeight(of: session)
        case .ACTION_INCREASE_HEIGHT: window?.increaseHeight(of: session)
        case .ACTION_DECREASE_WIDTH: window?.decreaseWidth(of: session)
        case .ACTION_INCREASE_WIDTH: window?.increaseWidth(of: session)
        case .ACTION_TOGGLE_FULLSCREEN: window?.toggleFullScreenMode(nil)
        case .ACTION_DUPLICATE_TAB: delegate?.sessionDuplicateTab()
        case .ACTION_SWAP_WITH_NEXT_PANE: delegate?.sessionSwapWithSession(inDirection: 1)
        case .ACTION_SWAP_WITH_PREVIOUS_PANE: delegate?.sessionSwapWithSession(inDirection: -1)
        case .ACTION_SCROLL_END: parent?.broadcastScroll(toEnd: session)
        case .ACTION_SCROLL_HOME, .ACTION_SCROLL_LINE_DOWN, .ACTION_SCROLL_LINE_UP,
             .ACTION_SCROLL_PAGE_DOWN, .ACTION_SCROLL_PAGE_UP:
            scroll(action.keyAction, textView: session.textview, sender: session)
        default:
            return false
        }
        return true
    }

    private static func scroll(_ action: KEY_ACTION, textView: PTYTextView?, sender: Any?) {
        switch action {
        case .ACTION_SCROLL_HOME: textView?.scrollHome()
        case .ACTION_SCROLL_END: textView?.scrollEnd()
        case .ACTION_SCROLL_LINE_DOWN: textView?.scrollLineDown(sender)
        case .ACTION_SCROLL_LINE_UP: textView?.scrollLineUp(sender)
        case .ACTION_SCROLL_PAGE_DOWN: textView?.scrollPageDown(sender)
        case .ACTION_SCROLL_PAGE_UP: textView?.scrollPageUp(sender)
        default: return
        }
        (textView?.enclosingScrollView as? PTYScrollView)?.detectUserScroll()
    }

    static func handleMovementKey(_ keyCode: UInt16, in textView: PTYTextView?, exited: Bool) -> Bool {
        let action: KEY_ACTION
        switch Int(keyCode) {
        case kVK_PageUp: action = .ACTION_SCROLL_PAGE_UP
        case kVK_PageDown: action = .ACTION_SCROLL_PAGE_DOWN
        case kVK_Home: action = .ACTION_SCROLL_HOME
        case kVK_End: action = .ACTION_SCROLL_END
        case kVK_UpArrow where exited: action = .ACTION_SCROLL_LINE_UP
        case kVK_DownArrow where exited: action = .ACTION_SCROLL_LINE_DOWN
        default: return false
        }
        scroll(action, textView: textView, sender: nil)
        return true
    }

    private static func selectMenuItem(with selector: Selector) {
        func select(in menu: NSMenu) -> Bool {
            for item in menu.items where item.isEnabled && !item.isHidden {
                if let submenu = item.submenu {
                    if select(in: submenu) { return true }
                } else if item.action == selector {
                    NSApp.sendAction(selector, to: item.target, from: item)
                    return true
                }
            }
            return false
        }
        if let menu = NSApp.mainMenu, select(in: menu) { return }
        DLog("Failed to find a menu item for \(NSStringFromSelector(selector))")
        NSSound.beep()
    }
}

extension PTYSession {
    @objc func sendText(_ text: String, escaping: iTermSendTextEscaping, broadcast: Bool) {
        guard !exited, !text.isEmpty else { return }
        let escaped = iTermKeyBindingAction.escapedText(text, mode: escaping)
        if broadcast {
            writeTask(escaped)
        } else {
            noteUserInput()
            writeTaskNoBroadcast(escaped)
        }
    }

    @objc func sendEscapeSequence(_ text: String, broadcast: Bool) {
        guard !text.isEmpty else { return }
        sendText("\u{1b}" + text, escaping: .none, broadcast: broadcast)
    }

    @objc func sendHexCode(_ codes: String, broadcast: Bool) {
        guard !exited, !codes.isEmpty else { return }
        sendKeyBytes(NSString.data(forHexCodes: codes), broadcast: broadcast)
    }

    fileprivate func sendKeyBytes(_ data: Data, broadcast: Bool) {
        if !broadcast { noteUserInput() }
        writeLatin1EncodedData(data, broadcastAllowed: broadcast, reporting: false)
    }
}
