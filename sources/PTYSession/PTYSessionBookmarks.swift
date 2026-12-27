import Foundation

extension PTYSession {
    @objc(saveScrollPositionWithName:)
    func saveScrollPosition(withName name: String?) {
        screen.performBlock(joinedThreads: { _, state, _ in
            // Apply pending scrollback overflow before reading the viewport position.
            _ = self.textview?.refresh()
            let line = self.textview?.absoluteScrollPosition ?? 0
            let mark = VT100ScreenMark()
            mark.name = name
            guard state.addMark(mark, onLine: line, singleLine: false) != nil else {
                self.currentMarkOrNotePosition = nil
                return
            }
            // The display copy has no entry until the next screen synchronization.
            self.currentMarkOrNotePosition = mark.entry?.interval
            if name != nil {
                state.addBookmarkAnnotation(for: mark)
            }
        })
    }

    @objc(renameMark:to:)
    func renameMark(_ genericMark: iTermGenericNamedMarkReading, to name: String?) {
        guard let mark = genericMark as? VT100ScreenMarkReading else { return }
        screen.performBlock(joinedThreads: { _, state, _ in
            guard let original = mark.progenitor() as? VT100ScreenMark else { return }
            if name == nil, original.firstLineOfCommand == nil, !original.isPrompt {
                state.removeNamedMark(original)
                return
            }
            state.setName(name, for: original)
        })
    }
}
