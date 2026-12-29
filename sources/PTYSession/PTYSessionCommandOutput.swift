import Foundation

struct CommandOutputSnapshot: Sendable {
    let command: String?
    let directory: String?
    let isRemote: Bool
    let exitCode: Int?
    let duration: TimeInterval?
    let text: String
    let truncated: Bool
    let isFallback: Bool
}

/// A read-only cursor over the screen's retained shell marks. Resolve the
/// output range only when requested so reflow and scrollback eviction cannot
/// turn an old row number into a different command's output.
@MainActor
final class PTYSessionCommandOutput {
    enum Status: Equatable, Sendable {
        case unavailable
        case idle
        case running(commandID: String)
        case completed(commandID: String, exitCode: Int?)
        case notRetained
    }

    private weak var session: PTYSession?
    private weak var screen: VT100Screen?
    private weak var selected: VT100ScreenMarkReading?
    private let rowLimit: Int32
    private let byteLimit: Int

    convenience init(session: PTYSession) {
        self.init(screen: session.screen)
        self.session = session
    }

    init(screen: VT100Screen, rowLimit: Int32 = 10_000, byteLimit: Int = 1_048_576) {
        self.screen = screen
        self.rowLimit = max(1, rowLimit)
        self.byteLimit = max(1, min(byteLimit, Int(Int32.max) - 1))
    }

    var hasOlder: Bool { adjacent(.older) != nil }
    var hasNewer: Bool { adjacent(.newer) != nil }

    var atShellPrompt: Bool { (screen?.commandRange().start.x ?? -1) >= 0 }

    /// Polling never extracts screen text. Until OSC 133 C, a line still being
    /// edited is just a prompt and cannot replace the last executed command.
    func status(commandID: String? = nil) -> Status {
        guard let screen else { return .unavailable }
        guard let mark = markedCommand(in: screen, commandID: commandID, matching: { _ in true }) else {
            if commandID != nil { return .notRetained }
            return screen.lastPromptMark() == nil ? .unavailable : .idle
        }
        return status(of: mark, in: screen)
    }

    /// Recover commands that started and finished between observations. Include
    /// the anchor itself because it may have exited since the caller saw it.
    /// An empty anchor denotes a pane that previously had no command marks.
    func recentStatuses(since anchor: String, limit: Int = 64) -> (updates: [Status], gap: Bool) {
        var found = anchor.isEmpty
        var updates = [Status]()
        let more = visitRecentMarks(limit: limit) { mark, screen in
            updates.append(status(of: mark, in: screen))
            guard mark.guid == anchor else { return false }
            found = true
            return true
        }
        return (updates.reversed(), !found || more)
    }

    struct TaskSummary {
        let id: String
        let title: String
        let start: Date?
        let end: Date?
        let running: Bool
        let exitCode: Int?
        let hasOutput: Bool
    }

    /// Read bounded local labels only while the timeline is visible. Walk
    /// each pane once instead of scanning its interval tree for every ID.
    func recentTasks(limit: Int) -> [TaskSummary] {
        guard session?.passwordInput != true else { return [] }
        var result = [TaskSummary]()
        _ = visitRecentMarks(limit: limit) { mark, screen in
            let finished = completed(mark, in: screen)
            let title = String((mark.firstLineOfCommand ?? mark.fullCommand ?? "").prefix(200))
            result.append(.init(id: mark.guid, title: title, start: mark.startDate,
                                end: finished ? mark.endDate : nil, running: !finished,
                                exitCode: mark.hasCode ? Int(mark.code) : nil,
                                hasOutput: finished && outputRetained(mark, in: screen)))
            return false
        }
        return result
    }

    /// Returns true when the budget ran out before the visitor stopped.
    private func visitRecentMarks(limit: Int, before mark: VT100ScreenMarkReading? = nil,
                                  visit: (VT100ScreenMarkReading, VT100Screen) -> Bool) -> Bool {
        guard let screen else { return false }
        var candidates: [VT100ScreenMarkReading]?
        if let mark {
            guard let interval = mark.entry?.interval, interval.limit >= 0, screen.contains(mark) else { return false }
            candidates = screen.marks(before: interval)
        } else {
            candidates = screen.lastMarks()
        }
        // Count groups, including empty prompt redraws.
        for _ in 0..<max(0, limit) {
            guard let group = candidates, let interval = group.first?.entry?.interval, interval.limit >= 0 else {
                return false
            }
            if let mark = group.first(where: { $0.isPrompt && $0.hasNonEmptyCommand }), visit(mark, screen) {
                return false
            }
            candidates = screen.marks(before: interval)
        }
        return candidates?.isEmpty == false
    }

