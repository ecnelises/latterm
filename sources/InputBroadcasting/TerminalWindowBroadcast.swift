import AppKit

extension PseudoTerminal: iTermBroadcastInputHelperDelegate {
    private func sessionIDs(_ sessions: [PTYSession]?, includingExited: Bool) -> [String] {
        (sessions ?? []).compactMap { session in
            includingExited || !session.exited ? session.guid : nil
        }
    }

    public func broadcastSessionsInCurrentTab(for helper: iTermBroadcastInputHelper, includingExited: Bool) -> [String] {
        sessionIDs(currentTab()?.sessions(), includingExited: includingExited)
    }

    public func broadcastSessions(for helper: iTermBroadcastInputHelper, inTabContaining guid: String,
                           includingExited: Bool) -> [String] {
        let tab = tabs()?.first { tab in tab.sessions()?.contains { $0.guid == guid } == true }
        return sessionIDs(tab?.sessions(), includingExited: includingExited)
    }

    public func broadcastSessionsInAllTabs(for helper: iTermBroadcastInputHelper, includingExited: Bool) -> [String] {
        sessionIDs(allSessions(), includingExited: includingExited)
    }

    public func broadcastInputHelperCurrentSession(_ helper: iTermBroadcastInputHelper) -> String? {
        currentSession()?.guid
    }

    public func broadcastInputHelperWindow(forWarnings helper: iTermBroadcastInputHelper) -> NSWindow? {
        window
    }

    public func broadcastInputHelperCurrentTabIsBroadcasting(_ helper: iTermBroadcastInputHelper) -> Bool {
        currentTab()?.isBroadcasting == true
    }

    public func broadcastInputHelperAnyTabIsBroadcasting(_ helper: iTermBroadcastInputHelper) -> Bool {
        tabs()?.contains { $0.isBroadcasting } == true
    }

    public func broadcastInputHelperSetNoTabBroadcasting(_ helper: iTermBroadcastInputHelper) {
        for tab in tabs() ?? [] { tab.isBroadcasting = false }
    }

    public func broadcastInputHelper(_ helper: iTermBroadcastInputHelper, setCurrentTabBroadcasting broadcasting: Bool) {
        currentTab()?.isBroadcasting = broadcasting
    }

    public func broadcastInputHelper(_ helper: iTermBroadcastInputHelper, tabWithSessionIsBroadcasting guid: String) -> Bool {
        guard let session = iTermController.sharedInstance()?.session(withGUID: guid) else { return false }
        return tab(for: session)?.isBroadcasting == true
    }

    public func broadcastInputHelperDidUpdate(_ helper: iTermBroadcastInputHelper) {
        for tab in tabs() ?? [] {
            for session in tab.sessions() ?? [] { session.view?.needsDisplay = true }
        }
        refreshTerminal(nil)
        setDimmingForSessions()
        NotificationCenter.default.post(name: Notification.Name("iTermWindowBecameKey"), object: self)
        setWindowTitle()
    }

    @objc(broadcastRecipientsForHelper:)
    func broadcastRecipients(for helper: iTermBroadcastInputHelper) -> [PTYSession] {
        let members = Set(allSessions() ?? [])
        return helper.currentDomain().compactMap { guid in
            guard let session = iTermController.sharedInstance()?.session(withGUID: guid), members.contains(session) else {
                return nil
            }
            return session
        }
    }
}
