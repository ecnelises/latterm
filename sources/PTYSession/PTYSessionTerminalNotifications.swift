import AppKit

enum TerminalNotificationPayload {
    case plain(String)
    case rich(title: String?, message: String, subtitle: String?, image: String?)

    init(message: String, rich: Bool) {
        guard rich else {
            self = .plain(message)
            return
        }
        var fields = [String: String]()
        for field in message.components(separatedBy: ";") {
            guard let pair = (field as NSString).keyValuePair(), let key = pair.firstObject as String? else { continue }
            // Duplicate fields use the final occurrence, including a final undecodable value.
            fields[key] = pair.secondObject?.byBase64DecodingString(withEncoding: String.Encoding.utf8.rawValue)
        }
        self = .rich(title: fields["title"], message: fields["message"] ?? "", subtitle: fields["subtitle"],
                     image: fields["image"]?.trimmingTrailingCharacters(from: .whitespacesAndNewlines))
    }

    /// A notification trigger can run even when the profile suppresses system notifications.
    func deliver(trigger: (([String]) -> Void)?, shouldPost: () -> Bool, post: (Self) -> Void) {
        if let trigger {
            switch self {
            case .plain(let message):
                trigger([message])
            case .rich(let title, let message, let subtitle, _):
                trigger([title, message, subtitle].compactMap { $0 }.filter { !$0.isEmpty })
            }
        }
        if shouldPost() { post(self) }
    }
}

extension PTYSession {
    private var suppressesForegroundSessionNotifications: Bool {
        iTermProfilePreferences.bool(forKey: KEY_SUPPRESS_ALERTS_IN_ACTIVE_SESSION, inProfile: profile ?? [:]) &&
            delegate?.sessionIsActive(inTab: self) == true &&
            delegate?.sessionBelongsToVisibleTab() == true &&
            view?.window?.isKeyWindow == true
    }

    @objc var shouldPostBackgroundSessionNotification: Bool {
        guard screen.config?.postUserNotifications == true, !shortLivedSingleUse,
              !suppressesForegroundSessionNotifications else { return false }
        guard delegate?.sessionBelongsToVisibleTab() == true, NSApp.isActive,
              let window = view?.window else { return true }
        return !(window.isMainWindow || window.isKeyWindow)
    }

    @objc(postTerminalNotification:rich:triggers:)
    func postTerminalNotification(_ message: String, rich: Bool, triggers: EventTriggerEvaluator?) {
        handleTerminalNotification(message, rich: rich, triggers: triggers) {
            guard !self.suppressesForegroundSessionNotifications else {
                DLog("Terminal notification suppressed for active session")
                return false
            }
            return iTermProfilePreferences.bool(forKey: KEY_SEND_TERMINAL_GENERATED_ALERT, inProfile: self.profile ?? [:])
        }
    }

    func handleTerminalNotification(_ message: String, rich: Bool, triggers: EventTriggerEvaluator?, shouldPost: () -> Bool) {
        let payload = TerminalNotificationPayload(message: message, rich: rich)
        let trigger = triggers?.hasNotificationPostedTrigger == true ? triggers?.notificationPosted(messages:) : nil
        payload.deliver(trigger: trigger, shouldPost: shouldPost) { payload in
            _ = delegate?.realParentWindow()?.incrementBadge()
            let notifications = iTermNotificationController.sharedInstance()
            switch payload {
            case .rich(let title, let body, let subtitle, let image):
                _ = notifications?.notifyRich(title, withSubtitle: subtitle, withDescription: body, withImage: image,
                                              windowIndex: screenWindowIndex(), tabIndex: screenTabIndex(), viewIndex: screenViewIndex())
            case .plain(let message):
                let body: String
                if iTermAdvancedSettingsModel.simpleNotifications() {
                    body = message
                } else {
                    let format = NSLocalizedString("Session “%@” in tab #%d: %@", comment: "User notification")
                    body = String(format: format, name.removingHTMLFromTabTitleIfNeeded(), delegate?.tabNumber() ?? 0, message)
                }
                _ = notifications?.notify(NSLocalizedString("Alert", comment: "User notification"), withDescription: body,
                                          windowIndex: screenWindowIndex(), tabIndex: screenTabIndex(), viewIndex: screenViewIndex())
            }
        }
    }
}
