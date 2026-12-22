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
    private var barrier: SessionHandoffBarrier?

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
            guard let snapshot = SessionHandoff.snapshot() else { return completion(nil) }
            let handoff = snapshot.handoff
            let inputs = snapshot.sessions.map { session in
                SessionHandoffBarrier.Input(task: ObjectIdentifier(session.shell)) { [weak session] finish in
                    guard let session else { return finish(false) }
                    session.screen.prepareForJobHandoff { ready in
                        MainActor.assumeIsolated { finish(ready) }
                    }
                }
            }
            self.prepare(inputs: inputs, notifier: .sharedInstance) { ready in
                guard ready, Self.capture() == handoff else { return completion(nil) }
                NSApp.invalidateRestorableState()
                state.saveQuitCheckpoint { record in
                    MainActor.assumeIsolated { completion(record) }
                }
            }
        }, terminate: { [weak self] in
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

    /// Retain the suspension until the delegate has handed the PTYs back
    /// to the server. Failure releases it before a modal alert can reenter.
    func prepare(inputs: [SessionHandoffBarrier.Input], notifier: TaskNotifier,
                 ready: @escaping @MainActor (Bool) -> Void) {
        let barrier = SessionHandoffBarrier()
        self.barrier = barrier
        barrier.start(inputs: inputs, notifier: notifier, completion: ready)
    }

    private func fail(_ failure: Failure, _ report: (Failure) -> Void) {
        phase = .reporting
        barrier?.cancel()
        barrier = nil
        report(failure)
        phase = .idle
    }

    @objc(acceptQuitWithState:)
    func acceptQuit(using state: iTermRestorableStateController?) -> Bool {
        accept(capture: Self.capture, commit: { state?.acceptQuitCheckpoint($0) == true })
    }

    func accept(capture: () -> SessionHandoff?, commit: (iTermEncoderGraphRecord) -> Bool) -> Bool {
        guard case let .terminating(target, record) = phase, capture() == target,
              barrier?.isCurrent != false, commit(record) else { return false }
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
                "Latterm couldn’t verify the saved state of every running session. Resume paused output and try again when the terminal is idle.",
                comment: "Failed checkpoint")
        }
        alert.runModal()
    }
}

/// Waits for the shared reader first, then for each terminal to finish
/// applying its tokens. Never make the main queue wait on a blocked reader.
@MainActor
final class SessionHandoffBarrier {
    struct Input {
        let task: ObjectIdentifier
        let drain: (@escaping @MainActor (Bool) -> Void) -> Void
    }

    private var pause: TaskNotifier.Pause?
    private var pending = Set<ObjectIdentifier>()
    private var completion: (@MainActor (Bool) -> Void)?
    var isCurrent: Bool { pause?.isCurrent == true }

    func start(inputs: [Input], notifier: TaskNotifier,
               completion: @escaping @MainActor (Bool) -> Void) {
        pending = Set(inputs.map(\.task))
        self.completion = completion
        guard pending.count == inputs.count,
              let pause = notifier.pause(pending, ready: { [weak self] in
                  self?.drain(inputs)
              }) else { return finish(false) }
        self.pause = pause
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.expire()
        }
    }

    func expire() { finish(false) }

    func cancel() {
        completion = nil
        pause?.resume()
        pause = nil
    }

    private func drain(_ inputs: [Input]) {
        guard isCurrent else { return finish(false) }
        for input in inputs {
            guard completion != nil else { return }
            let id = input.task
            input.drain { [weak self] ready in
                guard let self, self.pending.remove(id) != nil else { return }
                if !ready || !self.isCurrent {
                    self.finish(false)
                } else if self.pending.isEmpty {
                    self.finish(true)
                }
            }
        }
    }

    private func finish(_ ready: Bool) {
        guard let completion else { return }
        self.completion = nil
        if !ready { cancel() }
        completion(ready)
    }
}
