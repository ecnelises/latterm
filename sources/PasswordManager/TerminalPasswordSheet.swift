import AppKit

@MainActor
protocol TerminalPasswordSheetHost: AnyObject {
    var window: NSWindow? { get }
    var passwordEntrySession: PTYSession? { get }
    var passwordBroadcastSessions: [PTYSession] { get }
}

extension PseudoTerminal: TerminalPasswordSheetHost {
    var passwordEntrySession: PTYSession? { currentSession() }
    var passwordBroadcastSessions: [PTYSession] { broadcastSessions() ?? [] }
}

@MainActor
@objc(TerminalPasswordSheet)
final class TerminalPasswordSheet: NSObject, iTermPasswordManagerDelegate {
    private weak var host: TerminalPasswordSheetHost?
    private var controller: iTermPasswordManagerWindowController?
    private var closingSessions = [PTYSession?]()

    init(host: TerminalPasswordSheetHost) {
        self.host = host
    }

    @objc(initWithTerminal:)
    convenience init(terminal: PseudoTerminal) {
        self.init(host: terminal)
    }

    @objc(openAccount:session:forUser:didSendUsername:)
    func open(account: String?, session: PTYSession?, forUser: Bool, didSendUsername: (() -> Void)?) {
        guard controller == nil, let host, let window = host.window, let active = session ?? host.passwordEntrySession,
              session?.canOpenPasswordManager != false else { return }
        active.performBlockWithoutFocusReporting {
            session?.reveal()
            let panel = iTermPasswordManagerWindowController()
            panel.sendUserByDefault = forUser
            panel.didSendUserName = didSendUsername
            present(panel, in: window, selecting: account)
        }
    }

    func present(_ panel: iTermPasswordManagerWindowController, in window: NSWindow, selecting account: String?) {
        panel.delegate = self
        guard let sheet = panel.window else { return }
        controller = panel
        window.beginSheet(sheet) { [weak self, weak panel] _ in
            guard let panel else { return }
            panel.close()
            // endSheet can invoke this completion before the controller sends its final didClose.
            if self?.controller === panel { self?.controller = nil }
        }
        panel.selectAccountName(account)
        panel.defaultAccountName = account
    }

    @objc var isOpen: Bool { host?.window?.sheets.contains { $0 is iTermPasswordManagerPanel } == true }

    func iTermPasswordManagerCanEnterPassword() -> Bool { host?.passwordEntrySession?.exited == false }
    func iTermPasswordManagerCanEnterUserName() -> Bool { true }
    func iTermPasswordManagerCanBroadcast() -> Bool { (host?.passwordBroadcastSessions.count ?? 0) > 1 }

    func iTermPasswordManagerWillClose() {
        let session = host?.passwordEntrySession
        closingSessions.append(session)
        session?.incrementDisableFocusReporting(1)
    }

    func iTermPasswordManagerDidClose() {
        // Ending a sheet can synchronously close its window and change the active pane.
        let session = closingSessions.popLast() ?? nil
        session?.incrementDisableFocusReporting(-1)
    }

    func iTermPasswordManagerEnterUserName(_ username: String, broadcast: Bool) {
        if broadcast {
            host?.passwordBroadcastSessions.forEach { $0.enterUsername(username) }
        } else {
            host?.passwordEntrySession?.enterUsername(username)
        }
    }

    func iTermPasswordManagerEnterPassword(_ password: String, broadcast: Bool) {
        guard broadcast else {
            host?.passwordEntrySession?.enterPassword(password)
            return
        }
        guard let host else { return }
        iTermBroadcastPasswordHelper.send(password, to: host.passwordBroadcastSessions) { [weak host] ready, unavailable in
            guard let host else { return [] }
            guard !unavailable.isEmpty else { return ready }
            let names = unavailable.compactMap { $0.nameController.presentationSessionTitle }
            let message: String
            if names.count < 2 {
                message = "The session named “\(names.first ?? "")” does not appear to be at a password prompt."
            } else {
                let list = (names as NSArray).componentsJoinedWithOxfordComma() ?? ""
                message = "The following sessions to which input is broadcast do not appear to be at a password prompt: \(list)"
            }
            let actions = ready.isEmpty ? ["OK"] : ["Cancel", "Enter Password in Sessions at Prompt"]
            let selection = iTermWarning.show(withTitle: message, actions: actions, accessory: nil, identifier: nil,
                                              silenceable: .kiTermWarningTypePersistent,
                                              heading: "Not all sessions at password prompt", window: host.window)
            return selection == .kiTermWarningSelection1 ? ready : []
        }
    }
}
