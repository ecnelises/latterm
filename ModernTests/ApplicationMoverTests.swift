import XCTest
@testable import iTerm2SharedARC

final class ApplicationMoverTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "com.ecnelises.latterm.ApplicationMoverTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return (defaults, suite)
    }

    private func baseEnv(defaults: UserDefaults,
                         bundlePath: String = "/Users/alice/Downloads/Latterm.app") -> ApplicationMover.Environment {
        var env = ApplicationMover.Environment()
        env.bundlePath = { bundlePath }
        env.userDefaults = { defaults }
        env.applicationDirectories = { ["/Applications", "/Users/alice/Applications"] }
        env.downloadDirectories = { ["/Users/alice/Downloads"] }
        env.userApplicationsDirectory = { "/Users/alice/Applications" }
        env.localApplicationsDirectory = { "/Applications" }
        env.fileExists = { _ in (false, false) }
        env.isWritable = { _ in true }
        env.directoryContents = { _ in [] }
        env.resolveTranslocatedPath = { _ in nil }
        env.clearQuarantine = { _ in false }
        env.bootTimeSeconds = { 1000 }
        env.synchronizeDefaults = {}
        env.containingDiskImageDevice = { _ in nil }
        env.isApplicationRunning = { _ in false }
        env.openApplication = { _ in }
        env.trashItem = { _ in }
        env.copyItem = { _, _ in }
        env.removeItem = { _ in }
        env.createDirectory = { _ in }
        env.relaunch = { _, _ in }
        env.terminate = { _ in }
        env.showConfirmAlert = { _, _ in .doNotMove(suppress: false) }
        env.showFailureAlert = {}
        return env
    }

    func testPathClassificationAndShellQuoting() {
        let (defaults, _) = makeDefaults()
        let env = baseEnv(defaults: defaults)

        XCTAssertTrue(ApplicationMover.isInApplicationsFolder("/Applications/Latterm.app", environment: env))
        XCTAssertTrue(ApplicationMover.isInApplicationsFolder("/Volumes/Data/Applications/Latterm.app", environment: env))
        XCTAssertFalse(ApplicationMover.isInApplicationsFolder("/Users/alice/Downloads/Latterm.app", environment: env))
        XCTAssertTrue(ApplicationMover.isInDownloadsFolder("/Users/alice/Downloads/Latterm.app", environment: env))
        XCTAssertFalse(ApplicationMover.isInDownloadsFolder("/tmp/Latterm.app", environment: env))
        XCTAssertTrue(ApplicationMover.isNestedApplication("/Applications/Wrapper.app/Contents/Helpers/Latterm.app"))
        XCTAssertFalse(ApplicationMover.isNestedApplication("/Applications/Latterm.app"))
        XCTAssertEqual(ApplicationMover.shellQuoted("/tmp/O'Brien/Latterm.app"), "'/tmp/O'\\''Brien/Latterm.app'")
    }

    func testValidatedUntranslocatedPathGuardsInvalidTargets() {
        let (defaults, _) = makeDefaults()
        var env = baseEnv(defaults: defaults)
        let translocated = "/private/var/folders/xx/T/AppTranslocation/UUID/d/Latterm.app"

        env.fileExists = { _ in (true, true) }
        env.resolveTranslocatedPath = { _ in "/Applications/Latterm.app" }
        XCTAssertEqual(ApplicationMover.validatedUntranslocatedPath(for: translocated, environment: env),
                       "/Applications/Latterm.app")

        // Reject different bundle name.
        env.resolveTranslocatedPath = { _ in "/Applications/Other.app" }
        XCTAssertNil(ApplicationMover.validatedUntranslocatedPath(for: translocated, environment: env))

        // Reject non-directory target.
        env.resolveTranslocatedPath = { _ in "/Applications/Latterm.app" }
        env.fileExists = { _ in (true, false) }
        XCTAssertNil(ApplicationMover.validatedUntranslocatedPath(for: translocated, environment: env))

        // Reject same path.
        env.fileExists = { _ in (true, true) }
        env.resolveTranslocatedPath = { _ in translocated }
        XCTAssertNil(ApplicationMover.validatedUntranslocatedPath(for: translocated, environment: env))
    }

    func testInPlaceDeTranslocationRunsOncePerBoot() {
        let (defaults, _) = makeDefaults()
        let translocated = "/private/var/folders/xx/T/AppTranslocation/UUID/d/Latterm.app"
        var relaunched: String?
        var exited: Int32?
        var quarantineCleared = 0
        var env = baseEnv(defaults: defaults, bundlePath: translocated)
        env.resolveTranslocatedPath = { _ in "/Applications/Latterm.app" }
        env.fileExists = { _ in (true, true) }
        env.clearQuarantine = { _ in quarantineCleared += 1; return true }
        env.relaunch = { path, _ in relaunched = path }
        env.terminate = { code in exited = code }

        ApplicationMover.moveToApplicationsFolderIfNecessary(environment: env)
        XCTAssertEqual(quarantineCleared, 1)
        XCTAssertEqual(relaunched, "/Applications/Latterm.app")
        XCTAssertEqual(exited, 0)
        XCTAssertEqual(defaults.integer(forKey: ApplicationMover.translocationFixBootKey), 1000)

        // Second call during the same boot must not relaunch again.
        relaunched = nil
        exited = nil
        ApplicationMover.moveToApplicationsFolderIfNecessary(environment: env)
        XCTAssertEqual(quarantineCleared, 1)
        XCTAssertNil(relaunched)
        XCTAssertNil(exited)
    }

    func testPreferredInstallLocationUsesUserAppsWhenPopulatedOrLocalReadOnly() {
        let (defaults, _) = makeDefaults()
        var env = baseEnv(defaults: defaults)
        XCTAssertEqual(ApplicationMover.preferredInstallLocation(environment: env).isUserDirectory, false)

        env.fileExists = { $0 == "/Users/alice/Applications" ? (true, true) : (false, false) }
        env.directoryContents = { _ in ["Helper.app"] }
        let populated = ApplicationMover.preferredInstallLocation(environment: env)
        XCTAssertTrue(populated.isUserDirectory)
        XCTAssertEqual(populated.path, "/Users/alice/Applications")

        env.fileExists = { _ in (false, false) }
        env.isWritable = { $0 != "/Applications" }
        let readOnly = ApplicationMover.preferredInstallLocation(environment: env)
        XCTAssertTrue(readOnly.isUserDirectory)
        XCTAssertEqual(readOnly.path, "/Users/alice/Applications")
    }

    func testSuppressionPreferenceSkipsAndPersists() {
        let (defaults, _) = makeDefaults()
        var prompts = 0
        var env = baseEnv(defaults: defaults)
        env.showConfirmAlert = { _, _ in
            prompts += 1
            return .doNotMove(suppress: true)
        }

        ApplicationMover.moveToApplicationsFolderIfNecessary(environment: env)
        XCTAssertEqual(prompts, 1)
        XCTAssertTrue(defaults.bool(forKey: ApplicationMover.alertSuppressKey))

        ApplicationMover.moveToApplicationsFolderIfNecessary(environment: env)
        XCTAssertEqual(prompts, 1)
    }

    func testRunningDestinationOpensExistingAppWithoutCopying() {
        let (defaults, _) = makeDefaults()
        var opened: String?
        var copied = false
        var trashed = false
        var exited: Int32?
        var env = baseEnv(defaults: defaults)
        env.showConfirmAlert = { _, _ in .move }
        env.fileExists = { $0 == "/Applications/Latterm.app" ? (true, true) : (false, false) }
        env.isApplicationRunning = { $0 == "/Applications/Latterm.app" }
        env.openApplication = { opened = $0 }
        env.copyItem = { _, _ in copied = true }
        env.trashItem = { _ in trashed = true }
        env.terminate = { exited = $0 }

        ApplicationMover.moveToApplicationsFolderIfNecessary(environment: env)
        XCTAssertEqual(opened, "/Applications/Latterm.app")
        XCTAssertFalse(copied)
        XCTAssertFalse(trashed)
        XCTAssertEqual(exited, 0)
    }

    func testMoveFromDiskImageTrashesOldCopiesAndDetaches() {
        let (defaults, _) = makeDefaults()
        var events = [String]()
        var env = baseEnv(defaults: defaults, bundlePath: "/Volumes/Latterm/Latterm.app")
        env.showConfirmAlert = { _, _ in .move }
        env.containingDiskImageDevice = { _ in "/dev/disk9s1" }
        env.fileExists = { $0 == "/Applications/Latterm.app" ? (true, true) : (false, false) }
        env.trashItem = { events.append("trash:\($0)") }
        env.copyItem = { src, dst in events.append("copy:\(src)->\(dst)") }
        env.removeItem = { events.append("remove:\($0)") }
        env.relaunch = { path, dmg in events.append("relaunch:\(path):\(dmg ?? "none")") }
        env.terminate = { events.append("exit:\($0)") }

        ApplicationMover.moveToApplicationsFolderIfNecessary(environment: env)
        XCTAssertEqual(events, [
            "trash:/Applications/Latterm.app",
            "copy:/Volumes/Latterm/Latterm.app->/Applications/Latterm.app",
            "relaunch:/Applications/Latterm.app:/dev/disk9s1",
            "exit:0",
        ])
    }

    func testCopyFailureShowsFailureAlertWithoutExiting() {
        let (defaults, _) = makeDefaults()
        var failed = false
        var exited = false
        var env = baseEnv(defaults: defaults)
        env.showConfirmAlert = { _, _ in .move }
        env.copyItem = { _, _ in throw NSError(domain: "test", code: 1) }
        env.showFailureAlert = { failed = true }
        env.terminate = { _ in exited = true }

        ApplicationMover.moveToApplicationsFolderIfNecessary(environment: env)
        XCTAssertTrue(failed)
        XCTAssertFalse(exited)
    }
}
