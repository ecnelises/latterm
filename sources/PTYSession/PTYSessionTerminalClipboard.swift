import AppKit

@MainActor
@objc(TerminalClipboardCapture)
final class TerminalClipboardCapture: NSObject {
    private struct Capture {
        let destination: NSPasteboard.Name
        var data = Data()
    }

    private let limit: Int
    private let allowed: () -> Bool
    private let write: (NSPasteboard.Name, Data) -> Void
    private var capture: Capture?

    init(limit: Int, allowed: @escaping () -> Bool, write: @escaping (NSPasteboard.Name, Data) -> Void) {
        self.limit = limit
        self.allowed = allowed
        self.write = write
    }

    @objc(initWithOwner:)
    convenience init(owner: PTYSession) {
        self.init(limit: 100 * 1024 * 1024, allowed: iTermPreferences.allowClipboardAccessFromTerminal) {
            [weak owner] destination, data in
            let pasteboard = NSPasteboard(name: destination)
            pasteboard.declareTypes([.string], owner: owner)
            pasteboard.setData(data, forType: .string)
            if destination == .find {
                iTermFindPasteboard.sharedInstance().updateObservers(owner, internallyGenerated: true)
            }
        }
    }

    @objc(beginTerminalCopy:)
    func begin(_ name: String) {
        guard allowed() else {
            capture = nil
            return
        }
        let destination: NSPasteboard.Name
        switch name {
        case "find": destination = .find
        case "font": destination = .font
        default: destination = .general
        }
        capture = Capture(destination: destination)
    }

    @objc(appendData:)
    func append(_ data: Data) {
        guard let count = capture?.data.count else { return }
        guard allowed() else {
            capture = nil
            return
        }
        // Publish the prefix at the limit and discard the chunk that did not fit.
        guard data.count <= limit - count else {
            finish()
            return
        }
        capture?.data.append(data)
    }

    @objc func finish() {
        let completed = capture
        capture = nil
        guard let completed, allowed() else { return }
        write(completed.destination, completed.data)
    }
}

extension PTYSession {
    @objc(didAttemptTerminalClipboardAccess)
    func didAttemptTerminalClipboardAccess() {
        textview?.didCopyToPasteboardWithControlSequence()
        guard !iTermPreferences.allowClipboardAccessFromTerminal(),
              !iTermAdvancedSettingsModel.noSyncSuppressClipboardAccessDeniedWarning() else { return }
        let identifier = "ClipboardAccessDenied"
        let announcements = swiftState.announcementCoordinator
        guard !announcements.hasAnnouncement(withIdentifier: identifier) else { return }
        let notice = "The terminal attempted to access the clipboard but it was denied. Enable clipboard access in “Settings > General > Selection > Applications in terminal may access clipboard”."
        let announcement = iTermAnnouncementViewController.announcement(withTitle: notice, style: .warning,
                                                                        withActions: ["_Open Settings", "Don't Show This Again"]) { selection in
            if selection == 0 {
                PreferencePanel.sharedInstance().openToPreference(withKey: kPreferenceKeyAllowClipboardAccessFromTerminal)
            } else if selection == 1 {
                iTermAdvancedSettingsModel.setNoSyncSuppressClipboardAccessDeniedWarning(true)
            }
        }
        announcements.queueAnnouncement(announcement, identifier: identifier)
    }

    @objc(copyTerminalString:)
    func copyTerminalString(_ string: String) {
        didAttemptTerminalClipboardAccess()
        guard iTermPreferences.allowClipboardAccessFromTerminal() else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(string, forType: .string)
    }
}
