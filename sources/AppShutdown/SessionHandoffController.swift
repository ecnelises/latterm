import AppKit

/// One user-initiated attempt. Ordinary Quit never inherits a successful
/// checkpoint from a canceled request, a timeout, or a previous attempt.
@MainActor
@objc final class SessionHandoffController: NSObject {
    private enum Phase {
        case idle
        case confirming
        case saving(UUID)
        case reporting
        case terminating(SessionHandoff, iTermEncoderGraphRecord)
        case accepted
    }

    enum Failure {
        case settings, unavailable, changed, save
    }

    typealias Checkpoint = @MainActor @Sendable (iTermEncoderGraphRecord?) -> Void

    private var phase = Phase.idle

    @objc var active: Bool {
        if case .idle = phase { return false }
        return true
    }

    @objc(requestQuitWithState:)
    func requestQuit(using state: iTermRestorableStateController?) {
        guard !active else { return }
        guard let state, state.canSaveQuitCheckpoint, Self.enabled else {
            Self.report(.settings)
            return
        }
        begin(capture: Self.capture, confirm: {
            Self.confirmation().runModal() == .alertFirstButtonReturn
        }, save: { completion in
            NSApp.invalidateRestorableState()
            state.saveQuitCheckpoint { record in
                MainActor.assumeIsolated { completion(record) }
            }
        }, terminate: {
            NSApp.terminate(self)
        }, report: Self.report)
    }

    private static var enabled: Bool {
        iTermController.sharedInstance()?.canPreserveSessionsOnQuit == true &&
            iTermMultiServerJobManager.available()
    }

    private static func capture() -> SessionHandoff? {
        enabled ? SessionHandoff.current() : nil
    }

    func begin(capture: @escaping () -> SessionHandoff?, confirm: () -> Bool,
               save: (@escaping Checkpoint) -> Void,
               terminate: @escaping () -> Void, report: @escaping (Failure) -> Void) {
        guard !active else { return }
        phase = .confirming
        guard let target = capture() else { return fail(.unavailable, report) }
        guard confirm() else {
            phase = .idle
            return
        }
        guard capture() == target else { return fail(.changed, report) }

        let attempt = UUID()
        phase = .saving(attempt)
        save { [weak self] record in
            guard let self, case .saving(attempt) = self.phase else { return }
            guard let record, target.matches(record) else { return self.fail(.save, report) }
            guard capture() == target else { return self.fail(.changed, report) }
            self.phase = .terminating(target, record)
            terminate()
            // The application delegate consumes this permission synchronously.
            if case .terminating = self.phase { self.fail(.changed, report) }
        }
    }

    private func fail(_ failure: Failure, _ report: (Failure) -> Void) {
        phase = .reporting
        report(failure)
        phase = .idle
    }

    @objc(acceptQuitWithState:)
    func acceptQuit(using state: iTermRestorableStateController?) -> Bool {
        accept(capture: Self.capture, commit: { state?.acceptQuitCheckpoint($0) == true })
    }

    func accept(capture: () -> SessionHandoff?, commit: (iTermEncoderGraphRecord) -> Bool) -> Bool {
        guard case let .terminating(target, record) = phase, capture() == target, commit(record) else { return false }
        phase = .accepted
        return true
    }

    static func confirmation() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Quit and keep sessions?", comment: "Preserve terminal jobs on quit")
        alert.informativeText = NSLocalizedString(
            "For this quit only, Latterm will save windows and scrollback locally and try to reconnect on the next launch. New job servers buffer output in memory. Jobs may pause when the buffer fills.",
            comment: "Limits of preserving sessions across quit")
        alert.addButton(withTitle: NSLocalizedString("Quit and Keep Sessions", comment: "Confirm leaving jobs on quit"))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel quit"))
        return alert
    }

    private static func report(_ failure: Failure) {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Latterm stayed open", comment: "Quit canceled")
        switch failure {
        case .settings:
            alert.informativeText = NSLocalizedString(
                "Use the default startup behavior and enable session and window content restoration in Latterm. Wait for the current restoration to finish before trying again.",
                comment: "Settings required for preserving sessions")
        case .unavailable:
            alert.informativeText = NSLocalizedString(
                "Every running session needs a restorable local process. Try again with ordinary terminal windows or move a session to the background instead.",
                comment: "Session cannot be restored")
        case .changed:
            alert.informativeText = NSLocalizedString(
                "The running sessions changed. Review them before trying again.", comment: "Interrupted handoff")
        case .save:
            alert.informativeText = NSLocalizedString(
                "Latterm couldn’t verify the saved state of every running session. Try again after saving finishes.",
                comment: "Failed checkpoint")
        }
        alert.runModal()
    }
}
