import AppKit

@MainActor
protocol TerminalPrintHost: AnyObject {
    var profileAllowsPrinting: Bool { get }
    func confirmRepeatedPrinting() -> iTermWarningSelection
    func disableProfilePrinting()
    func printTerminalText(_ text: String)
    func printTerminalView()
}

@MainActor
@objc(TerminalSessionPrinter)
final class TerminalSessionPrinter: NSObject {
    private weak var host: TerminalPrintHost?
    private let clock: () -> TimeInterval
    private var lastAttempt: TimeInterval = 0
    private var disabledUntil: TimeInterval = 0

    init(host: TerminalPrintHost, clock: @escaping () -> TimeInterval) {
        self.host = host
        self.clock = clock
    }

    @objc(initWithSession:)
    convenience init(session: PTYSession) {
        self.init(host: session, clock: NSDate.it_timeSinceBoot)
    }

    @objc(canPrintForRequest:)
    func canPrint(forRequest request: Bool) -> Bool {
        guard let host, host.profileAllowsPrinting else { return false }
        let now = clock()
        guard now >= disabledUntil else { return false }
        guard request else { return true }
        let previous = lastAttempt
        lastAttempt = now
        guard now - previous < 30 else { return true }
        switch host.confirmRepeatedPrinting() {
        case .kiTermWarningSelection1:
            disabledUntil = now + 5 * 60
            return false
        case .kiTermWarningSelection2:
            disabledUntil = .infinity
            host.disableProfilePrinting()
            return false
        default:
            return true
        }
    }

    @objc(printText:completion:)
    func print(text: String, completion: @escaping () -> Void) {
        // Starting AppKit’s print panel can run a nested loop. Leave the screen side effect first.
        DispatchQueue.main.async { [self] in
            defer { completion() }
            if canPrint(forRequest: true), !text.isEmpty { host?.printTerminalText(text) }
        }
    }

    @objc func printVisibleArea() {
        if canPrint(forRequest: true) { host?.printTerminalView() }
    }
}

extension PTYSession: TerminalPrintHost {
    var profileAllowsPrinting: Bool {
        let disabled = profile?[KEY_DISABLE_PRINTING]
        return (disabled as? NSNumber)?.boolValue != true && (disabled as? NSString)?.boolValue != true
    }

    func confirmRepeatedPrinting() -> iTermWarningSelection {
        iTermWarning.show(withTitle: "There's a lot of printing going on. Want to keep allowing it?",
                          actions: ["Allow", "Disable Temporarily", "Disable Permanently"], accessory: nil,
                          identifier: "NoSyncAllowPrinting", silenceable: .kiTermWarningTypePersistent,
                          heading: "Allow Printing?", window: view?.window)
    }

    func disableProfilePrinting() {
        let guid = profile?[KEY_ORIGINAL_GUID] as? String ?? profile?[KEY_GUID] as? String
        guard let model = ProfileModel.sharedInstance(), let guid, let stored = model.bookmark(withGuid: guid) else { return }
        iTermProfilePreferences.setBool(true, forKey: KEY_DISABLE_PRINTING, inProfile: stored, model: model)
    }

    func printTerminalText(_ text: String) { textview?.printContent(text) }

    func printTerminalView() {
        // Synchronize the mutable screen before printing the visible area.
        _ = textview?.refresh()
        textview?.printView(nil)
    }
}