    private func status(of mark: VT100ScreenMarkReading, in screen: VT100Screen) -> Status {
        guard completed(mark, in: screen) else { return .running(commandID: mark.guid) }
        return .completed(commandID: mark.guid, exitCode: mark.hasCode ? Int(mark.code) : nil)
    }

    /// Automation must not silently fall back to scrollback or an inferred
    /// output start. Reading a result also leaves the browser cursor alone.
    func markedOutput(commandID: String? = nil, failuresOnly: Bool = false,
                      includeCommand: Bool = false) -> (commandID: String, snapshot: CommandOutputSnapshot)? {
        guard let screen else { return nil }
        let mark = markedCommand(in: screen, commandID: commandID) { mark in
            failuresOnly ? mark.hasCode && mark.code != 0 : completed(mark, in: screen)
        }
        guard let mark, outputRetained(mark, in: screen) else { return nil }
        return (mark.guid, capture(screen: screen, mark: mark, includeCommand: includeCommand))
    }

    private func outputRetained(_ mark: VT100ScreenMarkReading, in screen: VT100Screen) -> Bool {
        let start = mark.outputStart
        return mark.entry != nil && start.x >= 0 && start.y >= screen.totalScrollbackOverflow()
    }

    /// A timeline selection can outlive its scrollback. Never substitute the
    /// latest command or unmarked scrollback for an expired selection.
    func select(commandID: String) -> CommandOutputSnapshot? {
        guard session?.passwordInput != true, let screen,
              let mark = markedCommand(in: screen, commandID: commandID, matching: { completed($0, in: screen) }),
              outputRetained(mark, in: screen) else { return nil }
        return snapshot(for: mark)
    }

    private func markedCommand(in screen: VT100Screen, commandID: String?,
                               matching matches: (VT100ScreenMarkReading) -> Bool) -> VT100ScreenMarkReading? {
        guard let commandID else {
            return command(in: screen.lastMarks(), direction: .older, screen: screen, matching: matches)
        }
        // Resolve against this screen only. Neither a recycled row number nor
        // a newer command may satisfy a wait pinned to an evicted command.
        let guid = UUID(uuidString: commandID)?.uuidString ?? commandID
        guard let mark = screen.promptMark(withGUID: guid), mark.hasNonEmptyCommand, matches(mark) else { return nil }
        return mark
    }

    private func completed(_ mark: VT100ScreenMarkReading, in screen: VT100Screen) -> Bool {
        if mark.hasCode { return true }
        guard mark.endDate != nil else { return false }
        // A nested prompt stamps the outer mark's end date before the outer
        // command exits. Check the live aid stack and allow aid reuse by a
        // subsequent unrelated prompt.
        guard let aid = mark.aid, screen.immutableState.openAidStack.contains(aid) else { return true }
        return screen.immutableState.nextNonDescendantPromptMark(after: mark) != nil
    }

    func latest() -> CommandOutputSnapshot? {
        guard let screen else { return nil }
        selected = nil
        if let mark = command(in: screen.lastMarks(), direction: .older, screen: screen) {
            return snapshot(for: mark)
        }
        // There are no usable command boundaries. Never assign a guessed
        // command, working directory or exit status to arbitrary scrollback.
        let range = VT100GridCoordRangeMake(0, 0, 0, screen.numberOfLines())
        return capture(screen: screen, range: range, mark: nil, truncated: screen.totalScrollbackOverflow() > 0)
    }

    func latestFailure() -> CommandOutputSnapshot? {
        guard let screen,
              let mark = command(in: screen.lastMarks(), direction: .older, screen: screen,
                                 matching: { $0.hasCode && $0.code != 0 }) else { return nil }
        return snapshot(for: mark)
    }

    func older() -> CommandOutputSnapshot? { adjacent(.older).flatMap(snapshot) }
    func newer() -> CommandOutputSnapshot? { adjacent(.newer).flatMap(snapshot) }

