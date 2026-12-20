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
                                 failuresOnly: true) else { return nil }
        return snapshot(for: mark)
    }

    func older() -> CommandOutputSnapshot? { adjacent(.older).flatMap(snapshot) }
    func newer() -> CommandOutputSnapshot? { adjacent(.newer).flatMap(snapshot) }

    private enum Direction { case older, newer }

    private func adjacent(_ direction: Direction) -> VT100ScreenMarkReading? {
        guard let screen, let selected, let interval = selected.entry?.interval, interval.limit >= 0,
              screen.contains(selected) else { return nil }
        let marks = direction == .older ? screen.marks(before: interval) : screen.marks(after: interval)
        return command(in: marks, direction: direction, screen: screen)
    }

    private func command(in marks: [VT100ScreenMarkReading]?, direction: Direction,
                         screen: VT100Screen, failuresOnly: Bool = false) -> VT100ScreenMarkReading? {
        var candidates = marks
        while let group = candidates, let interval = group.first?.entry?.interval, interval.limit >= 0 {
            // A return code may arrive before the next prompt supplies the
            // end date. Some shells omit the return code altogether.
            if let mark = group.first(where: {
                guard $0.isPrompt, $0.hasNonEmptyCommand else { return false }
                return failuresOnly ? $0.hasCode && $0.code != 0 : $0.hasCode || $0.endDate != nil
            }) {
                return mark
            }
            candidates = direction == .older ? screen.marks(before: interval) : screen.marks(after: interval)
        }
        return nil
    }

    private func snapshot(for mark: VT100ScreenMarkReading) -> CommandOutputSnapshot? {
        guard let screen, mark.entry != nil else { return nil }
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
        selected = mark
        return capture(screen: screen, range: range, mark: mark, truncated: start.x < 0 || start.y < overflow)
    }

    private func capture(screen: VT100Screen, range: VT100GridCoordRange, mark: VT100ScreenMarkReading?,
                         truncated: Bool) -> CommandOutputSnapshot {
        let line = mark.map { screen.lineNumberRange(of: $0.entry?.interval).location }
        let remote = session?.conductor != nil ||
            session?.sshProfileStateActive == true ||
            (session?.isTmuxClient == true && session?.tmuxController?.serverIsLocal != true) ||
            containsRemoteOutput(screen: screen, range: range, mark: mark, promptLine: line)
        let duration = mark?.startDate.flatMap { start in
            mark?.endDate.map { max(0, $0.timeIntervalSince(start)) }
        }
        let output = extract(range, screen: screen, fallback: mark == nil)
        return CommandOutputSnapshot(command: mark?.fullCommand,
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
