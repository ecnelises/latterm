import Foundation

protocol PTYSessionShellCommandContext: AnyObject {
    var guid: String { get }
    var screen: VT100Screen { get }
    var genericScope: iTermVariableScope { get }
    func promptMarkURL(mark: VT100ScreenMarkReading) -> URL
}

extension PTYSession: PTYSessionShellCommandContext {}

/// Applies the OSC 133 command lifecycle on the session's side-effect queue.
@objc final class PTYSessionShellCommands: NSObject {
    private weak var context: PTYSessionShellCommandContext?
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

    @objc(didExecuteCommand:range:flags:paused:resetComposer:)
    func didExecute(_ command: String?, range: VT100GridAbsCoordRange, flags: VT100TerminalKeyReportingFlags,
                    paused: Bool, resetComposer: @escaping () -> Void) {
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

    @objc(didAbortOnLine:outputRange:command:mark:)
    func didAbort(line: Int32, outputRange: VT100GridCoordRange, command: String?, mark: VT100ScreenMarkReading) {
        interaction.notifyCommandDidFinish(status: -1)
        postExit(line: line, outputRange: outputRange, command: command, code: nil, mark: mark)
    }

    @objc(didExitWithCode:mark:)
    func didExit(code: Int32, mark: VT100ScreenMarkReading?) {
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
