import AppKit

extension PTYSession {
    @objc var hasSavedScrollPosition: Bool {
        screen.lastMark() != nil
    }

    @objc func jumpToSavedScrollPosition() {
        guard let interval = screen.lastMark()?.entry?.interval else {
            DLog("Cannot jump to a saved scroll position without an interval")
            NSSound.beep()
            return
        }
        let range = screen.lineNumberRange(of: interval)
        guard range.location >= 0 else {
            DLog("Cannot jump to a negative saved scroll position")
            NSSound.beep()
            return
        }
        currentMarkOrNotePosition = interval
        let offset = Int64(range.location) + screen.totalScrollbackOverflow()
        textview?.scroll(toAbsoluteOffset: offset, height: screen.height())
        textview?.highlightMark(onLine: VT100GridRangeMax(range), hasErrorCode: false)
    }

    @objc(updateNavigationPositionForMark:)
    func updateNavigationPosition(for mark: IntervalTreeImmutableObject?) {
        guard let mark, mark is VT100ScreenMark || mark is PTYAnnotation else { return }
        currentMarkOrNotePosition = mark.entry?.interval
    }

    @objc func nextMark() {
        guard !modeHandler.nextMark() else { return }
        navigate(toNeighbor: { screen.marks(after: $0)?.first },
                 orEdge: { screen.firstMarks()?.first }, wrapIndicator: kiTermIndicatorWrapToTop)
    }

    @objc func previousMark() {
        guard !modeHandler.previousMark() else { return }
        navigate(toNeighbor: { screen.marks(before: $0)?.first },
                 orEdge: { screen.lastMarks()?.first }, wrapIndicator: kiTermIndicatorWrapToBottom)
    }

    @objc func nextAnnotation() {
        navigate(toNeighbor: { screen.annotations(after: $0)?.first },
                 orEdge: { screen.firstAnnotations()?.first }, wrapIndicator: kiTermIndicatorWrapToTop)
    }

    @objc func previousAnnotation() {
        navigate(toNeighbor: { screen.annotations(before: $0)?.first },
                 orEdge: { screen.lastAnnotations()?.first }, wrapIndicator: kiTermIndicatorWrapToBottom)
    }

    private func navigate(toNeighbor neighbor: (Interval) -> IntervalTreeImmutableObject?,
                          orEdge edge: () -> IntervalTreeImmutableObject?, wrapIndicator: String) {
        let destination: IntervalTreeImmutableObject
        if let position = currentMarkOrNotePosition, let adjacent = neighbor(position) {
            destination = adjacent
        } else if let boundary = edge() {
            destination = boundary
            if currentMarkOrNotePosition != nil {
                textview?.beginFlash(wrapIndicator)
            }
        } else {
            return
        }

        currentMarkOrNotePosition = destination.entry?.interval
        let range = screen.lineNumberRange(of: currentMarkOrNotePosition)
        if (destination as? VT100ScreenMark)?.firstLineOfCommand != nil {
            textview?.scrollLineNumberRange(toTop: range)
        } else {
            textview?.scrollLineNumberRange(intoView: range)
        }
        highlightMarkOrNote(destination)
    }

    @objc func highlightMarkOrNote(_ object: IntervalTreeImmutableObject?) {
        if let mark = object as? iTermMark {
            let hasError = (mark as? VT100ScreenMark).map { $0.code != 0 } ?? false
            let range = screen.lineNumberRange(of: mark.entry?.interval)
            textview?.highlightMark(onLine: VT100GridRangeMax(range), hasErrorCode: hasError)
        } else if let delegate = (object as? PTYAnnotation)?.delegate {
            delegate.setNoteHidden(false)
            delegate.highlight()
        }
    }

    @objc(scrollToMark:)
    func scroll(toMark mark: iTermMarkProtocol) {
        guard let interval = mark.entry?.interval, screen.contains(mark) else { return }
        let range = screen.lineNumberRange(of: interval)
        textview?.scrollLineNumberRange(intoView: range)
        highlightMarkOrNote(mark)
    }

    @objc(scrollToNamedMark:)
    func scroll(toNamedMark mark: iTermGenericNamedMarkReading) {
        if let screenMark = mark as? VT100ScreenMarkReading {
            scroll(toMark: screenMark)
        }
    }

    @objc(scrollToMarkWithGUID:)
    func scrollToMark(withGUID guid: String) {
        if let mark = screen.namedMark(withGUID: guid) {
            scroll(toMark: mark)
        }
    }

    @objc(revealPromptMarkWithID:)
    func revealPromptMark(withID guid: String) {
        guard let mark = screen.promptMark(withGUID: guid) else { return }
        scroll(toMark: mark)
        guard let textview else { return }
        let range = screen.lineNumberRange(of: mark.entry?.interval)
        textview.highlightMark(onLine: range.location, hasErrorCode: mark.code != 0)
        let point = textview.point(for: VT100GridCoordMake(0, range.location))
        _ = textview.showCommandInfo(forMark: mark, at: textview.convert(point, to: nil))
    }
}
