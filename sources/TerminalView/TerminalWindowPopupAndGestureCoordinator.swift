//
//  TerminalWindowPopupAndGestureCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 2) to isolate paste history /
//  autocomplete popups, pinch magnification, find-cursor timing, and
//  rate-limited Touch Bar word updates.
//

import AppKit

@MainActor
@objc final class TerminalWindowPopupAndGestureCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    private var pasteboardHistoryController: PasteboardHistoryWindowController?
    private var autocompleteController: AutocompleteView?
    @objc private(set) var isOpeningPopupWindow: Bool = false

    // Accumulated pinch magnification amount and time of last change.
    private var cumulativeMagnification: Double = 0
    private var lastMagnificationChangeTime: TimeInterval = 0

    private var findCursorStartTime: TimeInterval = 0

    // Keeps the Touch Bar from updating on every keypress.
    private var touchBarRateLimitedUpdate: iTermRateLimitedIdleUpdate?
    private var previousTouchBarWord: String?

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    @objc func invalidate() {
        autocompleteController?.shutdown()
        pasteboardHistoryController?.shutdown()
        autocompleteController = nil
        pasteboardHistoryController = nil
        touchBarRateLimitedUpdate?.invalidate()
        touchBarRateLimitedUpdate = nil
        previousTouchBarWord = nil
    }

    // MARK: - Pure Helpers

    static func accumulateMagnification(
        current: Double,
        lastChangeTime: TimeInterval,
        now: TimeInterval,
        delta: Double,
        timeout: TimeInterval = 0.2,
        threshold: Double = 0.4
    ) -> (direction: Int32, remaining: Double) {
        let base = (now - lastChangeTime > timeout) ? 0 : current
        let total = base + delta
        if total > threshold {
            return (direction: 1, remaining: 0)
        }
        if total < -threshold {
            return (direction: -1, remaining: 0)
        }
        return (direction: 0, remaining: total)
    }

    static func isFindCursorHoldExpired(
        startTime: TimeInterval,
        now: TimeInterval,
        holdTime: TimeInterval
    ) -> Bool {
        (now - startTime) > holdTime
    }

    // MARK: - Popups

    @objc func openPasteHistory() {
        if pasteboardHistoryController == nil {
            pasteboardHistoryController = PasteboardHistoryWindowController()
        }
        if let controller = pasteboardHistoryController {
            openPopupWindow(controller)
        }
    }

    @objc func openAutocomplete() {
        if autocompleteController == nil {
            autocompleteController = AutocompleteView()
        }
        guard let controller = autocompleteController else {
            return
        }
        if controller.window?.isVisible == true {
            controller.more()
        } else {
            openPopupWindow(controller)
        }
    }

    @objc(openPopupWindow:)
    func openPopupWindow(_ popupWindowController: iTermPopupWindowController) {
        guard let terminal, let session = terminal.currentSession() else { return }
        isOpeningPopupWindow = true
        popupWindowController.pop(with: session.swiftState.interactionCoordinator, in: terminal.window)
        isOpeningPopupWindow = false
    }

    @objc(popupWillClose:)
    func popupWillClose(_ popup: iTermPopupWindowController) {
        if popup === pasteboardHistoryController {
            pasteboardHistoryController = nil
        } else if popup === autocompleteController {
            autocompleteController = nil
        }
        terminal?.window?.makeKey()
    }

    @objc func closeAllPopups() {
        pasteboardHistoryController?.close()
        autocompleteController?.close()
    }

    @objc func closeAutocompleteIfVisible() {
        if autocompleteController?.window?.isVisible == true {
            autocompleteController?.close()
        }
    }

    @objc func hasVisiblePopup() -> Bool {
        pasteboardHistoryController?.window?.isVisible == true ||
            autocompleteController?.window?.isVisible == true
    }

    @objc(clearPopupDelegatesForSession:)
    func clearPopupDelegates(for session: PTYSession) {
        let delegate = session.swiftState.interactionCoordinator
        if pasteboardHistoryController?.delegate === delegate {
            pasteboardHistoryController?.delegate = nil
        }
        if autocompleteController?.delegate === delegate {
            autocompleteController?.delegate = nil
        }
    }

    // MARK: - Gestures & Find Cursor

    @objc(magnifyWithEvent:)
    func magnify(with event: NSEvent) {
        guard !iTermAdvancedSettingsModel.pinchToChangeFontSizeDisabled() else {
            return
        }
        let now = Date().timeIntervalSince1970
        let result = Self.accumulateMagnification(
            current: cumulativeMagnification,
            lastChangeTime: lastMagnificationChangeTime,
            now: now,
            delta: Double(event.magnification)
        )
        lastMagnificationChangeTime = now
        cumulativeMagnification = result.remaining
        if result.direction != 0 {
            terminal?.currentSession()?.changeFontSizeDirection(result.direction)
        }
    }

    @objc(beginFindCursorWithCommandKeyDown:)
    func beginFindCursor(commandKeyDown: Bool) {
        let textview = terminal?.currentSession()?.textview
        textview?.beginFindCursor(true)
        if !commandKeyDown {
            textview?.placeFindCursorOnAutoHide()
        }
        findCursorStartTime = Date().timeIntervalSince1970
    }

    @objc(handleFindCursorFlagsChangedWithModifierFlags:)
    func handleFindCursorFlagsChanged(modifierFlags: NSEvent.ModifierFlags) {
        guard !modifierFlags.contains(.command),
              let textview = terminal?.currentSession()?.textview,
              textview.isFindingCursor else {
            return
        }
        let now = Date().timeIntervalSince1970
        if Self.isFindCursorHoldExpired(
            startTime: findCursorStartTime,
            now: now,
            holdTime: kFindCursorHoldTime
        ) {
            textview.endFindCursor()
        } else {
            textview.placeFindCursorOnAutoHide()
        }
    }

    // MARK: - Touch Bar Word Updates

    @objc(currentSessionWordAtCursorDidBecome:)
    func currentSessionWordAtCursorDidBecome(_ word: String?) {
        if word == previousTouchBarWord {
            return
        }
        previousTouchBarWord = word
        if touchBarRateLimitedUpdate == nil {
            touchBarRateLimitedUpdate = iTermRateLimitedIdleUpdate(
                name: "Touch bar update word",
                minimumInterval: 0.5
            )
        }
        touchBarRateLimitedUpdate?.performRateLimitedBlock { [weak self] in
            self?.terminal?.updateTouchBarWithWord(atCursor: word)
        }
    }
}
