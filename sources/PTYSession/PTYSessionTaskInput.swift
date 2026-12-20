import Foundation

extension PTYTask {
    /// Cocoa can send a supplementary character as two isolated UTF-16 units.
    /// Keep it as NSString until the pair is complete. Bridging either half to
    /// String first would silently substitute the replacement character.
    func completeInput(_ input: NSString) -> NSString? {
        guard input.length > 0 else { return nil }
        let previous = pendingHighSurrogate
        pendingHighSurrogate = 0
        guard input.length == 1 else { return input }
        let unit = input.character(at: 0)
        if CFStringIsSurrogateHighCharacter(unit) {
            pendingHighSurrogate = unit
            return nil
        }
        if CFStringIsSurrogateLowCharacter(unit) {
            guard previous != 0 else { return nil }
            return NSString(characters: [previous, unit], length: 2)
        }
        return input
    }
}

extension PTYSessionSwiftState {
    /// A pane and its screen can outlive a task. Invalidate input before
    /// callbacks from that task can target a replacement or an undone close.
    @objc func discardTaskInput() {
        inputQueueCoordinator.discardPendingInput()
        composerCoordinator.cancelClearEcho()
        pasteCoordinator.discardTaskPastes()
    }
}

extension PTYSession {
    /// User input may be broadcast. Explicitly targeted key bindings still use
    /// the tmux gateway command path, unlike writes from the broadcast fan-out.
    @objc(writeTask:encoding:forceEncoding:canBroadcast:reporting:)
    func routeTaskInput(_ input: NSString, encoding: UInt, forceEncoding: Bool,
                        canBroadcast: Bool, reporting: Bool) {
        let mode = tmuxMode
        if mode == TMUX_CLIENT || conductor?.handlesKeystrokes == true {
            if !canBroadcast || !broadcast(input, encoding: encoding, forceEncoding: forceEncoding) {
                writeDirectInput(input, encoding: forceEncoding ? encoding : screen.terminalEncoding,
                                 forceEncoding: forceEncoding, reporting: reporting)
            }
            didSendKeystroke()
        } else if mode == TMUX_GATEWAY {
            for i in 0..<input.length {
                handleTmuxGatewayCharacter(input.character(at: i))
            }
        } else {
            currentMarkOrNotePosition = nil
            writeToPTY(input, encoding: encoding, forceEncoding: forceEncoding,
                       canBroadcast: canBroadcast, reporting: reporting)
        }
    }

    @objc(writeDirectInput:encoding:forceEncoding:reporting:)
    func writeDirectInput(_ input: NSString, encoding: UInt, forceEncoding: Bool, reporting: Bool) {
        if let conductor, conductor.handlesKeystrokes {
            if let data = input.data(using: encoding) {
                conductor.sendKeys(data)
            }
        } else if tmuxMode == TMUX_CLIENT {
            tmuxController?.gateway?.sendKeys(input as String, toWindowPane: tmuxPane)
        } else {
            writeToPTY(input, encoding: encoding, forceEncoding: forceEncoding,
                       canBroadcast: false, reporting: reporting)
        }
    }

    private func broadcast(_ text: NSString, encoding: UInt, forceEncoding: Bool) -> Bool {
        delegate?.realParentWindow()?.broadcastInput(text as String, from: self, encoding: encoding,
                                                       forceEncoding: forceEncoding) == true
    }

    /// A gateway's own commands must go directly to its PTY, even when the
    /// session would normally interpret incoming keys as gateway shortcuts.
    @objc(writeToPTY:encoding:forceEncoding:canBroadcast:reporting:)
    func writeToPTY(_ input: NSString, encoding: UInt, forceEncoding: Bool,
                    canBroadcast: Bool, reporting: Bool) {
        swiftState.composerCoordinator.cancelClearEcho()
        guard let text = shell.completeInput(input) else { return }
        let effectiveEncoding = forceEncoding ? encoding : screen.terminalEncoding
        if !reporting {
            screen.inputWillBeWrittenToTask()
        }
        if canBroadcast {
            // Private writes, including password entry, must never echo.
            if screen.terminalSendReceiveMode && !isTmuxClient && !isTmuxGateway {
                screen.mutateAsynchronously { _, state, _ in
                    state.appendString(atCursor: text.makingControlCharactersToPrintable())
                }
            }
            if broadcast(text, encoding: effectiveEncoding, forceEncoding: forceEncoding) { return }
        }
        guard !exited else { return }
        if canBroadcast { didSendKeystroke() }
        guard let data = text.data(using: effectiveEncoding, allowLossyConversion: true) else { return }
        swiftState.inputQueueCoordinator.submit(data, reporting: reporting, queueForSSH: conductor?.queueWrites == true)
    }

    @objc func didSendKeystroke() {
        bell = false
        noteUserInput()
        view?.scrollview.ptyVerticalScroller()?.userScroll = false
    }
}
