import AppKit

@objc(TerminalSessionTitles)
final class TerminalSessionTitles: NSObject {
    /// Keep terminal-provided text literal when it passes through a profile’s title formatter.
    @objc(literal:)
    static func literal(_ value: String?) -> String? {
        value?.replacingOccurrences(of: "\\(", with: "\\\u{200B}(")
    }

    static func report(_ title: String?, icon: Bool) -> Data {
        let excluded = CharacterSet(charactersIn: "|;\r\n\u{1b}")
        let safe = (title ?? "").components(separatedBy: excluded).joined(separator: " ")
        let selector = icon ? "L" : "l"
        return Data("\u{1b}]\(selector)\(safe)\u{1b}\\".utf8)
    }
}

extension PTYSession {
    @objc(applyTerminalWindowTitle:)
    func applyTerminalWindowTitle(_ title: String) {
        let value = TerminalSessionTitles.literal(title) ?? ""
        windowTitle = value
        delegate?.sessionDidSetWindowTitle(value)
    }

    @objc(applyTerminalSubtitle:)
    func applyTerminalSubtitle(_ title: String) {
        let value = TerminalSessionTitles.literal(title) ?? ""
        // Profile mutation must run after the current screen side effect.
        DispatchQueue.main.async { [weak self] in
            self?.setSessionSpecificProfileValues([KEY_SUBTITLE: value])
        }
    }

    @objc(deferEnablingSessionNameTitleComponent)
    func deferEnablingSessionNameTitleComponent() {
        DispatchQueue.main.async { [weak self] in
            self?.enableNameTitleComponentIfPossible()
        }
    }

    private var titleComponents: iTermTitleComponents {
        iTermTitleComponents(rawValue: iTermProfilePreferences.unsignedInteger(forKey: KEY_TITLE_COMPONENTS,
                                                                               inProfile: profile ?? [:]))
    }

    @objc(enableSessionNameTitleComponentIfPossible)
    func enableNameTitleComponentIfPossible() {
        let components = titleComponents
        let visible: iTermTitleComponents = [.custom, .sessionName, .profileAndSessionName, .temporarySessionName]
        guard components.intersection(visible).isEmpty else { return }
        setSessionSpecificProfileValues([KEY_TITLE_COMPONENTS: components.union(.temporarySessionName).rawValue])
    }

    @objc(resetSessionNameTitleComponents)
    func resetSessionNameTitleComponents() {
        setSessionSpecificProfileValues([KEY_TITLE_COMPONENTS: titleComponents.subtracting(.temporarySessionName).rawValue])
    }

    @objc(pushTerminalTitleForWindow:)
    func pushTerminalTitle(forWindow window: Bool) {
        if window { pushWindowTitle() } else { pushIconTitle() }
    }

    @objc(popTerminalTitleForWindow:completion:)
    func popTerminalTitle(forWindow window: Bool, completion: @escaping () -> Void) {
        // Popping the icon title can mutate the profile. Finish the screen side effect first.
        DispatchQueue.main.async { [self] in
            if window { popWindowTitle() } else { popIconTitle() }
            completion()
        }
    }

    @objc(terminalIsTrusted)
    func terminalIsTrusted() -> Bool {
        !iTermAdvancedSettingsModel.disablePotentiallyInsecureEscapeSequences()
    }

    @objc var terminalIconTitle: String? {
        genericScope.value(forVariableName: iTermVariableKeySessionIconName) as? String ??
            genericScope.value(forVariableName: iTermVariableKeySessionName) as? String
    }

    @objc(reportTerminalTitleForIcon:)
    func reportTerminalTitle(icon: Bool) {
        guard !isTmuxClient,
              iTermProfilePreferences.bool(forKey: KEY_ALLOW_TITLE_REPORTING, inProfile: profile ?? [:]),
              terminalIsTrusted() else { return }
        screenSendReport(TerminalSessionTitles.report(icon ? terminalIconTitle : windowTitle, icon: icon))
    }
}
