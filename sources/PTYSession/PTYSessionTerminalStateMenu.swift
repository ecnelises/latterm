import AppKit

@objc protocol PTYSessionTerminalKeyModeTarget: AnyObject {
    func setKeyMappingMode(_ mode: iTermKeyMappingMode)
    func updateKeyMapper()
}

/// Tags are shared by the main menu and the text view's context menu.
private enum TerminalStateMenuSetting {
    case alternateScreen, focus, mouse, bracketedPaste, cursor, keypad, literal
    case keyMode(iTermKeyMappingMode)
    case reportingFlag(VT100TerminalKeyReportingFlags)
    case emulation(iTermEmulationLevel)

    init?(tag: Int) {
        switch tag {
        case 1: self = .alternateScreen
        case 2: self = .focus
        case 3: self = .mouse
        case 4: self = .bracketedPaste
        case 5: self = .cursor
        case 6: self = .keypad
        case 7: self = .keyMode(.standard)
        case 8: self = .keyMode(.modifyOtherKeys1)
        case 9: self = .keyMode(.modifyOtherKeys2)
        case 10: self = .keyMode(.csIu)
        case 11: self = .keyMode(.raw)
        case 12...16: self = .reportingFlag(VT100TerminalKeyReportingFlags(rawValue: 1 << (tag - 12)))
        case 17: self = .literal
        case 100, 200, 300, 400, 500:
            guard let level = iTermEmulationLevel(rawValue: UInt(tag)) else { return nil }
            self = .emulation(level)
        default: return nil
        }
    }
}

@objc final class PTYSessionTerminalStateMenu: NSObject {
    @objc(enabledForTag:tmuxClient:serverEncodesAllKeys:)
    static func enabled(tag: Int, tmuxClient: Bool, serverEncodesAllKeys: Bool) -> Bool {
        switch TerminalStateMenuSetting(tag: tag) {
        case .keyMode(.modifyOtherKeys1), .keyMode(.modifyOtherKeys2):
            return !serverEncodesAllKeys
        case .reportingFlag:
            return !tmuxClient
        default:
            return true
        }
    }

    @objc(checkedForTag:screen:keyMode:pane:)
    static func checked(tag: Int, screen: VT100Screen, keyMode: iTermKeyMappingMode, pane: TmuxPaneKeyMode?) -> Bool {
        guard let setting = TerminalStateMenuSetting(tag: tag) else { return false }
        // CSI u and raw use the local mapper even when tmux encodes other keys.
        let displaysPane: Bool
        switch keyMode {
        case .standard, .modifyOtherKeys1, .modifyOtherKeys2: displaysPane = true
        default: displaysPane = false
        }
        if displaysPane, let pane {
            switch setting {
            case .keyMode(.standard): return pane.modifyOtherKeys == 0
            case .keyMode(.modifyOtherKeys1): return pane.modifyOtherKeys == 1
            case .keyMode(.modifyOtherKeys2): return pane.modifyOtherKeys == 2
            case .reportingFlag(let flag): return pane.kittyFlags & Int(flag.rawValue) != 0
            default: break
            }
        }
        switch setting {
        case .alternateScreen: return screen.showingAlternateScreen()
        case .focus: return screen.terminalReportFocus
        case .mouse: return screen.terminalMouseMode != .MOUSE_REPORTING_NONE
        case .bracketedPaste: return screen.terminalBracketedPasteMode
        case .cursor: return screen.terminalCursorMode
        case .keypad: return screen.terminalKeypadMode
        case .keyMode(.csIu): return keyMode == .csIu && screen.terminalKeyReportingFlags.isEmpty
        case .keyMode(let requested): return keyMode == requested
        case .reportingFlag(let flag): return screen.terminalKeyReportingFlags.contains(flag)
        case .literal: return screen.terminalLiteralMode
        case .emulation(let level): return screen.terminalEmulationLevel == level
        }
    }

    /// Called on the joined screen and mutation threads so all mode changes become visible together.
    @objc(toggleTag:terminal:keyModeTarget:)
    static func toggle(tag: Int, terminal: VT100Terminal, keyModeTarget: PTYSessionTerminalKeyModeTarget) {
        guard let setting = TerminalStateMenuSetting(tag: tag) else { return }
        switch setting {
        case .alternateScreen: terminal.toggleAlternateScreen()
        case .focus: terminal.reportFocus.toggle()
        case .mouse:
            terminal.mouseMode = terminal.mouseMode == .MOUSE_REPORTING_NONE ? terminal.previousMouseMode : .MOUSE_REPORTING_NONE
        case .bracketedPaste: terminal.bracketedPasteMode.toggle()
        case .cursor: terminal.cursorMode.toggle()
        case .keypad: terminal.forceSetKeypadMode(!terminal.keypadMode)
        case .keyMode(let mode):
            let level: Int
            switch mode {
            case .modifyOtherKeys1: level = 1
            case .modifyOtherKeys2: level = 2
            default: level = -1
            }
            terminal.sendModifiers[4] = NSNumber(value: level)
            keyModeTarget.setKeyMappingMode(mode)
        case .reportingFlag(let flag):
            // A single-bit merge is ignored by the stuck-key reporting detector.
            terminal.toggleKeyReportingFlag(flag)
            keyModeTarget.updateKeyMapper()
        case .literal: terminal.literalMode.toggle()
        case .emulation(let level): terminal.emulationLevel = level
        }
    }
}
