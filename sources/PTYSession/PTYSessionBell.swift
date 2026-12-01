import Cocoa

@objc protocol PTYSessionBellOutput: AnyObject {
    var lastFocusReportDate: Date? { get }
    var lastNonFocusReportingWrite: Date? { get }
    func setSuppressAllOutput(_ suppress: Bool)
    @objc(offerToTurnOffFocusReportingRespectingSavedPreference:)
    func offerToTurnOffFocusReporting(_ terminal: VT100Terminal?)
}

/// Samples the interval between BELs, and owns the lifetime of the silence offer.
@objc final class PTYSessionBell: NSObject {
    private static let identifier = "Annoying Bell Announcement Identifier"
    private static let silenceAutomatically = "NoSyncSilenceAnnoyingBellAutomatically"
    // Keep the spelling used by existing defaults.
    private static let suppressOffer = "NoSyncSuppressAnnyoingBellOffer"

    private weak var output: PTYSessionBellOutput?
    private let announcements: PTYSessionAnnouncementCoordinator
    private let defaults: UserDefaults
    private let clock: () -> TimeInterval
    private var ignoreUntil: TimeInterval = 0
    private var declinedAt: TimeInterval = 0
    private var lastSample: TimeInterval = 0
    private var average: TimeInterval?

    @objc(initWithOutput:announcements:)
    convenience init(output: PTYSessionBellOutput, announcements: PTYSessionAnnouncementCoordinator) {
        self.init(output: output, announcements: announcements, defaults: iTermUserDefaults.userDefaults(),
                  clock: { Date.timeIntervalSinceReferenceDate })
    }

    init(output: PTYSessionBellOutput, announcements: PTYSessionAnnouncementCoordinator,
         defaults: UserDefaults, clock: @escaping () -> TimeInterval) {
        self.output = output
        self.announcements = announcements
        self.defaults = defaults
        self.clock = clock
    }

    @objc func didResumeOutput() {
        // A resumed PTY can still contain bells in flight.
        ignoreUntil = clock() + 5
    }

    @objc(shouldIgnoreAudible:visible:)
    func shouldIgnore(audible: Bool, visible: Bool) -> Bool {
        let now = clock()
        if now < ignoreUntil { return true }
        let interval = now - lastSample
        guard interval >= 0.01 else { return false }
        lastSample = now

        let alpha = 0.95
        if let previous = average {
            average = interval > 1 ? 20 * alpha : previous * alpha + interval * (1 - alpha)
        } else {
            average = 20
        }
        DLog("Bell. dt=\(interval) rate=\(String(describing: average))")
        let existing = announcements.announcement(withIdentifier: Self.identifier)
        existing?.setTimeout(10)
        if let average, average < 0.02 {
            if defaults.bool(forKey: Self.silenceAutomatically) {
                ignoreUntil = now + 60
                return true
            }
            if existing == nil, now - declinedAt > 10, !defaults.bool(forKey: Self.suppressOffer),
               audible || visible {
                offerToSilence(audible: audible, at: now)
            }
        }

        if let output, let focus = output.lastFocusReportDate, let write = output.lastNonFocusReportingWrite,
           now - focus.timeIntervalSinceReferenceDate < 0.1,
           now - write.timeIntervalSinceReferenceDate >= 0.1 {
            DispatchQueue.main.async { [weak output] in output?.offerToTurnOffFocusReporting(nil) }
        }
        return false
    }

    private enum Action {
        case silence, suppressOutput, suppressOffer, silenceAutomatically

        var title: String {
            switch self {
            case .silence: return "_Silence Bell Temporarily"
            case .suppressOutput: return "Suppress _All Output"
            case .suppressOffer: return "Don't Offer Again"
            case .silenceAutomatically: return "Silence Automatically"
            }
        }
    }

    private func offerToSilence(audible: Bool, at time: TimeInterval) {
        let title = audible ? "The bell is ringing a lot. Silence it?" :
                              "The bell is ringing a lot. Want to suppress all output until things calm down?"
        let actions: [Action] = audible ? [.silence, .suppressOutput, .suppressOffer, .silenceAutomatically] :
                                          [.suppressOutput, .suppressOffer]
        let announcement = iTermAnnouncementViewController.announcement(withTitle: title, style: .question,
                                                                        withActions: actions.map(\.title)) {
            [weak self] selection in
            guard let self else { return }
            average = nil
            if selection == -1 {
                declinedAt = clock()
            }
            guard actions.indices.contains(Int(selection)) else { return }
            switch actions[Int(selection)] {
            case .silence:
                ignoreUntil = time + 60
            case .suppressOutput:
                output?.setSuppressAllOutput(true)
            case .suppressOffer:
                defaults.set(true, forKey: Self.suppressOffer)
            case .silenceAutomatically:
                defaults.set(true, forKey: Self.silenceAutomatically)
            }
        }
        announcement.setTimeout(10)
        announcements.queueAnnouncement(announcement, identifier: Self.identifier)
    }
}
