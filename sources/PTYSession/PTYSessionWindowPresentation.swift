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

extension PTYSession {
    @objc(activatePeerForSilentReveal)
    func activatePeerForSilentReveal() {
        guard let port = peerPort, let identifier = port.identifier(for: self),
              port.activeSession !== self else { return }
        RLog("Switch workgroup peer without activating its window")
        _ = port.activate(identifier: identifier)
    }

    private enum RevealTarget {
        case session, containingTab, unavailable
    }

    /// A non-visible workgroup peer has no window delegate until its view is swapped in.
    private func resolveWindowForReveal() -> RevealTarget {
        let buried = iTermBuriedSessions.sharedInstance()
        if buried?.buriedSessions()?.contains(self) == true {
            buried?.restore(self)
        }
        guard let port = peerPort, let identifier = port.identifier(for: self) else { return .session }
        var activated = port.activeSession !== self && port.activate(identifier: identifier)

        if delegate == nil, buried?.buriedSessions()?.contains(self) != true {
            if port.hasRestorableAnchor() {
                // A resize lock may have declined the first swap even though activation succeeded.
                // Retry against the anchor before considering a separate window.
                activated = port.activate(identifier: identifier)
            } else {
                disinter()
                iTermController.sharedInstance()?.reviveSession(intoWindow: self)
                if delegate != nil, port.activeSession !== self {
                    activated = port.activate(identifier: identifier)
                }
            }
        }
        guard activated else { return .session }
        return delegate == nil ? .unavailable : .containingTab
    }

    @objc(revealTerminalWindowAndPane:)
    func revealTerminalWindowAndPane(orderWindow: () -> Void) {
        RLog("Reveal session \(guid)")
        let target = resolveWindowForReveal()
        guard target != .unavailable else { return }
        orderWindow()
        // Activating a peer already selected that pane. For other sessions, select it before its tab.
        if target == .session { delegate?.setActiveSessionPreservingMaximization(self) }
        delegate?.sessionSelectContainingTab()
    }
}
