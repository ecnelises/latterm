import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SessionLaunchOperationTests: XCTestCase {
    private final class RecordingSession: PTYSession {
        var starts = [String]()
        var initialized = 0
        var sessionTitle = ""
        var launchEnvironment: [AnyHashable: Any]?
        var launchSubstitutions: [AnyHashable: Any]?
        var isSSH = false
        var reply: ((Bool) -> Void)?

        override func startProgram(_ program: String, ssh: Bool, environment: [AnyHashable: Any]?,
                                   customShell: String?, isUTF8: Bool, substitutions: [AnyHashable: Any]?,
                                   arrangement: String?, fromArrangement: Bool, completion: ((Bool) -> Void)?) {
            starts.append(program)
            self.launchEnvironment = environment
            self.launchSubstitutions = substitutions
            isSSH = ssh
            reply = completion
        }

        override func didFinishInitialization() { initialized += 1 }
        override func didInitializeSession(withName name: String) { sessionTitle = name }
        override func setSessionSpecificProfileValues(_ newValues: [AnyHashable: Any]) {}

        func complete(_ success: Bool, duplicate: Bool = false) {
            let callback = reply
            reply = nil
            callback?(success)
            if duplicate { callback?(!success) }
        }
    }

    private final class Partial: NSObject, iTermPartialAttachment {
        var partialResult: iTermJobManagerPartialResult!
        var jobManager: iTermJobManager!
        var queue: DispatchQueue!
    }

    private final class AttachingTask: PTYTask {
        var result: iTermJobManagerAttachResults = []
        var attempts = 0
        override func finishAttaching(toMultiserver partialResult: iTermJobManagerPartialResult!,
                                      jobManager: iTermJobManager!, queue: DispatchQueue!) -> iTermJobManagerAttachResults {
            attempts += 1
            return result
        }
    }

    private func makeSession(_ profile: [AnyHashable: Any] = [:]) throws -> RecordingSession {
        let session = try XCTUnwrap(RecordingSession(synthetic: true))
        session.profile = profile.merging([KEY_GUID: ProfileModel.freshGuid()!, KEY_NAME: "Session"]) { value, _ in value }
        return session
    }

    private func request(_ session: RecordingSession, command: String? = "example",
                         origin: SessionLaunchRequest.Origin = .new, prompt: Bool = false,
                         oldCWD: String? = nil) -> SessionLaunchRequest {
        SessionLaunchRequest(session: session, canPrompt: prompt, objectType: .paneObject, origin: origin,
                             allowURLSubs: true, environment: ["PRESERVE": "value"],
                             oldCWD: oldCWD, command: command, isUTF8: true)
    }

    func testBackgroundProviderReturnsToMainBeforeStartingAPane() async throws {
        let session = try makeSession()
        let launch = request(session)
        let ready = expectation(description: "Started on the main thread")
        let factory = iTermSessionFactory()
        launch.ready = { ok in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(ok)
            ready.fulfill()
        }
        let response = DispatchWorkItem { factory.attachOrLaunch(with: launch) }
        DispatchQueue.global().async(execute: response)
        await fulfillment(of: [ready], timeout: 5)
        XCTAssertEqual(session.starts, ["example"])
        session.complete(true)
    }

    func testSubmissionIsClaimedBeforeReentrantPrompt() throws {
        let session = try makeSession()
        let launch = request(session, command: "$$COMMAND$$", prompt: true)
        launch.perform { _, _ in
            launch.perform { _, _ in XCTFail("An active request prompted twice"); return nil }
            iTermSessionFactory().attachOrLaunch(with: launch)
            return "resolved"
        }
        XCTAssertEqual(session.starts, ["$$COMMAND$$"])
        XCTAssertEqual(session.launchSubstitutions?["$$COMMAND$$"] as? String, "resolved")
        XCTAssertNil(launch.substitutions)
        XCTAssertNil(launch.environment?["PWD"])
        session.complete(true)
        launch.perform { _, _ in XCTFail("A finished request prompted again"); return nil }
        XCTAssertEqual(session.initialized, 1)
    }

    func testDescriptionOmitsLaunchData() throws {
        let session = try makeSession([KEY_NAME: "sensitive profile"])
        let launch = SessionLaunchRequest(
            session: session, objectType: .paneObject, origin: .arrangement("sensitive name"),
            urlString: "https://sensitive.invalid/", environment: ["KEY": "sensitive environment"],
            customShell: "sensitive shell", oldCWD: "sensitive directory",
            command: "sensitive arguments", substitutions: ["$$VALUE$$": "sensitive parameter"])
        XCTAssertFalse(launch.description.contains("sensitive"))
        XCTAssertFalse(launch.debugDescription.contains("sensitive"))
    }

    func testDuplicateSubmissionAndLaunchCallbackDoNotRelaunchOrCompleteTwice() throws {
        let session = try makeSession()
        let launch = request(session)
        var events = [String]()
        launch.ready = { events.append("ready \($0)") }
        launch.completion = { child, success in
            XCTAssertTrue(child === session)
            XCTAssertEqual(session.initialized, 1)
            events.append("completed \(success)")
        }
        let factory = iTermSessionFactory()
        factory.attachOrLaunch(with: launch)
        factory.attachOrLaunch(with: launch)
        XCTAssertEqual(session.starts, ["example"])
        XCTAssertEqual(events, ["ready true"])
        session.complete(true, duplicate: true)
        XCTAssertEqual(events, ["ready true", "completed true"])
        XCTAssertNil(launch.ready)
        XCTAssertNil(launch.completion)
        XCTAssertEqual(session.initialized, 1)
    }

    func testSuccessfulRestorationLeavesInitializationToTheRestorer() throws {
        let session = try makeSession()
        let launch = request(session, origin: .arrangement(nil))
        var finished = [Bool]()
        launch.completion = { child, ok in
            XCTAssertTrue(child === session)
            finished.append(ok)
        }
        iTermSessionFactory().attachOrLaunch(with: launch)
        session.complete(true)
        XCTAssertEqual(finished, [true])
        XCTAssertEqual(session.initialized, 0)
    }

    func testPartialAdoptionRequiresAttachedBitAndNeverForks() throws {
        let results: [iTermJobManagerAttachResults] = [[], .registered, .attached, [.registered, .attached]]
        for result in results {
            let session = try makeSession()
            let task = try XCTUnwrap(AttachingTask())
            task.result = result
            session.shell = task
            let launch = request(session, origin: .adoption(Partial()))
            var ready = [Bool]()
            launch.ready = { ready.append($0) }
            iTermSessionFactory().attachOrLaunch(with: launch)
            XCTAssertEqual(ready, [result.contains(.attached)])
            let driver = try XCTUnwrap(task.delegate as? PTYSessionLifecycle)
            XCTAssertEqual(driver.canLaunch, !result.contains(.attached))
            if result.contains(.attached) {
                XCTAssertTrue(session.finishAttaching(Partial()).isEmpty)
            }
            XCTAssertEqual(task.attempts, 1)
            XCTAssertTrue(session.starts.isEmpty)
            XCTAssertEqual(session.initialized, 1)
        }
    }

    func testFailedAdoptionNeverPromptsOrLaunchesACommandFromTheProfile() throws {
        let session = try makeSession([KEY_NAME: "Name $$NAME$$", KEY_COMMAND_LINE: "$$COMMAND$$"])
        let task = try XCTUnwrap(AttachingTask())
        session.shell = task
        let launch = request(session, command: nil, origin: .adoption(Partial()), prompt: true)
        var events = [String]()
        launch.ready = { ok in events.append("ready \(ok)") }
        launch.completion = { _, success in events.append("completed \(success)") }
        launch.perform { _, _ in
            XCTFail("An adopted process should not prompt for launch parameters")
            return nil
        }
        XCTAssertEqual(task.attempts, 1)
        XCTAssertEqual(events, ["completed false", "ready false"])
        XCTAssertTrue(session.starts.isEmpty)
        XCTAssertEqual(session.initialized, 1)
    }

    func testCanceledCustomCreationInAnExistingWindowFailsOnlyOnce() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let existing = try XCTUnwrap(fixture.terminal.currentSession())
        let launcher = iTermSessionLauncher(profile: existing.profile, windowController: fixture.terminal)
        launcher.makeKey = false
        var events = [String]()
        launcher.makeSession = { _, _, reply in
            reply(nil)
            reply(existing)
        }
        launcher.didCreateSession = { child in
            XCTAssertNil(child)
            events.append("created")
        }
        let finished = expectation(description: "Creation finished after its early notification")
        launcher.launch { child, ok in
            XCTAssertNil(child)
            XCTAssertFalse(ok)
            events.append("completed")
            finished.fulfill()
        }
        XCTAssertEqual(events, ["created"])
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(events, ["created", "completed"])
        XCTAssertTrue(fixture.terminal.currentSession() === existing)
    }

    func testPromptCancellationCompletesOnceWithoutStarting() throws {
        let session = try makeSession()
        let launch = request(session, command: "$$COMMAND$$", prompt: true)
        var ready = [Bool]()
        var finished = [Bool]()
        launch.ready = { ready.append($0) }
        launch.completion = { child, ok in
            XCTAssertNil(child)
            finished.append(ok)
        }
        launch.perform { _, _ in nil }
        XCTAssertEqual(ready, [false])
        XCTAssertEqual(finished, [false])
        XCTAssertEqual(session.initialized, 1)
        XCTAssertTrue(session.starts.isEmpty)
    }

    func testReplacingTaskInsidePromptCannotStartOldCommand() throws {
        let session = try makeSession()
        let replacement = try XCTUnwrap(PTYTask())
        let launch = request(session, command: "$$COMMAND$$", prompt: true)
        var finished = [Bool]()
        launch.completion = { child, ok in
            XCTAssertNil(child)
            finished.append(ok)
        }
        launch.perform { _, _ in
            session.shell = replacement
            return "late"
        }
        XCTAssertEqual(finished, [false])
        XCTAssertEqual(session.initialized, 0)
        XCTAssertTrue(session.starts.isEmpty)
    }

    func testReplacingTaskBeforeExecCompletionDoesNotInitializeReplacement() throws {
        let session = try makeSession()
        let launch = request(session)
        var finished = [Bool]()
        launch.completion = { child, ok in
            XCTAssertNil(child)
            finished.append(ok)
        }
        iTermSessionFactory().attachOrLaunch(with: launch)
        session.shell = try XCTUnwrap(PTYTask())
        session.complete(true)
        XCTAssertEqual(finished, [false])
        XCTAssertEqual(session.initialized, 0)
    }

    func testAdvancedDirectoryAndNameShareCommandSubstitutionsFromFrozenProfile() throws {
        let session = try makeSession([
            KEY_NAME: "Name $$LABEL$$",
            KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryAdvancedValue,
            KEY_AWDS_PANE_OPTION: kProfilePreferenceInitialDirectoryCustomValue,
            KEY_AWDS_PANE_DIRECTORY: "/$$DIR$$"
        ])
        let launch = request(session, command: "run $$LABEL$$", prompt: true)
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_NAME: "Changed"]
        var prompts = [String]()
        launch.perform { key, _ in
            prompts.append(key)
            return key == "$$DIR$$" ? "tmp" : "shared"
        }
        XCTAssertEqual(prompts, ["$$LABEL$$", "$$DIR$$"])
        XCTAssertEqual(session.sessionTitle, "Name shared")
        XCTAssertEqual(session.launchEnvironment?["PWD"] as? String, "/tmp")
        XCTAssertEqual(session.launchEnvironment?["PRESERVE"] as? String, "value")
        XCTAssertEqual(session.launchSubstitutions?["$$LABEL$$"] as? String, "shared")
        session.complete(true)
    }

    func testLocalMissingDirectoryFallsBackButRemoteLoginDoesNotGetALocalHome() throws {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString).path
        let local = try makeSession()
        iTermSessionFactory().attachOrLaunch(with: request(local, oldCWD: missing))
        XCTAssertEqual(local.launchEnvironment?["PWD"] as? String, NSHomeDirectory())
        XCTAssertEqual(local.unavailableWorkingDirectory, missing)
        local.complete(true)

        let remote = try makeSession([
            KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeSSHValue,
            KEY_COMMAND_LINE: "example.invalid",
            KEY_CUSTOM_DIRECTORY: kProfilePreferenceInitialDirectoryHomeValue
        ])
        iTermSessionFactory().attachOrLaunch(with: request(remote, command: nil, prompt: true))
        XCTAssertTrue(remote.isSSH)
        XCTAssertNil(remote.launchEnvironment?["PWD"])
        XCTAssertNil(remote.unavailableWorkingDirectory)
        remote.complete(true)
    }
}
