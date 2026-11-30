import Foundation

/// Grid ranges used by the session's command-selection and cursor-placement actions.
@objc final class PTYSessionCommandSelection: NSObject {
    private let screen: VT100Screen

    // The execution callback includes the whole command even when the cursor
    // was in the middle of it. Absolute coordinates survive scrollback overflow.
    @objc var executedCommandRange = VT100GridAbsCoordRangeMake(-1, -1, -1, -1)

    @objc(initWithScreen:)
    init(screen: VT100Screen) {
        self.screen = screen
    }

    @objc var isAtShellPrompt: Bool { screen.commandRange().start.x >= 0 }

    @objc var currentCommand: String? {
        let range = screen.commandRange()
        guard range.start.x >= 0 else { return nil }
        return screen.command(in: range)
    }

    @objc var currentCommandUpToCursor: String? {
        var range = screen.commandRange()
        guard range.start.x >= 0 else { return nil }
        range.end = VT100GridCoordMake(screen.cursorX(), screen.cursorY() - 1 + screen.numberOfScrollbackLines())
        return screen.command(in: range)
    }

    @objc var rangeOfLastCommandOutput: VT100GridAbsCoordRange {
        let start = screen.startOfRunningCommandOutput
        let firstVisibleGridLine = screen.totalScrollbackOverflow() + Int64(screen.numberOfScrollbackLines())
        let cursor = VT100GridAbsCoordMake(screen.cursorX() - 1, firstVisibleGridLine + Int64(screen.cursorY()) - 1)
        let range: VT100GridAbsCoordRange
        if isAtShellPrompt || start.x == -1 || (cursor.y == start.y && cursor.x == 0) {
            DLog("Selecting cached command output")
            range = screen.lastCommandOutputRange
        } else {
            DLog("Selecting output of the running command")
            range = VT100GridAbsCoordRange(start: start, end: cursor)
        }
        let extractor = iTermTextExtractor(dataSource: screen)
        return extractor.rangeByTrimmingWhitespace(from: range, leading: false, trailing: .oneLine)
    }

    @objc var rangeOfCurrentCommand: VT100GridAbsCoordRange {
        let atPrompt = isAtShellPrompt
        let range = atPrompt
            ? VT100GridAbsCoordRangeFromCoordRange(screen.extendedCommandRange(), screen.totalScrollbackOverflow())
            : executedCommandRange
        let extractor = iTermTextExtractor(dataSource: screen)
        return extractor.rangeByTrimmingWhitespace(from: range, leading: true, trailing: atPrompt ? .all : .oneLine)
    }

    @objc var subSelectionsOfCurrentCommand: [iTermSubSelection] {
        let range = rangeOfCurrentCommand
        guard range.start.x >= 0 else { return [] }
        // Continuation prompts and right prompts belong to the unfinished
        // prompt mark until the shell reports command execution.
        let mark = isAtShellPrompt ? screen.lastPromptMark() : screen.lastCommandMark()
        return iTermSubSelection.subSelections(in: range, excluding: mark?.excludedSubranges, width: screen.width())
    }

    @objc var canSelectOutputOfLastCommand: Bool { screen.lastCommandOutputRange.start.x >= 0 }

    @objc var canSelectCurrentCommand: Bool {
        isAtShellPrompt || (executedCommandRange.start.x >= 0 &&
                            executedCommandRange.start.y >= screen.totalScrollbackOverflow())
    }

    @objc(shouldPlaceCursorAt:verticalOk:)
    func shouldPlaceCursor(at coord: VT100GridCoord, verticalOK: UnsafeMutablePointer<ObjCBool>) -> Bool {
        let lines = screen.numberOfLines()
        guard coord.y >= lines - screen.height(), coord.y < lines,
              coord.x >= 0, coord.x < screen.width() else { return false }
        let command = screen.commandRange()
        if command.start.x < 0 {
            verticalOK.pointee = ObjCBool(screen.terminalSoftAlternateScreenMode())
            return true
        }
        verticalOK.pointee = false
        return VT100GridCoordOrder(VT100GridCoordRangeMin(command), coord) != .orderedDescending
    }
}
