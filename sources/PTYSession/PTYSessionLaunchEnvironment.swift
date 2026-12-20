import Foundation

@objc protocol PTYSessionLaunchContext: AnyObject {
    var termVariable: String? { get }
    var colorFgBgVariable: String? { get }
    var profile: [AnyHashable: Any]? { get }
    var encoding: UInt { get }
    var sessionId: String { get }
    var isTmuxClient: Bool { get }
    func capabilities() -> VT100Capabilities
    @objc(checkForSusLocale:guid:) func acceptsLocale(_ lang: String?, guid: String?) -> Bool
    @objc(promptForLocaleForArrangement:fromArrangement:)
    func requestLocale(arrangement: String?, fromArrangement: Bool) -> [String: String]?
}

/// Builds the environment consumed by both a new PTY and a restarted job.
@objc final class PTYSessionLaunchEnvironment: NSObject {
    @objc(environment:context:substitutions:arrangement:fromArrangement:sshConfiguration:local:)
    static func environment(_ base: [AnyHashable: Any]?, context: PTYSessionLaunchContext,
                            substitutions: [AnyHashable: Any]?, arrangement: String?, fromArrangement: Bool,
                            sshConfiguration: NSDictionary?, local: Bool) -> [AnyHashable: Any] {
        var env = base ?? [:]
        if let sshConfiguration, let ssh = SSHConfiguration(dictionary: sshConfiguration).pathToSSH {
            env["SSH"] = ssh
        }
        if env["TERM"] == nil { env["TERM"] = context.termVariable }
        if env["COLORFGBG"] == nil { env["COLORFGBG"] = context.colorFgBgVariable }
        if let suite = iTermUserDefaults.customSuiteName() { env["IT2_SUITE"] = suite }
        if iTermAdvancedSettingsModel.setIT2AppPath() { env["IT2_APP_PATH"] = Bundle.main.bundlePath }
        if iTermAdvancedSettingsModel.addUtilitiesToPATH(), let executable = iTermPathToSSH() {
            let directory = (executable as NSString).deletingLastPathComponent
            let path = env["PATH"] as? String ?? PTYTask.mutableEnvironmentDictionary()?["PATH"] as? String ?? _PATH_STDPATH
            var searchPath = path + ":" + directory
            // Keep user-installed commands first. The GUI executable in
            // Contents/MacOS also matches “latterm” on case-insensitive volumes.
            let helpers = Bundle.main.bundlePath + "/Contents/Helpers"
            if local, !helpers.contains(":"), !path.components(separatedBy: ":").contains(helpers),
               FileManager.default.isExecutableFile(atPath: helpers + "/latterm") {
                searchPath += ":" + helpers
            }
            env["PATH"] = searchPath
        }

        updateLocale(in: &env, context: context, arrangement: arrangement, fromArrangement: fromArrangement)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        if iTermAdvancedSettingsModel.shouldSetLCTerminal() {
            env["LC_TERMINAL"] = "iTerm2"
            env["LC_TERMINAL_VERSION"] = version
        }

        env["PWD"] = workingDirectory(env["PWD"] as? String, local: local)
        let identifier = context.sessionId
        if !context.isTmuxClient { env["TERM_FEATURES"] = VT100Output.encodedTermFeatures(for: context.capabilities()) }
        env["ITERM_SESSION_ID"] = identifier
        env["TERM_PROGRAM_VERSION"] = version
        env["TERM_SESSION_ID"] = identifier
        env["TERM_PROGRAM"] = "iTerm.app"
        env["COLORTERM"] = "truecolor"
        if iTermAdvancedSettingsModel.shouldSetTerminfoDirs(), let resources = Bundle.main.resourcePath {
            env["TERMINFO_DIRS"] = (resources as NSString).appendingPathComponent("terminfo") + ":/usr/share/terminfo"
        }
        if let name = context.profile?[KEY_NAME] as? NSString {
            env["ITERM_PROFILE"] = name.performingSubstitutions(substitutions ?? [:])
        }
        return env
    }

    private static func workingDirectory(_ value: String?, local: Bool) -> String? {
        guard let path = value ?? (local ? ("~" as NSString).expandingTildeInPath : nil) else { return nil }
        let trimmed = (path as NSString).trimmingTrailingCharacters(from: CharacterSet(charactersIn: "/"))
        return trimmed.isEmpty && local ? "/" : trimmed
    }

    private static func updateLocale(in env: inout [AnyHashable: Any], context: PTYSessionLaunchContext,
                                     arrangement: String?, fromArrangement: Bool) {
        let profile = context.profile ?? [:]
        let mode = iTermProfilePreferences.unsignedInteger(forKey: KEY_SET_LOCALE_VARS, inProfile: profile)
        func prompt() -> [String: String]? { context.requestLocale(arrangement: arrangement, fromArrangement: fromArrangement) }
        let variables: [String: String]?
        switch iTermSetLocalVarsMode(rawValue: mode) {
        case .minimal:
            variables = iTermLocaleGuesser(encoding: context.encoding).dictionaryWithLC_CTYPE()
        case .custom:
            if let lang = iTermProfilePreferences.string(forKey: KEY_CUSTOM_LOCALE, inProfile: profile), !lang.isEmpty {
                env["LANG"] = context.acceptsLocale(lang, guid: profile[KEY_GUID] as? String) ? lang : prompt()?["LANG"]
                return
            }
            fallthrough
        case .setAutomatically:
            let guesser = iTermLocaleGuesser(encoding: context.encoding)
            variables = guesser.dictionaryWithLANG() ?? prompt() ?? guesser.dictionaryWithLC_CTYPE()
        default:
            return
        }
        if let variables {
            for (key, value) in variables { env[key] = value }
        }
    }
}

extension PTYSession {
    @objc func setTermIDIfPossible() {
        guard (delegate?.tabNumberForItermSessionId() ?? 0) >= 0 else { return }
        let termID = sessionId.replacingOccurrences(of: ":", with: ".")
        genericScope.setValue(termID, forVariableNamed: iTermVariableKeySessionTermID)
    }
}
