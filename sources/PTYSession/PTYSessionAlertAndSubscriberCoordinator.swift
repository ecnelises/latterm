//
//  PTYSessionAlertAndSubscriberCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 7) to isolate offscreen mark alert state,
//  profile-change dirty tracking, content subscriber management, and text-view
//  file-drop / localhost / selected-text / custom-button helpers.
//

import Cocoa

@objc final class PTYSessionAlertAndSubscriberCoordinator: NSObject {
    private weak var session: PTYSession?

    @objc var alertOnMarksInOffscreenSessions: Bool
    @objc var temporarilySuspendOffscreenMarkAlerts: Bool = false
    @objc var profileDidChange: Bool = false

    private let subscribers = NSMutableArray()
    @objc var contentSubscribers: NSMutableArray { subscribers }

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        self.alertOnMarksInOffscreenSessions = iTermPreferences.bool(
            forKey: kPreferenceKeyAlertOnMarksInOffscreenSessions
        )
        super.init()
    }

    // MARK: - Pure Helpers

    static func customButtonEscapeSequence(for code: Int32) -> String {
        return "\u{1b}[?1337;\(code)~"
    }

    static func joinedDroppedFilenames(_ filenames: [String]) -> String {
        return filenames.joined(separator: " ")
    }

    static func isOnLocalhost(hostExists: Bool, hostIsLocalhost: Bool) -> Bool {
        return !hostExists || hostIsLocalhost
    }

    // MARK: - Offscreen Mark Alerts

    @objc func alertOnMarksInOffscreenSessionsDidChange() {
        alertOnMarksInOffscreenSessions = iTermPreferences.bool(
            forKey: kPreferenceKeyAlertOnMarksInOffscreenSessions
        )
        session?.sync()
    }

    @objc func syncIfAlertingOnOffscreenMarks() {
        if alertOnMarksInOffscreenSessions {
            session?.sync()
        }
    }

    @objc func enableOffscreenMarkAlertsIfNeeded() {
        if temporarilySuspendOffscreenMarkAlerts {
            temporarilySuspendOffscreenMarkAlerts = false
            session?.sync()
        }
    }

    // MARK: - Content Subscribers

    @objc(addContentSubscriber:)
    func addContentSubscriber(_ subscriber: AnyObject) {
        subscribers.add(subscriber)
        session?.sync()
    }

    @objc(removeContentSubscriber:)
    func removeContentSubscriber(_ subscriber: AnyObject) {
        subscribers.remove(subscriber)
        session?.sync()
    }

    // MARK: - Text View Helpers

    @objc(textViewPasteFiles:)
    func textViewPasteFiles(_ filenames: [String]) -> Bool {
        let swifty = iTermAdvancedSettingsModel.fileDropCoprocess() ?? ""
        if swifty.isEmpty {
            return false
        }
        guard let session,
              let scope = session.genericScope.copy() as? iTermVariableScope else {
            return false
        }
        let frame = iTermVariables(context: [], owner: session)
        scope.add(frame, toScopeNamed: nil)
        scope.setValue(Self.joinedDroppedFilenames(filenames), forVariableNamed: "filenames")

        let evaluator = iTermExpressionEvaluator(interpolatedString: swifty, scope: scope)
        evaluator.evaluate(withTimeout: 5, sideEffectsAllowed: true) { [weak session] evaluator in
            if let commandLine = evaluator.value as? String {
                session?.runFileDropCoprocess(withCommandLine: commandLine)
            }
        }
        return true
    }

    @objc func textViewIsOnLocalhost() -> Bool {
        let host = session?.currentHost
        return Self.isOnLocalhost(hostExists: host != nil, hostIsLocalhost: host?.isLocalhost ?? false)
    }

    @objc func textViewShouldUseSelectedTextColor() -> Bool {
        guard let profile = session?.profile else {
            return false
        }
        let dark = MainActor.assumeIsolated {
            NSApp.effectiveAppearance.it_isDark
        }
        let key = iTermAmendedColorKey(KEY_USE_SELECTED_TEXT_COLOR, profile, dark)
        return iTermProfilePreferences.bool(forKey: key, inProfile: profile)
    }

    @objc(textViewSendCustomButtonCode:)
    func textViewSendCustomButtonCode(_ code: Int32) {
        guard let session, session.terminalIsTrusted() else {
            return
        }
        if let data = Self.customButtonEscapeSequence(for: code).data(using: .utf8) {
            session.screenSendReport(data)
        }
    }
}
