import Foundation

/// Applies the OSC 133 command lifecycle on the session's side-effect queue.
@objc final class PTYSessionShellCommands: NSObject {
    private weak var context: PTYSession?
    private let selection: PTYSessionCommandSelection
    private let triggers: EventTriggerEvaluator
    private let interaction: PTYSessionInteractionCoordinator
    @objc let keyReportingDetector = StuckKeyReportingDetector()

    // A bounded history is also stored in the session arrangement.
    private static let historyLimit = 100
    @objc private(set) var history = [String]()

    @objc(initWithSession:selection:triggers:interaction:)
    init(session: PTYSession, selection: PTYSessionCommandSelection, triggers: EventTriggerEvaluator,
         interaction: PTYSessionInteractionCoordinator) {
        context = session
        self.selection = selection
        self.triggers = triggers
        self.interaction = interaction
    }

    @objc(restoreHistory:)
    func restoreHistory(_ saved: NSArray) {
        var recent = [String]()
        for case let command as String in saved.reverseObjectEnumerator() {
            recent.append(command)
            if recent.count == Self.historyLimit { break }
        }
        history = recent.reversed()
    }

    // Track only marks still waiting for an optional D token. A subsequent
    // prompt can finish a command without an exit code. A nested prompt,
    // however, can leave the outer command running.
    private var pending = [(id: String, start: Date)]()
    private var atPrompt = false

    @MainActor
    @objc func promptStarted() {
        guard let context, !pending.isEmpty, !context.passwordInput else { return }
        let history = PTYSessionCommandOutput(session: context)
        pending.removeAll { item in
            switch history.status(commandID: item.id) {
            case .completed(_, nil):
                TaskEventJournal.shared.append(.init(sessionID: context.guid, state: .completed,
                                                     commandID: item.id, duration: max(0, -item.start.timeIntervalSinceNow)))
                return true
            case .notRetained: return true
            default: return false
            }
        }
    }

    @MainActor
    @objc func promptEnded() {
        guard let context, !context.passwordInput, !atPrompt else { return }
        atPrompt = true
        TaskEventJournal.shared.append(.init(sessionID: context.guid, state: .idle, atShellPrompt: true))
    }

    @MainActor
    @objc func taskVisibilityChanged() {
        guard let context else { return }
        atPrompt = false
        pending.removeAll()
        if context.passwordInput || context.exited {
            TaskEventJournal.shared.append(.init(sessionID: context.guid,
                                                 state: context.passwordInput ? .restricted : .exited))
        } else {
            TaskEventJournal.shared.changed(context.guid)
        }
    }

    @MainActor
    @objc(didExecuteCommand:mark:range:flags:paused:resetComposer:)
    func didExecute(_ command: String?, mark: VT100ScreenMarkReading?, range: VT100GridAbsCoordRange, flags: VT100TerminalKeyReportingFlags,
                    paused: Bool, resetComposer: @escaping () -> Void) {
        atPrompt = false
        if let context, !context.passwordInput, let mark, mark.hasNonEmptyCommand {
            let start = mark.startDate ?? Date()
            if pending.count == 64 { pending.removeFirst() }
            pending.append((mark.guid, start))
            TaskEventJournal.shared.append(.init(sessionID: context.guid, state: .running,
                                                 commandID: mark.guid, date: start))
        }
        keyReportingDetector.commandDidStart(command, keyReportingFlags: flags)
        if triggers.hasLongRunningCommandTrigger {
            triggers.commandStarted(command: command)
        }
        if IsSecureEventInputEnabled() {
            interaction.notifyCommandDidStart(command ?? "")
        }
        if let trimmed = command?.trimmingCharacters(in: .whitespaces), !trimmed.isEmpty {
            history.append(trimmed)
            if history.count > Self.historyLimit { history.removeFirst() }
        }

        // Variable observers can reenter the terminal. Only the paused path can
        // notify them immediately. Keep the same order relative to the composer.
        if let context {
            let setLastCommand = { () -> Void in
                _ = context.genericScope.setValue(command, forVariableNamed: iTermVariableKeySessionLastCommand)
            }
            if paused {
                setLastCommand()
            } else {
                DispatchQueue.main.async { setLastCommand() }
            }
        }
        selection.executedCommandRange = range
        guard iTermPreferences.bool(forKey: kPreferenceAutoComposer) else { return }
        if paused {
            resetComposer()
        } else {
            DispatchQueue.main.async { resetComposer() }
        }
    }

    @MainActor
    private func recordCompletion(_ mark: VT100ScreenMarkReading, code: Int32?) {
        guard let context, !context.passwordInput, mark.hasNonEmptyCommand else { return }
        pending.removeAll { $0.id == mark.guid }
        let duration = mark.startDate.map { max(0, -$0.timeIntervalSinceNow) }
        TaskEventJournal.shared.append(.init(sessionID: context.guid, state: .completed,
                                             commandID: mark.guid, exitCode: code.map(Int.init), duration: duration))
        // Closing an outer aid can abandon children without a D of their own.
        if mark.aid != nil { promptStarted() }
    }

    @MainActor
    @objc(didAbortOnLine:outputRange:command:mark:)
    func didAbort(line: Int32, outputRange: VT100GridCoordRange, command: String?, mark: VT100ScreenMarkReading) {
        atPrompt = false
        recordCompletion(mark, code: nil)
        interaction.notifyCommandDidFinish(status: -1)
        postExit(line: line, outputRange: outputRange, command: command, code: nil, mark: mark)
    }

    @MainActor
    @objc(didExitWithCode:mark:)
    func didExit(code: Int32, mark: VT100ScreenMarkReading?) {
        if let mark { recordCompletion(mark, code: mark.hasCode ? code : nil) }
        if triggers.hasCommandFinishedTrigger {
            let duration = mark?.startDate.map { -$0.timeIntervalSinceNow } ?? 0
            triggers.commandFinished(info: EventCommandFinishedInfo(exitCode: code, command: mark?.fullCommand,
                                                                   duration: duration))
        }
        interaction.notifyCommandDidFinish(status: code)
        guard let screen = context?.screen, let mark else { return }
        let line = screen.lineNumberRange(of: mark.entry?.interval).location
        postExit(line: line, outputRange: screen.rangeOfOutput(forCommandMark: mark), command: mark.fullCommand,
                 code: mark.code, mark: mark)
    }

    private func postExit(line: Int32, outputRange: VT100GridCoordRange, command: String?, code: Int32?,
                          mark: VT100ScreenMarkReading) {
        guard let context else { return }
        let screen = context.screen
        var info: [String: Any] = [
            PTYCommandDidExitUserInfoKeyDataSource: screen,
            PTYCommandDidExitUserInfoKeyStartLine: NSNumber(value: outputRange.start.y),
            PTYCommandDidExitUserInfoKeyLineCount: NSNumber(value: Int(outputRange.end.y) - Int(outputRange.start.y) + 1),
            PTYCommandDidExitUserInfoKeyURL: context.promptMarkURL(mark: mark)
        ]
        info[PTYCommandDidExitUserInfoKeyCommand] = command
        info[PTYCommandDidExitUserInfoKeyExitCode] = code.map { NSNumber(value: $0) }
        info[PTYCommandDidExitUserInfoKeyRemoteHost] = screen.remoteHost(onLine: line)
        info[PTYCommandDidExitUserInfoKeyDirectory] = screen.workingDirectory(onLine: line)
        // Capture the mark and its grid metadata before the screen advances.
        // Observers can start a modal run loop once this side effect returns.
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .PTYCommandDidExit, object: context.guid, userInfo: info)
        }
    }
}
