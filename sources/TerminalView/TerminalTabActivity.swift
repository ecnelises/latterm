import AppKit

/// One instance per tab. Sessions own their notification history, so moving
/// a pane cannot transfer its output or idle alerts to a different session.
@MainActor
@objc final class TerminalTabActivity: NSObject {
    enum Alert {
        case output, idle
    }

    struct Context {
        let foreground: Bool
        let broadcasting: Bool
        let sinceWindowResize: TimeInterval
        let sinceViewResize: TimeInterval

        // A window resize triggers terminal redraws. Pane resizing also
        // suppresses alerts while allowing the tab indicator to catch up.
        var ignoreRedraw: Bool { sinceWindowResize < 2 }
        var allowAlerts: Bool { sinceViewResize > 5 }
    }

    @objc private(set) var processing = false
    @objc private(set) var status: iTermSessionTabStatus?
    @objc private(set) var prominent = false

    @objc func acknowledge() { prominent = false }

    @objc(updateStatusForTab:)
    func updateStatus(for tab: PTYTab) {
        updateStatus(active: tab.activeSession?.tabStatus, others: {
            (tab.sessions() ?? []).compactMap { $0.tabStatus }
        }, priority: StatusPrioritySettings.shared.priority(for:))
    }

    // The focused pane wins even over a higher-priority sibling. Only fall
    // back to the other panes if it has no status. Preserve tree order on ties.
    func updateStatus(active: iTermSessionTabStatus?, others: () -> [iTermSessionTabStatus],
                      priority: (String?) -> Int) {
        var winner: iTermSessionTabStatus?
        var rank = Int.max
        if let active, active.hasActiveStatus {
            winner = active
            rank = priority(active.statusText)
        } else {
            for candidate in others() where candidate.hasActiveStatus {
                let value = priority(candidate.statusText)
                if value < rank {
                    winner = candidate
                    rank = value
                }
            }
        }
        let alreadyWaiting = status?.hasActiveStatus == true && priority(status?.statusText) == 0
        prominent = rank == 0 && (!alreadyWaiting || prominent)
        if let winner {
            status = winner.copyStatus()
        } else {
            status?.clear()
        }
    }

    @objc(updateTab:foreground:broadcasting:windowResize:)
    func update(tab: PTYTab, foreground: Bool, broadcasting: Bool, windowResize: Date?) -> PTYTabState {
        if tab.activeSession?.exited == true {
            processing = false
            return .deadState
        }
        let now = Date()
        let context = Context(foreground: foreground, broadcasting: broadcasting,
                              sinceWindowResize: windowResize.map(now.timeIntervalSince) ?? .infinity,
                              sinceViewResize: now.timeIntervalSince(SessionView.lastResizeDate()))
        return update(sessions: tab.sessions() ?? [], state: tab.state, context: context, alert: Self.notify)
    }

    /// Return just the activity bits. Bell and other independent tab flags
    /// stay under the control of PTYTab's state-change notifications.
    func update(sessions: [PTYSession], state: PTYTabState, context: Context,
                alert: (PTYSession, Alert) -> Void) -> PTYTabState {
        var hasOutput = false
        var allIdle = true
        var busy = false
        for session in sessions {
            // A pending idle alert belongs to output that preceded the resize.
            if context.ignoreRedraw && session.newOutput && !session.havePostedNewOutputNotification {
                session.newOutput = false
            }
            let output = session.newOutput
            guard output || session.havePostedNewOutputNotification else { continue }
            let eligible = session.shouldPostUserNotification
            if !eligible { session.havePostedNewOutputNotification = false }
            guard output else { continue }
            hasOutput = true
            let running = session.isProcessing
            busy = busy || running
            let idle = !running && session.isIdle && context.allowAlerts
            allIdle = allIdle && idle
            guard eligible, context.allowAlerts, !context.ignoreRedraw else { continue }
            if running && !context.broadcasting && !session.havePostedNewOutputNotification {
                session.havePostedNewOutputNotification = true
                session.havePostedIdleNotification = false
                alert(session, .output)
            } else if idle && !session.havePostedIdleNotification {
                session.havePostedIdleNotification = true
                session.havePostedNewOutputNotification = false
                alert(session, .idle)
            }
        }
        processing = busy && hasOutput && !context.foreground
        guard !context.foreground && hasOutput else { return [] }
        if busy { return .newOutputState }
        if allIdle { return .idleState }
        // Keep the prior indicator during the gap between processing and idle.
        return state.intersection([.idleState, .newOutputState])
    }

    private static func notify(_ session: PTYSession, alert: Alert) {
        let key = alert == .idle ? KEY_SEND_IDLE_ALERT : KEY_SEND_NEW_OUTPUT_ALERT
        guard iTermProfilePreferences.bool(forKey: key, inProfile: session.profile ?? [:]) else { return }
        let title: String
        let format: String
        switch alert {
        case .output:
            title = NSLocalizedString("New Output", comment: "User notification")
            format = NSLocalizedString("New output was received in “%@”, tab #%d.", comment: "User notification")
        case .idle:
            title = NSLocalizedString("Idle", comment: "User notification")
            format = NSLocalizedString("Session “%@” in tab #%d became idle.", comment: "User notification")
        }
        let body = String(format: format, session.name.removingHTMLFromTabTitleIfNeeded(), session.delegate?.tabNumber() ?? 0)
        _ = iTermNotificationController.sharedInstance()?.notify(title, withDescription: body,
                                                                windowIndex: session.screenWindowIndex(),
                                                                tabIndex: session.screenTabIndex(),
                                                                viewIndex: session.screenViewIndex())
    }
}
