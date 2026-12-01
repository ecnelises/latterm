import AppKit

/// Terminal window positions use the top-left of the display’s visible frame.
struct TerminalWindowCoordinates {
    let display: NSRect

    func appKitPoint(for terminal: NSPoint) -> NSPoint {
        NSPoint(x: display.minX + terminal.x, y: display.maxY - terminal.y)
    }

    func reportedFrame(for window: NSRect) -> NSRect {
        NSRect(x: window.minX - display.minX, y: display.maxY - window.maxY,
               width: window.width, height: window.height)
    }
}

extension PTYSession {
    @objc(moveTerminalWindowTo:)
    func moveTerminalWindow(to terminalPosition: NSPoint) {
        let coordinates = TerminalWindowCoordinates(display: screenWindowScreenFrame())
        delegate?.parentWindow()?.windowSetFrameTopLeftPoint(coordinates.appKitPoint(for: terminalPosition))
    }

    @objc(updateTerminalWindowConfiguration:)
    func updateTerminalWindowConfiguration(_ config: VT100MutableScreenConfiguration) -> Bool {
        let measurements = terminalWindowMeasurements
        let coordinates = TerminalWindowCoordinates(display: measurements.screen)
        let window = view?.window
        return config.updateWindow(frame: coordinates.reportedFrame(for: measurements.window),
                                   grid: measurements.availableGrid(rounding: .towardZero),
                                   cellSize: measurements.cell, screenScale: window?.screen?.backingScaleFactor ?? 0,
                                   miniaturized: screenWindowIsMiniaturized(), visible: window != nil,
                                   iconTitle: terminalIconTitle, windowTitle: windowTitle,
                                   dimming: view?.adjustedDimmingAmount ?? 0)
    }

    @objc(requestTerminalFocus)
    func requestTerminalFocus() {
        // Presenting the warning starts a run loop. Defer it until the screen side effect has finished.
        DispatchQueue.main.async { [self] in
            let selection = iTermWarning.show(withTitle: "A control sequence attempted to activate a session. Allow it?",
                                              actions: ["Allow", "Deny"], accessory: nil,
                                              identifier: "NoSyncAllowDenyStealFocus",
                                              silenceable: .kiTermWarningTypePermanentlySilenceable,
                                              heading: "Permission Required", window: nil)
            if selection == .kiTermWarningSelection0 {
                reveal()
            }
        }
    }
}
