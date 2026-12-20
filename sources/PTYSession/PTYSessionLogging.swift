import AppKit

/// A helper belongs to a single task. Reopening a log after relaunch must bind
/// the raw logger to the new PTY, even if the profile did not change.
@objc final class PTYSessionLogging: NSObject {
    private weak var session: PTYSession?
    private var helper: iTermLoggingHelper?

    init(session: PTYSession) {
        self.session = session
    }

    @objc var enabled: Bool { helper?.enabled == true }
    @objc var activePath: String? { enabled ? helper?.path : nil }

    @MainActor @objc(startAt:style:append:program:)
    func start(at path: String, style: iTermLoggingStyle, append: NSNumber?, program: String?) {
        guard let session else { return }
        let logger = helper ?? iTermLoggingHelper(rawLogger: session.shell,
                                                 cookedLogger: session.swiftState.profileAndLoggingCoordinator,
                                                 profileGUID: session.justProfile[KEY_GUID] as? String ?? "",
                                                 scope: session.genericScope)
        helper = logger
        logger.setPath(path, enabled: true, style: style,
                       asciicastMetadata: session.asciicastMetadata(program: program),
                       append: append, window: session.view?.window)
    }

    @objc func stop() {
        helper?.stop()
        helper = nil
    }

    @objc func logSetSize(_ size: VT100GridSize) {
        helper?.logSetSize(size)
    }

    func logRawTmuxData(_ data: Data) {
        guard let helper, helper.enabled, helper.style == .raw else { return }
        helper.logData(data)
    }

    private var cookedLogger: iTermLoggingHelper? {
        guard let helper, helper.enabled, helper.style == .plainText || helper.style == .HTML,
              session?.isTmuxGateway == false else { return nil }
        return helper
    }

    private var logsComposerPrompt: Bool {
        iTermAdvancedSettingsModel.smartLoggingWithAutoComposer() && iTermPreferences.bool(forKey: kPreferenceAutoComposer)
    }

    @objc(logCooked:foreground:background:atPrompt:)
    func logCooked(_ data: NSData?, foreground: screen_char_t, background: screen_char_t, atPrompt: Bool) {
        guard let logger = cookedLogger, let data, let session, !(atPrompt && logsComposerPrompt) else { return }
        if logger.style == .plainText {
            logger.logData(data as Data)
        } else {
            let html = data.htmlData(foreground: foreground, background: background, colorMap: session.screen.colorMap,
                                     useCustomBoldColor: session.textview?.useCustomBoldColor ?? false,
                                     brightenBold: session.textview?.brightenBold ?? false)
            logger.logData(html)
        }
    }

    func logComposerText(_ text: String) {
        guard let session, enabled else { return }
        let data = (text as NSString).data(using: session.screen.terminalEncoding)
        logCooked(data as NSData?, foreground: screen_char_t(), background: screen_char_t(), atPrompt: false)
    }

    @objc func logPrompt(_ mark: VT100ScreenMarkReading) {
        guard cookedLogger != nil, logsComposerPrompt, let lines = mark.promptText else { return }
        for (index, line) in lines.enumerated() {
            let text = index == lines.count - 1 ? line.stringValue : line.stringValueIncludingNewline
            logComposerText(text + " ")
        }
    }

    @objc func logNewline() {
        guard let logger = cookedLogger, let session else { return }
        let newline = logger.style == .HTML ? ("<br/>\n" as NSString).data(using: session.screen.terminalEncoding) : nil
        logger.logNewline(newline)
    }

    @objc func logImage(_ data: NSData) {
        guard let logger = cookedLogger, logger.style == .HTML else { return }
        logger.logData(data.inlineHTMLData)
    }
}

extension PTYSession {
    @MainActor func asciicastMetadata(program: String?) -> iTermAsciicastMetadata {
        let profile = justProfile
        let dark = NSApp.effectiveAppearance.it_isDark
        func color(_ key: String) -> NSColor? {
            iTermProfilePreferences.color(forKey: key, dark: dark, profile: profile)
        }
        let term = iTermProfilePreferences.string(forKey: KEY_TERMINAL_TYPE, inProfile: profile) ?? "xterm"
        let palette = PTYSessionProfilePalette.ansiDefaults.enumerated().map { index, fallback in
            color(String(format: KEYTEMPLATE_ANSI_X_COLOR, index)) ?? fallback
        }
        return iTermAsciicastMetadata(width: screen.width(), height: screen.height(), command: program ?? "",
                                      title: name.trimmingTrailingCharacters(from: .whitespaces),
                                      environment: ["TERM": term, "SHELL": userShell ?? ""],
                                      fg: color(KEY_FOREGROUND_COLOR) ?? .white,
                                      bg: color(KEY_BACKGROUND_COLOR) ?? .black, ansi: palette)
    }

    @objc var profileLoggingStyle: iTermLoggingStyle {
        let value = iTermProfilePreferences.unsignedInteger(forKey: KEY_LOGGING_STYLE, inProfile: justProfile)
        return iTermLoggingStyleFromUserDefaultsValue(value)
    }

    @objc(fetchAutoLogFilenameWithCompletion:)
    func fetchAutoLogFilename(completion: @escaping (String?) -> Void) {
        setTermIDIfPossible()
        let profile = justProfile
        guard iTermProfilePreferences.bool(forKey: KEY_AUTOLOG, inProfile: profile),
              let folder = iTermProfilePreferences.string(forKey: KEY_LOGDIR, inProfile: profile),
              let filename = iTermProfilePreferences.string(forKey: KEY_LOG_FILENAME_FORMAT, inProfile: profile) else {
            completion(nil)
            return
        }
        Mux().evaluate([folder, filename], scope: genericScope, timeout: 5, sideEffectsAllowed: true, retryTime: 5) { values in
            guard let strings = values as? [String], strings.count == 2 else {
                completion(nil)
                return
            }
            completion(Self.logPath(folder: strings[0], filename: strings[1]))
        } error: { error in
            RLog("Cannot start session logging: \(error)")
            let name = profile[KEY_NAME] as? String ?? ""
            let message = "Cannot start logging to session with profile “\(name)”: \(error.localizedDescription)"
            iTermWarning.show(withTitle: message, actions: ["OK"], accessory: nil,
                              identifier: "NoSyncCannotStartLogging", silenceable: .kiTermWarningTypePersistent,
                              heading: "Session Logging Problem", window: nil)
            completion(nil)
        }
    }

    static func logPath(folder: String, filename: String) -> String {
        let base = (folder.isEmpty ? NSHomeDirectory() : folder) as NSString
        let path = base.appendingPathComponent(filename.it_sanitizedForFilename())
        return (path as NSString).expandingTildeInPath
    }
}
