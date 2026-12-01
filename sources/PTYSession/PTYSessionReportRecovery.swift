import Foundation

@objc enum PTYSessionReportKind: Int {
    case mouse, resize

    var identifier: String { self == .mouse ? "TurnOffMouseReportingOnHostChange" : "TurnOffDEC2048OnHostChange" }
    var preference: String { "NoSync" + identifier }
    var suppressed: Bool {
        switch self {
        case .mouse: return iTermAdvancedSettingsModel.noSyncNeverAskAboutMouseReportingFrustration()
        case .resize: return iTermAdvancedSettingsModel.noSyncNeverAskAboutDEC2048Frustration()
        }
    }

    func disable(in terminal: VT100Terminal) {
        switch self {
        case .mouse: terminal.mouseMode = .MOUSE_REPORTING_NONE
        case .resize: terminal.sendResizeNotifications = false
        }
    }
}

/// Detects a report echoed as text after a remote program exits without
/// restoring the terminal's reporting modes.
@objc final class PTYSessionReportRecovery: NSObject {
    @objc var mouseReportingAllowed = false
    private let screen: VT100Screen
    private let expect: iTermExpect
    private let announcements: PTYSessionAnnouncementCoordinator
    private var pending: iTermExpectation?

    @objc(initWithScreen:expect:announcements:)
    init(screen: VT100Screen, expect: iTermExpect, announcements: PTYSessionAnnouncementCoordinator) {
        self.screen = screen
        self.expect = expect
        self.announcements = announcements
    }

    /// Returns true when the caller should synchronize its expectations with the screen.
    @objc(observeReport:kind:)
    func observe(_ data: Data, kind: PTYSessionReportKind) -> Bool {
        if kind == .mouse && (!iTermAdvancedSettingsModel.autodetectMouseReportingStuck() || kind.suppressed ||
                              announcements.hasAnnouncement(withIdentifier: kind.identifier)) {
            return false
        }
        var previous = Data()
        if let pending {
            if let deadline = pending.deadline, deadline.timeIntervalSinceNow > 0,
               let bytes = pending.userData as? Data { previous = bytes }
            expect.cancelExpectation(pending)
            self.pending = nil
        }
        let suffix = Self.echoSuffix(previous: previous, report: data)
        if let text = String(data: suffix, encoding: .utf8), text.utf16.count > 6 {
            let regex = (text as NSString).it_escapedForRegex()
            DLog("Watch for echoed terminal report \(regex)")
            pending = expect.expectRegularExpression(regex, after: nil, deadline: Date(timeIntervalSinceNow: 0.1),
                                                     willExpect: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.didDetect(kind) }
            }
            pending?.userData = suffix
        }
        return true
    }

    static func echoSuffix(previous: Data, report: Data) -> Data {
        // Shell line editors typically swallow ESC and the following two bytes.
        var text = previous
        var skip = 0
        for byte in report {
            if byte == 0x1b { skip = 3 }
            if skip > 0 {
                skip -= 1
            } else if byte >= 0x20 {
                text.append(byte)
            }
        }
        return Data(text.suffix(32))
    }

    private func didDetect(_ kind: PTYSessionReportKind) {
        guard !kind.suppressed else { return }
        screen.performBlock(joinedThreads: { terminal, _, _ in
            guard let terminal else { return }
            if kind == .mouse {
                guard self.mouseReportingAllowed, terminal.mouseMode != .MOUSE_REPORTING_NONE else { return }
            } else if !terminal.sendResizeNotifications {
                return
            }
            self.disableOrOffer(kind, in: terminal)
        })
    }

    @objc(disableOrOffer:inTerminal:)
    func disableOrOffer(_ kind: PTYSessionReportKind, in terminal: VT100Terminal) {
        let defaults = iTermUserDefaults.userDefaults()
        if let saved = defaults.object(forKey: kind.preference) {
            if (saved as? NSNumber)?.boolValue == true { kind.disable(in: terminal) }
            return
        }
        guard !announcements.hasAnnouncement(withIdentifier: kind.identifier) else { return }
        let mode = kind == .mouse ? "mouse" : "resize"
        let title = "Looks like \(mode) reporting was left on when an ssh session ended unexpectedly or an app misbehaved. Turn it off?"
        let announcement = iTermAnnouncementViewController.announcement(withTitle: title, style: .question,
                                                                        withActions: ["_Yes", "Always", "Never"]) {
            [weak self] selection in
            switch selection {
            case 0, 1:
                if selection == 1 { defaults.set(true, forKey: kind.preference) }
                self?.screen.performBlock(joinedThreads: { terminal, _, _ in
                    if let terminal { kind.disable(in: terminal) }
                })
            case 2: defaults.set(false, forKey: kind.preference)
            default: break
            }
        }
        announcements.queueAnnouncement(announcement, identifier: kind.identifier)
    }
}