    /// Look behind the displayed command, even when opened from the task timeline.
    /// Never move the history cursor or use arbitrary scrollback as a baseline.
    func previousRun(of output: CommandOutputSnapshot) -> CommandOutputSnapshot? {
        guard session?.passwordInput != true, let screen, let selected,
              let command = output.command, !command.isEmpty, !output.isFallback,
              completed(selected, in: screen), outputRetained(selected, in: screen) else { return nil }
        let currentLine = screen.lineNumberRange(of: selected.entry?.interval).location
        let host = screen.remoteHost(onLine: currentLine - 1)
        var previous: CommandOutputSnapshot?
        _ = visitRecentMarks(limit: 256, before: selected) { mark, screen in
            guard mark.fullCommand?.utf8.elementsEqual(command.utf8) == true,
                  completed(mark, in: screen), outputRetained(mark, in: screen) else { return false }
            let line = screen.lineNumberRange(of: mark.entry?.interval).location
            let otherHost = screen.remoteHost(onLine: line - 1)
            guard screen.workingDirectory(onLine: line) == output.directory,
                  host?.hostname == otherHost?.hostname, host?.username == otherHost?.username else { return false }
            let candidate = capture(screen: screen, mark: mark, includeCommand: false)
            if candidate.isRemote == output.isRemote { previous = candidate }
            return true
        }
        return previous
    }

    private enum Direction { case older, newer }

    private func adjacent(_ direction: Direction) -> VT100ScreenMarkReading? {
        guard let screen, let selected, let interval = selected.entry?.interval, interval.limit >= 0,
              screen.contains(selected) else { return nil }
        let marks = direction == .older ? screen.marks(before: interval) : screen.marks(after: interval)
        return command(in: marks, direction: direction, screen: screen)
    }

    private func command(in marks: [VT100ScreenMarkReading]?, direction: Direction,
                         screen: VT100Screen,
                         matching matches: (VT100ScreenMarkReading) -> Bool = { $0.hasCode || $0.endDate != nil })
        -> VT100ScreenMarkReading? {
        var candidates = marks
        while let group = candidates, let interval = group.first?.entry?.interval, interval.limit >= 0 {
            // A return code may arrive before the next prompt supplies the
            // end date. Some shells omit the return code altogether.
            if let mark = group.first(where: { $0.isPrompt && $0.hasNonEmptyCommand && matches($0) }) {
                return mark
            }
            candidates = direction == .older ? screen.marks(before: interval) : screen.marks(after: interval)
        }
        return nil
    }

    private func snapshot(for mark: VT100ScreenMarkReading) -> CommandOutputSnapshot? {
        guard let screen, mark.entry != nil else { return nil }
        selected = mark
        return capture(screen: screen, mark: mark, includeCommand: true)
    }

    private func capture(screen: VT100Screen, mark: VT100ScreenMarkReading,
                         includeCommand: Bool) -> CommandOutputSnapshot {
        var range = screen.rangeOfOutput(forCommandMark: mark)
        // Before the next prompt the screen uses the first row after the
        // prompt mark. A multiline command can occupy additional rows.
        let start = mark.outputStart
        let overflow = screen.totalScrollbackOverflow()
        if start.x >= 0 && start.y >= overflow {
            range.start = VT100GridCoordMake(start.x, Int32(clamping: start.y - overflow))
        }
        // An inline prompt (OSC 133;P) shares a row with the last output.
        // Its mark spans the full row. The cached end preserves the column,
        // but is only valid here if both boundaries still match after reflow.
        let cached = screen.lastCommandOutputRange
        if range.end.x == 0, cached.end.x > 0, cached.end.x <= screen.width(),
           start.x >= 0, VT100GridAbsCoordEquals(cached.start, start),
           cached.end.y == overflow + Int64(range.end.y) {
            range.end.x = cached.end.x
        }
        // numberOfLinesUsed includes the empty cursor row after a final
        // newline when D has arrived but there is no next prompt yet.
        let cursorLine = screen.numberOfScrollbackLines() + screen.cursorY() - 1
        if screen.cursorX() == 1, range.end.x == 0, range.end.y == cursorLine + 1,
           screen.lastPromptMark()?.guid == mark.guid {
            range.end.y = cursorLine
        }
        return capture(screen: screen, range: range, mark: mark, truncated: start.x < 0 || start.y < overflow,
                       includeCommand: includeCommand)
    }

