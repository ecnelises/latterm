import AppKit

extension PseudoTerminal: iTermToolbeltViewDelegate {
    public func toolbeltUpdateMouseCursor() {
        currentSession()?.textview?.updateCursor(NSApp.currentEvent)
    }

    public func toolbeltInsertText(_ text: String) {
        let session = currentSession()
        session?.textview?.insertText(text)
        session?.takeFocus()
    }

    public func toolbeltCurrentHost() -> VT100RemoteHostReading? { currentSession()?.currentHost }
    public func toolbeltCurrentSessionGUID() -> String? { currentSession()?.guid }
    public func toolbeltNamedMarks() -> [iTermGenericNamedMarkReading]? { currentSession()?.namedMarks() }
    public func toolbeltLastCommandMark() -> VT100ScreenMarkReading? { currentSession()?.screen.lastCommandMark() }

    public func toolbeltDidSelect(_ mark: iTermMarkProtocol) {
        let session = currentSession()
        session?.scroll(toMark: mark)
        session?.takeFocus()
    }

    public func toolbeltDidSelectNamedMark(_ mark: iTermGenericNamedMarkReading) {
        let session = currentSession()
        session?.scroll(toNamedMark: mark)
        session?.takeFocus()
    }

    public func toolbeltCurrentSessionHasGuid(_ guid: String) -> Bool { currentSession()?.guid == guid }

    public func toolbeltOpenAdvancedPaste(with text: String, escaping: iTermSendTextEscaping) {
        currentSession()?.openAdvancedPaste(withText: text, escaping: escaping)
    }

    public func toolbeltOpenComposer(with text: String, escaping: iTermSendTextEscaping) {
        currentSession()?.openComposer(with: text, escaping: escaping)
    }

    @objc(addNamedMark:)
    func addNamedMark(_ sender: Any?) {
        guard let window, let session = currentSession() else { return }
        BookmarkDialogViewController.show(window: window) { [weak session] name in
            session?.saveScrollPosition(withName: name)
        }
    }

    public func toolbeltAddNamedMark() { addNamedMark(nil) }

    public func toolbeltRemoveNamedMark(_ mark: iTermGenericNamedMarkReading) {
        currentSession()?.removeNamedMark(mark)
    }

    public func toolbeltRenameNamedMark(_ mark: iTermGenericNamedMarkReading, to newName: String?) {
        guard let session = currentSession() else { return }
        if let newName {
            session.renameMark(mark, to: newName)
        } else if let window {
            BookmarkDialogViewController.show(window: window, defaultName: mark.name ?? "") { [weak session] name in
                session?.renameMark(mark, to: name)
            }
        }
    }

    public func toolbeltSnippetTags() -> [String]? { currentSnippetTags() }

    public func toolbeltMakeCurrentSessionFirstResponder() {
        window?.makeFirstResponder(currentSession()?.mainResponder)
        currentTab()?.recheckBlur()
    }

    public func toolbeltWindowContainsSession(withGUID guid: String) -> Bool {
        allSessions()?.contains { $0.guid == guid || $0.peerPort?.containsPeer(guid: guid) == true } == true
    }
}
