import AppKit

@objc(TerminalCursorState)
final class TerminalCursorState: NSObject {
    private enum Flash {
        case idle, showing(original: NSNumber?), superseded
    }

    private var flash = Flash.idle

    @objc var typeOverride: NSNumber? {
        didSet {
            if case .showing = flash { flash = .superseded }
        }
    }

    func beginFlash(currentType: ITermCursorType, apply: (NSNumber?) -> Void) -> Bool {
        guard case .idle = flash else { return false }
        let original = typeOverride
        let temporary: ITermCursorType = currentType == .CURSOR_BOX ? .CURSOR_UNDERLINE : .CURSOR_BOX
        flash = .superseded
        apply(NSNumber(value: temporary.rawValue))
        flash = .showing(original: original)
        return true
    }

    func finishFlash(apply: (NSNumber?) -> Void) {
        if case .showing(let original) = flash { apply(original) }
        flash = .idle
    }
}

extension PTYSession {
    @objc(showEscapeCursorWithCurrentType:)
    func showEscapeCursor(currentType: ITermCursorType) {
        guard iTermPreferences.bool(forKey: kPreferenceKeyVisualIndicatorForEsc) else { return }
        let state = swiftState.terminalCursor
        guard state.beginFlash(currentType: currentType, apply: { cursorTypeOverride = $0 }) else { return }
        textview?.setCursorNeedsDisplay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 15.0) { [self] in
            state.finishFlash { cursorTypeOverride = $0 }
        }
    }

    @objc(applyTerminalCursorType:)
    func applyTerminalCursor(type: ITermCursorType) {
        cursorTypeOverride = type == .CURSOR_DEFAULT ? nil : NSNumber(value: type.rawValue)
    }

    @objc(applyTerminalCursorBlink:)
    func applyTerminalCursor(blink: Bool) {
        if iTermProfilePreferences.bool(forKey: KEY_ALLOW_CHANGE_CURSOR_BLINK, inProfile: profile ?? [:]) {
            textview?.blinkingCursor = blink
        }
    }

    @objc(resetTerminalCursor)
    func resetTerminalCursor() {
        cursorTypeOverride = nil
        textview?.blinkingCursor = iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR, inProfile: profile ?? [:])
    }

    @objc(applyTerminalPointerShape:)
    func applyTerminalPointer(shape: String) {
        switch shape {
        case "X_cursor": defaultPointer = .operationNotAllowed
        case "arrow", "left_ptr", "watch": defaultPointer = .arrow
        case "based_arrow_down": defaultPointer = .rowResize(directions: .down)
        case "based_arrow_up", "sb_up_arrow": defaultPointer = .rowResize(directions: .up)
        case "cross", "cross_reverse", "crosshair", "tcross": defaultPointer = .crosshair
        case "fleur": defaultPointer = .openHand
        case "hand1", "hand2": defaultPointer = .pointingHand
        case "left_side", "sb_left_arrow": defaultPointer = .columnResize(directions: .left)
        case "right_side", "sb_right_arrow": defaultPointer = .columnResize(directions: .right)
        case "sb_h_double_arrow": defaultPointer = .columnResize(directions: [.left, .right])
        case "sb_v_double_arrow": defaultPointer = .rowResize(directions: [.up, .down])
        case "minus": defaultPointer = .zoomOut
        case "plus": defaultPointer = .zoomIn
        case "xterm": defaultPointer = iTermMouseCursor(of: .iBeam)
        default: defaultPointer = nil
        }
        if let textview {
            textview.window?.invalidateCursorRects(for: textview)
            textview.updateCursor(NSApp.currentEvent)
        }
    }
}
