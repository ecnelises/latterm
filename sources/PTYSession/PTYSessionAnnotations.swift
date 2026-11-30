import AppKit

extension PTYSession {
    @objc func addAnnotationAtCursor() {
        screen.performBlock(joinedThreads: { [self] _, _, _ in
            let width = screen.width()
            let cursorX = screen.cursorX() - 1
            let cursorY = screen.cursorY() - 1
            let line = cursorY + screen.numberOfScrollbackLines()
            var range = VT100GridCoordRangeMake(0, line, width, line)

            // Prefer a match under the cursor, then the one after it, then the one before it.
            if let textview, cursorY >= 0, cursorY < screen.height() {
                for x in [cursorX, cursorX + 1, cursorX - 1] where x >= 0 && x < width {
                    var match = VT100GridWindowedRange()
                    _ = textview.smartSelect(atX: x, y: line, to: &match, ignoringNewlines: false,
                                             actionRequired: false, respectDividers: false)
                    let trimmed = textview.range(byTrimmingNullsFrom: match.coordRange, trimSpaces: true)
                    if VT100GridCoordRangeLength(trimmed, width) > 0 {
                        range = trimmed
                        break
                    }
                }
            }
            screen.addNote(PTYAnnotation(), in: range, focus: true, visible: true)
        })
    }

    @objc func toggleAnnotationVisibility() {
        let range = VT100GridCoordRangeMake(0, 0, screen.width(), screen.height() + screen.numberOfScrollbackLines())
        let annotations = screen.annotations(in: range) ?? []
        let shouldHide = annotations.contains { annotation in
            // A note awaiting its view has the same visibility as a newly created note.
            (annotation.delegate as? NSViewController)?.view.isHidden != true
        }
        for annotation in annotations {
            annotation.delegate?.setNoteHidden(shouldHide)
        }
        updateMetalForOverlays()
    }

    @objc func updateMetalForOverlays() {
        delegate?.sessionUpdateMetalAllowed()
        updateWrapperAlpha(forMetalEnabled: view?.useMetal == true)
    }
}