    private func capture(screen: VT100Screen, range: VT100GridCoordRange, mark: VT100ScreenMarkReading?,
                         truncated: Bool, includeCommand: Bool = false) -> CommandOutputSnapshot {
        let line = mark.map { screen.lineNumberRange(of: $0.entry?.interval).location }
        let remote = session?.conductor != nil ||
            session?.sshProfileStateActive == true ||
            (session?.isTmuxClient == true && session?.tmuxController?.serverIsLocal != true) ||
            containsRemoteOutput(screen: screen, range: range, mark: mark, promptLine: line)
        let duration = mark?.startDate.flatMap { start in
            mark?.endDate.map { max(0, $0.timeIntervalSince(start)) }
        }
        let output = extract(range, screen: screen, fallback: mark == nil)
        return CommandOutputSnapshot(command: includeCommand ? mark?.fullCommand : nil,
                                     directory: line.flatMap { screen.workingDirectory(onLine: $0) },
                                     isRemote: remote,
                                     exitCode: mark.flatMap { $0.hasCode ? Int($0.code) : nil },
                                     duration: duration,
                                     text: output.text,
                                     truncated: truncated || output.truncated,
                                     isFallback: mark == nil)
    }

    private func containsRemoteOutput(screen: VT100Screen, range: VT100GridCoordRange,
                                      mark: VT100ScreenMarkReading?, promptLine: Int32?) -> Bool {
        // A nested prompt can belong to an SSH session even without host
        // reports. Its text is also included in its ancestor's output.
        if let mark, let aid = mark.aid,
           mark.parentAid != nil || screen.promptMark(afterScreenMark: mark)?.ancestorAids?.contains(aid) == true {
            return true
        }
        // A local prompt may sandwich remote output between two local host
        // reports. Walk host changes backwards. The screen looks up the
        // start of the following row inclusively, and host stamps start at
        // column zero. Offset by one to avoid revisiting the same stamp.
        let last = max(promptLine ?? 0, range.end.y - (range.end.x == 0 ? 1 : 0))
        let first = max(promptLine ?? 0, last - rowLimit + 1)
        // Relative paths use the prompt's directory even when its row was
        // clipped from the captured tail.
        if let promptLine, promptLine < first, screen.remoteHost(onLine: promptLine - 1)?.isRemoteHost == true {
            return true
        }
        var line = last
        while let host = screen.remoteHost(onLine: line - 1) {
            if host.isRemoteHost { return true }
            guard let interval = host.entry?.interval else { break }
            let change = screen.lineNumberRange(of: interval).location
            guard change > first, change <= line else { return false }
            line = change - 1
        }
        return (session?.currentHost ?? screen.lastRemoteHost())?.isRemoteHost == true
    }

    private func extract(_ range: VT100GridCoordRange, screen: VT100Screen,
                         fallback: Bool) -> (text: String, truncated: Bool) {
        let width = screen.width()
        let rows = screen.numberOfLines()
        guard width > 0, rows > 0 else { return ("", false) }
        var end = range.end
        // End is exclusive. At column zero it denotes the *next* prompt.
        if end.y >= rows || end.x == 0 {
            guard end.y > 0 else { return ("", false) }
            end = VT100GridCoordMake(width, min(rows, end.y) - 1)
        }
        var start = range.start
        let first = max(0, end.y - rowLimit + 1)
        if start.y < first {
            start = VT100GridCoordMake(0, first)
        }
        guard VT100GridCoordOrder(start, end) == .orderedAscending else { return ("", false) }
        let window = VT100GridWindowedRangeMake(VT100GridCoordRange(start: start, end: end), 0, 0)
        let extractor = iTermTextExtractor(dataSource: screen)
        extractor.supportBidi = iTermPreferences.bool(forKey: kPreferenceKeyBidi)
        // Preserve indentation, join soft wraps and retain the most recent
        // output. The extractor's cap counts UTF-16 units, so also enforce a
        // byte budget without splitting the first retained UTF-8 scalar.
        var text = extractor.content(in: window,
                                     attributeProvider: nil,
                                     nullPolicy: .kiTermTextExtractorNullPolicyMidlineAsSpaceIgnoreTerminal,
                                     pad: false,
                                     includeLastNewline: false,
                                     trimTrailingWhitespace: false,
                                     cappedAtSize: Int32(byteLimit + 1),
                                     truncateTail: false,
                                     continuationChars: nil,
                                     coords: nil,
                                     deduplicateDECDHL: true) as? String ?? ""
        let clipped = start.y != range.start.y || text.utf16.count > byteLimit
        if fallback {
            while text.last == "\n" { text.removeLast() }
        }
        if text.utf8.count <= byteLimit { return (text, clipped) }
        let suffix = text.utf8.suffix(byteLimit).drop(while: { ($0 & 0xc0) == 0x80 })
        return (String(decoding: suffix, as: UTF8.self), true)
    }
}
