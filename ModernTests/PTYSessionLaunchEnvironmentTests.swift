import XCTest
@testable import iTerm2SharedARC

final class PTYSessionLaunchEnvironmentTests: XCTestCase {
    private final class Context: NSObject, PTYSessionLaunchContext {
        var termVariable: String? = "xterm-256color"
        var colorFgBgVariable: String? = "7;0"
        var profile: [AnyHashable: Any]? = [KEY_SET_LOCALE_VARS: iTermSetLocalVarsMode.doNotSet.rawValue,
                                             KEY_NAME: "shell-$$WORK$$"]
        let encoding = String.Encoding.utf8.rawValue
        let sessionId = "session-id"
        var isTmuxClient = false
        var acceptsCustomLocale = true
        var promptedLocale: [String: String]?
        var promptedArrangement: String?
        var promptedFromArrangement = false
        func capabilities() -> VT100Capabilities { VT100Capabilities() }
        func acceptsLocale(_ lang: String?, guid: String?) -> Bool { acceptsCustomLocale }
        func requestLocale(arrangement: String?, fromArrangement: Bool) -> [String: String]? {
            promptedArrangement = arrangement
            promptedFromArrangement = fromArrangement
            return promptedLocale
        }
    }

    private func build(_ values: [String: String], context: Context, local: Bool) -> [AnyHashable: Any] {
        PTYSessionLaunchEnvironment.environment(values, context: context, substitutions: ["$$WORK$$": "test"],
                                                arrangement: "Workspace", fromArrangement: true,
                                                sshConfiguration: ["pathToSSH": "/opt/bin/ssh"], local: local)
    }

    func testLocalEnvironmentPreservesCallerOverridesAndNormalizesTheDirectory() {
        let context = Context()
        let env = build(["TERM": "vt100", "COLORFGBG": "1;2", "PWD": "/tmp/work///"], context: context, local: true)
        XCTAssertEqual(env["SSH"] as? String, "/opt/bin/ssh")
        XCTAssertEqual(env["TERM"] as? String, "vt100")
        XCTAssertEqual(env["COLORFGBG"] as? String, "1;2")
        XCTAssertEqual(env["ITERM_PROFILE"] as? String, "shell-test")
        XCTAssertEqual(env["TERM_SESSION_ID"] as? String, context.sessionId)
        XCTAssertEqual(env["PWD"] as? String, "/tmp/work")
        XCTAssertEqual(build(["PWD": "///"], context: context, local: true)["PWD"] as? String, "/")
        XCTAssertEqual(build([:], context: context, local: true)["PWD"] as? String, ("~" as NSString).expandingTildeInPath)
    }

    func testBundledCLIIsOnTheLocalPathOnlyWhenUtilitiesAreEnabled() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let key = "AddUtilitiesToPATH"
        let original = defaults.object(forKey: key)
        defer {
            defaults.set(original, forKey: key)
            iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        }
        let helpers = Bundle.main.bundlePath + "/Contents/Helpers"
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: helpers + "/latterm"))
        let path = "/custom/bin:/bin"
        func environmentPath(_ path: String, local: Bool) throws -> String {
            try XCTUnwrap(build(["PATH": path], context: Context(), local: local)["PATH"] as? String)
        }
        defaults.set(true, forKey: key)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        let local = try environmentPath(path, local: true)
        XCTAssertTrue(local.hasPrefix(path + ":"))
        XCTAssertTrue(local.hasSuffix(":" + helpers))
        let restarted = try environmentPath(local, local: true)
        XCTAssertEqual(restarted.components(separatedBy: ":").filter { $0 == helpers }.count, 1)
        XCTAssertFalse(try environmentPath(path, local: false).contains(helpers))

        defaults.set(false, forKey: key)
        iTermAdvancedSettingsModel.loadAdvancedSettingsFromUserDefaults()
        XCTAssertEqual(try environmentPath(path, local: true), path)
    }

    func testTrailingDirectorySeparatorCanShareAGraphemeWithTheDirectoryName() {
        let directory = "/tmp/\u{0600}"
        let env = build(["PWD": directory + "/"], context: Context(), local: true)
        XCTAssertEqual(env["PWD"] as? String, directory)
    }

    func testRemoteTmuxKeepsFeaturesAndDoesNotInheritALocalWorkingDirectory() {
        let context = Context()
        context.isTmuxClient = true
        let env = build(["TERM_FEATURES": "provided"], context: context, local: false)
        XCTAssertEqual(env["TERM_FEATURES"] as? String, "provided")
        XCTAssertEqual(env["TERM"] as? String, context.termVariable)
        XCTAssertEqual(env["COLORFGBG"] as? String, context.colorFgBgVariable)
        XCTAssertNil(env["PWD"])
        XCTAssertEqual(build(["PWD": "/"], context: context, local: false)["PWD"] as? String, "")
    }

    func testRejectedCustomLocaleUsesOnlyThePromptedLANG() {
        let context = Context()
        context.profile = [KEY_SET_LOCALE_VARS: iTermSetLocalVarsMode.custom.rawValue, KEY_CUSTOM_LOCALE: "C"]
        context.acceptsCustomLocale = false
        let initial = ["LANG": "previous", "LC_CTYPE": "existing"]
        XCTAssertNil(build(initial, context: context, local: true)["LANG"])
        context.promptedLocale = ["LANG": "en_US.UTF-8", "LC_CTYPE": "unused"]
        let env = build(initial, context: context, local: true)
        XCTAssertEqual(env["LANG"] as? String, "en_US.UTF-8")
        XCTAssertEqual(env["LC_CTYPE"] as? String, "existing")
        XCTAssertEqual(context.promptedArrangement, "Workspace")
        XCTAssertTrue(context.promptedFromArrangement)
    }
}
