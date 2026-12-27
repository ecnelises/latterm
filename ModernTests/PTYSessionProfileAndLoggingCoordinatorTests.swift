import XCTest
@testable import iTerm2SharedARC

final class PTYSessionProfileAndLoggingCoordinatorTests: XCTestCase {
    @MainActor
    func testHiddenSessionEditorDoesNotFollowTerminalEvents() throws {
        let panel = PreferencePanel.sessionsInstance()
        _ = panel.window
        defer { panel.close() }
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = [KEY_GUID: try XCTUnwrap(ProfileModel.freshGuid()), KEY_NAME: "Background"]
        SessionEditorCoordinator.follow(session)
        SessionEditorCoordinator.didTerminate(session, replacement: session)
        XCTAssertFalse(session.isDivorced)
        XCTAssertFalse(panel.windowIfLoaded?.isVisible == true)
    }

    @MainActor
    func testLoggingRoutesOutputAndClosesEachFormatIndependently() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_TERMINAL_TYPE: "xterm-256color"]
        let logger = session.swiftState.logging
        let rawBytes = Data([0x00, 0xff, 0x1b])
        func writeLog(_ style: iTermLoggingStyle) -> URL {
            let file = directory.appendingPathComponent(String(style.rawValue))
            logger.start(at: file.path, style: style, append: false, program: "demo")
            XCTAssertTrue(session.logging)
            XCTAssertEqual(logger.activePath, file.path)
            logger.logCooked(Data("cooked".utf8) as NSData, foreground: screen_char_t(),
                             background: screen_char_t(), atPrompt: false)
            logger.logImage(Data("png".utf8) as NSData)
            logger.logNewline()
            logger.logRawTmuxData(rawBytes)
            logger.logSetSize(VT100GridSizeMake(92, 31))
            session.logStop()
            XCTAssertFalse(session.logging)
            XCTAssertNil(logger.activePath)
            return file
        }
        let raw = writeLog(.raw)
        let plain = writeLog(.plainText)
        let html = writeLog(.HTML)
        let cast = writeLog(.asciicast)
        // The file handles run on private serial queues. Wait for the final
        // record from each one before checking the complete file contents.
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (try? Data(contentsOf: raw)) == rawBytes &&
                (try? Data(contentsOf: plain).last) == 10 &&
                (try? Data(contentsOf: html).last) == 10 &&
                (try? Data(contentsOf: cast).filter { $0 == 10 }.count) == 2
        }, object: nil)
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(try Data(contentsOf: raw), rawBytes)
        XCTAssertTrue(try String(contentsOf: plain, encoding: .utf8).hasSuffix("cooked\n"))
        let markup = try String(contentsOf: html, encoding: .utf8)
        XCTAssertTrue(markup.contains("cooked</span>"))
        XCTAssertTrue(markup.contains("data:image/png;base64, cG5n"))
        XCTAssertTrue(markup.hasSuffix("<br/>\n"))
        let records = try Data(contentsOf: cast).split(separator: 10).map { try JSONSerialization.jsonObject(with: $0) }
        let header = try XCTUnwrap(records.first as? [String: Any])
        XCTAssertEqual(header["command"] as? String, "demo")
        XCTAssertEqual((header["env"] as? [String: String])?["TERM"], "xterm-256color")
        let theme = try XCTUnwrap(header["theme"] as? [String: String])
        XCTAssertEqual(theme["palette"]?.split(separator: ":").count, 16)
        let resize = try XCTUnwrap(records.last as? [Any])
        XCTAssertEqual(resize.dropFirst().compactMap { $0 as? String }, ["r", "92x31"])
    }

    func testProfileLoggingStylePreservesEveryFormatAndFallsBackForUnknownValues() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let styles: [iTermLoggingStyle] = [.raw, .plainText, .HTML, .asciicast]
        for style in styles {
            session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_LOGGING_STYLE: style.rawValue]
            XCTAssertEqual(session.profileLoggingStyle, style)
        }
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_LOGGING_STYLE: 100]
        XCTAssertEqual(session.profileLoggingStyle, .raw)
    }

    func testAutologPublishesTermIDAndResolvesDirectoryAndSanitizedName() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_AUTOLOG: false]
        var disabled = false
        session.fetchAutoLogFilename { path in
            XCTAssertNil(path)
            disabled = true
        }
        XCTAssertTrue(disabled)
        let termID = session.sessionId.replacingOccurrences(of: ":", with: ".")
        XCTAssertEqual(session.genericScope.value(forVariableName: iTermVariableKeySessionTermID) as? String, termID)
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_AUTOLOG: true,
                           KEY_LOGDIR: "~/logs", KEY_LOG_FILENAME_FORMAT: "a/b.log"]
        let done = expectation(description: "Resolve interpolated log path")
        session.fetchAutoLogFilename { path in
            XCTAssertEqual(path, NSHomeDirectory() + "/logs/a_b.log")
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(PTYSession.logPath(folder: "", filename: ".hidden"), NSHomeDirectory() + "/_hidden")
    }

    func testConcurrentSessionEditAndSharedReloadKeepLocalChangesAndIdentity() {
        let state = PTYSessionProfileOverrides()
        state.beginDivorce()
        let previous = [KEY_GUID: "local", KEY_ORIGINAL_GUID: "parent",
                        KEY_NAME: "old", KEY_BADGE_FORMAT: "one", KEY_SUBTITLE: "before"]
        let pending = [KEY_GUID: "local", KEY_ORIGINAL_GUID: "parent",
                       KEY_NAME: "pane", KEY_SUBTITLE: "before"]
        let parent = [KEY_GUID: "parent", KEY_NAME: "shared", KEY_BADGE_FORMAT: "two", KEY_SUBTITLE: "after"]
        let merged = state.merge(shared: parent, latestSession: pending, previousSession: previous)
        XCTAssertEqual(merged[KEY_GUID] as? String, "local")
        XCTAssertEqual(merged[KEY_ORIGINAL_GUID] as? String, "parent")
        XCTAssertEqual(merged[KEY_NAME] as? String, "pane")
        XCTAssertEqual(merged[KEY_SUBTITLE] as? String, "after")
        XCTAssertNil(merged[KEY_BADGE_FORMAT])
        XCTAssertEqual(state.fields, [KEY_GUID, KEY_ORIGINAL_GUID, KEY_NAME, KEY_BADGE_FORMAT])

        let split = PTYSessionProfileOverrides()
        split.inherit(from: state, decree: "split")
        state.remarry(original: parent)
        XCTAssertFalse(state.isDivorced)
        XCTAssertTrue(state.fields.isEmpty)
        XCTAssertEqual(state.original?[KEY_GUID] as? String, "parent")
        XCTAssertTrue(split.isDivorced)
        XCTAssertTrue(split.contains(KEY_NAME))
        XCTAssertTrue(split.contains(KEY_BADGE_FORMAT))
    }

    @MainActor
    func testDeferredProfilePatchesAccumulateUntilReloadAndKeepOriginal() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let parent = try XCTUnwrap(ProfileModel.freshGuid())
        session.profile = [KEY_GUID: parent, KEY_NAME: "parent", KEY_BADGE_FORMAT: "old"]
        session.setSessionSpecificProfileValues([KEY_NAME: "parent"], reload: false)
        XCTAssertFalse(session.isDivorced)

        session.setSessionSpecificProfileValues([KEY_NAME: "local"], reload: false)
        let guid = try XCTUnwrap(session.justProfile[KEY_GUID] as? String)
        let model = try XCTUnwrap(ProfileModel.sessionsInstance())
        defer { model.removeProfile(withGuid: guid) }
        XCTAssertNotEqual(guid, parent)
        XCTAssertEqual(session.justProfile[KEY_ORIGINAL_GUID] as? String, parent)
        XCTAssertEqual(session.originalProfile?[KEY_GUID] as? String, parent)
        XCTAssertEqual(session.justProfile[KEY_NAME] as? String, "parent")
        session.setSessionSpecificProfileValues([KEY_BADGE_FORMAT: NSNull()], reload: false)
        let latest = try XCTUnwrap(model.bookmark(withGuid: guid))
        XCTAssertEqual(latest[KEY_NAME] as? String, "local")
        XCTAssertNil(latest[KEY_BADGE_FORMAT])

        XCTAssertTrue(session.reloadProfile())
        XCTAssertFalse(session.reloadProfile())
        XCTAssertEqual(session.justProfile[KEY_NAME] as? String, "local")
        XCTAssertNil(session.justProfile[KEY_BADGE_FORMAT])
        XCTAssertEqual(session.originalProfile?[KEY_NAME] as? String, "parent")
        XCTAssertTrue(session.overriddenProfileFields.contains(KEY_BADGE_FORMAT))
        session.remarry()
        XCTAssertFalse(session.isDivorced)
        XCTAssertTrue(session.overriddenProfileFields.isEmpty)
    }

    @MainActor
    func testProfileReplacementPreservesPaneNameAndOuterResizeGuard() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let original = try XCTUnwrap(ProfileModel.freshGuid())
        let replacement = try XCTUnwrap(ProfileModel.freshGuid())
        session.profile = [KEY_GUID: original, KEY_NAME: "pane"]
        session.withWindowAdjustmentDisabled {
            session.setProfile([KEY_GUID: replacement, KEY_NAME: "new"], preservingName: true, adjustWindow: true)
            XCTAssertTrue(session.swiftState.geometryAndBindingsCoordinator.windowAdjustmentDisabled)
        }
        XCTAssertFalse(session.swiftState.geometryAndBindingsCoordinator.windowAdjustmentDisabled)
        XCTAssertEqual(session.justProfile[KEY_NAME] as? String, "pane")
        XCTAssertEqual(session.originalProfile?[KEY_NAME] as? String, "new")
        XCTAssertEqual(session.originalProfile?[KEY_GUID] as? String, replacement)
        XCTAssertFalse(session.isDivorced)
    }

    @MainActor
    func testBadgeObserverIsReusedUntilItsFormatChanges() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let application = PTYSessionProfileApplication()
        let profile = [KEY_BADGE_FORMAT: "badge", KEY_SUBTITLE: "title"]
        application.applyLabels(profile, to: session)
        let first = try XCTUnwrap(application.badge)
        application.applyLabels(profile, to: session)
        XCTAssertTrue(first === application.badge)
        application.applyLabels([KEY_BADGE_FORMAT: "replacement"], to: session)
        XCTAssertFalse(first === application.badge)
        XCTAssertEqual(application.badge?.swiftyString, "replacement")
    }

    @MainActor
    func testUnknownProfileEnumValuesDoNotInheritTheLastProfile() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = fixture.addTab()
        let view = try XCTUnwrap(session.textview)
        session.endAction = .restart
        session.thinStrokes = .never
        view.blinkAllowed = false
        let invalid: [AnyHashable: Any] = [KEY_SESSION_END_ACTION: 999, KEY_CURSOR_TYPE: 999,
                                           KEY_THIN_STROKES: 999, KEY_BLINK_ALLOWED: true]
        PTYSessionProfileApplication().applyBehavior(invalid, to: session)
        session.applyProfileTypography(invalid)
        XCTAssertEqual(session.endAction, .default)
        XCTAssertEqual(session.thinStrokes, .retinaOnly)
        XCTAssertTrue(view.blinkAllowed)
    }

    @MainActor
    func testProfileReloadPreservesRuntimeLockAndBufferingButUpdatesOtherSettings() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let state = PTYSessionProfileApplication()
        let initial = [KEY_DEFAULT_PANE_LOCKED: true, KEY_BUFFER_BY_DEFAULT: true, KEY_AMBIGUOUS_DOUBLE_WIDTH: false]
        state.applyBehavior(initial, to: session)
        XCTAssertTrue(session.locked)
        XCTAssertTrue(session.swiftState.inputQueueCoordinator.buffering)
        session.locked = false
        session.swiftState.inputQueueCoordinator.buffering = false
        var replacement = initial
        replacement[KEY_AMBIGUOUS_DOUBLE_WIDTH] = true
        state.applyBehavior(replacement, to: session)
        XCTAssertFalse(session.locked)
        XCTAssertFalse(session.swiftState.inputQueueCoordinator.buffering)
        XCTAssertTrue(session.treatAmbiguousWidthAsDoubleWidth)
    }

    @MainActor
    func testDisablingPasteBracketingClearsActiveTerminalModeImmediately() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            guard let terminal = state.terminal else { return XCTFail("Expected an enabled terminal") }
            terminal.allowPasteBracketing = true
            terminal.bracketedPasteMode = true
            session.applyTerminalModes(from: [KEY_ALLOW_PASTE_BRACKETING: true], terminal: terminal)
            XCTAssertTrue(terminal.bracketedPasteMode)
            session.applyTerminalModes(from: [KEY_ALLOW_PASTE_BRACKETING: false], terminal: terminal)
            XCTAssertFalse(terminal.allowPasteBracketing)
            XCTAssertFalse(terminal.bracketedPasteMode)
        })
    }

    func testProfileMergeUsesLatestLocalEditsAndReleasesMatchingOverrides() {
        let state = PTYSessionProfileOverrides()
        state.beginDivorce()
        let shared = [KEY_GUID: "shared", "Triggers": "baseline", "Font": "font", "Removed": "was"]
        let local = [KEY_GUID: "pane", KEY_ORIGINAL_GUID: "shared", "Triggers": "local", "Font": "font"]
        state.sessionChanged(from: shared, to: local, shared: shared)
        let current = [KEY_GUID: "pane", KEY_ORIGINAL_GUID: "shared", "Triggers": "editor-updated", "Font": "font"]
        let updated = [KEY_GUID: "shared", "Triggers": "baseline", "Font": "new font", "Added": "from parent"]
        let merged = state.merge(shared: updated, latestSession: current)
        XCTAssertEqual(merged["Triggers"] as? String, "editor-updated")
        XCTAssertEqual(merged["Font"] as? String, "new font")
        XCTAssertEqual(merged["Added"] as? String, "from parent")
        XCTAssertNil(merged["Removed"])
        XCTAssertEqual(merged[KEY_GUID] as? String, "pane")
        var matching = updated
        matching["Triggers"] = "editor-updated"
        _ = state.merge(shared: matching, latestSession: merged)
        XCTAssertFalse(state.contains("Triggers"))
        XCTAssertTrue(state.contains(KEY_GUID))
    }

    func testProfilePatchCannotReplaceIdentityAndRetainsIntentionalRemoval() {
        let state = PTYSessionProfileOverrides()
        state.beginDivorce()
        let original = [KEY_GUID: "pane", "onlyLocal": "value"]
        let changes: [String: Any] = [KEY_GUID: "foreign", "onlyLocal": NSNull()]
        let next = PTYSessionProfileOverrides.profile(original, applying: changes)
        XCTAssertEqual(next[KEY_GUID] as? String, "pane")
        XCTAssertNil(next["onlyLocal"])
        state.sessionChanged(from: original, to: next, shared: [KEY_GUID: "shared"])
        let inherited = state.merge(shared: [KEY_GUID: "shared", "onlyLocal": "new parent value"], latestSession: next)
        XCTAssertNil(inherited["onlyLocal"])
        XCTAssertFalse(PTYSessionProfileOverrides.modifications([KEY_GUID: "foreign"], change: original))
        let keys = Set(state.arrangementFields(profile: inherited, replacement: ["extra": true]) ?? [])
        XCTAssertTrue(keys.isSuperset(of: ["onlyLocal", "extra", KEY_GUID]))
    }


    func testAutomaticProfileSwitchFontZoomDelta() {
        XCTAssertEqual(
            PTYSessionAutomaticProfileSwitchPolicy.fontZoomDelta(
                preserveFontSize: true,
                currentPointSize: 16,
                originalPointSize: 12
            ),
            4
        )
        XCTAssertEqual(
            PTYSessionAutomaticProfileSwitchPolicy.fontZoomDelta(
                preserveFontSize: false,
                currentPointSize: 16,
                originalPointSize: 12
            ),
            0
        )
    }

    func testFilteredDivorcedOverridesExcludesGuidAndFontKeysOnlyWhenZoomed() {
        let overridden: Set<String> = [
            KEY_GUID,
            KEY_ORIGINAL_GUID,
            KEY_NORMAL_FONT,
            KEY_NON_ASCII_FONT,
            KEY_FONT_CONFIG,
            KEY_NAME
        ]
        let saved: [AnyHashable: Any] = [
            KEY_GUID: "g1",
            KEY_ORIGINAL_GUID: "g0",
            KEY_NORMAL_FONT: "Menlo 12",
            KEY_NON_ASCII_FONT: "Monaco 12",
            KEY_FONT_CONFIG: "cfg",
            KEY_NAME: "Custom"
        ]

        let zoomed = PTYSessionAutomaticProfileSwitchPolicy.filteredDivorcedOverrides(
            overriddenFields: overridden,
            savedProfileValues: saved,
            fontZoomDelta: 2
        )
        XCTAssertNil(zoomed[KEY_GUID])
        XCTAssertNil(zoomed[KEY_ORIGINAL_GUID])
        XCTAssertNil(zoomed[KEY_NORMAL_FONT])
        XCTAssertNil(zoomed[KEY_NON_ASCII_FONT])
        XCTAssertNil(zoomed[KEY_FONT_CONFIG])
        XCTAssertEqual(zoomed[KEY_NAME] as? String, "Custom")

        let unzoomed = PTYSessionAutomaticProfileSwitchPolicy.filteredDivorcedOverrides(
            overriddenFields: overridden,
            savedProfileValues: saved,
            fontZoomDelta: 0
        )
        XCTAssertNil(unzoomed[KEY_GUID])
        XCTAssertNil(unzoomed[KEY_ORIGINAL_GUID])
        XCTAssertEqual(unzoomed[KEY_NORMAL_FONT] as? String, "Menlo 12")
        XCTAssertEqual(unzoomed[KEY_NON_ASCII_FONT] as? String, "Monaco 12")
        XCTAssertEqual(unzoomed[KEY_FONT_CONFIG] as? String, "cfg")
        XCTAssertEqual(unzoomed[KEY_NAME] as? String, "Custom")
    }

    func testTitleIdentifierPolicy() {
        XCTAssertEqual(
            PTYSessionTitleIdentifierPolicy.uniqueIdentifier(components: .sessionName, titleFuncPlist: nil),
            iTermSessionNameControllerSystemTitleUniqueIdentifier
        )

        let tuple = iTermTuple<NSString, NSString>()
        tuple.firstObject = "Display"
        tuple.secondObject = "fn-id"
        XCTAssertEqual(
            PTYSessionTitleIdentifierPolicy.uniqueIdentifier(components: .custom, titleFuncPlist: tuple.plistValue),
            "fn-id"
        )
        XCTAssertNil(
            PTYSessionTitleIdentifierPolicy.uniqueIdentifier(components: .custom, titleFuncPlist: "not-a-tuple")
        )
    }

    func testLoggingTimestampPolicy() {
        XCTAssertTrue(PTYSessionLoggingTimestampPolicy.shouldIncludePlainTextTimestamp(enabled: true, style: .plainText))
        XCTAssertFalse(PTYSessionLoggingTimestampPolicy.shouldIncludePlainTextTimestamp(enabled: false, style: .plainText))
        XCTAssertFalse(PTYSessionLoggingTimestampPolicy.shouldIncludePlainTextTimestamp(enabled: true, style: .raw))
        XCTAssertFalse(PTYSessionLoggingTimestampPolicy.shouldIncludePlainTextTimestamp(enabled: true, style: .HTML))
        XCTAssertFalse(PTYSessionLoggingTimestampPolicy.shouldIncludePlainTextTimestamp(enabled: true, style: .asciicast))
    }

    func testTabStatusNotificationPolicy() {
        XCTAssertFalse(PTYSessionTabStatusNotificationPolicy.shouldPostNotification(previousStatusText: nil, newStatusText: nil, priorityAllowsNotification: true))
        XCTAssertFalse(PTYSessionTabStatusNotificationPolicy.shouldPostNotification(previousStatusText: "wait", newStatusText: "wait", priorityAllowsNotification: true))
        XCTAssertFalse(PTYSessionTabStatusNotificationPolicy.shouldPostNotification(previousStatusText: nil, newStatusText: "wait", priorityAllowsNotification: false))
        XCTAssertTrue(PTYSessionTabStatusNotificationPolicy.shouldPostNotification(previousStatusText: nil, newStatusText: "wait", priorityAllowsNotification: true))
        XCTAssertTrue(PTYSessionTabStatusNotificationPolicy.shouldPostNotification(previousStatusText: "work", newStatusText: "wait", priorityAllowsNotification: true))
    }

    // MARK: - Wave 18

    func testResolveProfileNameChangeForSharedDivorcedAndOverriddenCases() {
        let sharedNoOverride = PTYSessionProfileApplication.resolveProfileNameChange(
            newName: "New",
            existingAutoNameFormat: "Old",
            existingProfileName: "OldProfile",
            hasIconOrTriggerNameOverride: false,
            isDivorced: false,
            overridesName: false,
            originalProfileName: "OrigName",
            sharedProfileName: "SharedName"
        )
        XCTAssertEqual(sharedNoOverride, .init(autoNameFormat: "New", profileName: "OrigName"))

        let sharedWithIcon = PTYSessionProfileApplication.resolveProfileNameChange(
            newName: "New",
            existingAutoNameFormat: "Custom",
            existingProfileName: "OldProfile",
            hasIconOrTriggerNameOverride: true,
            isDivorced: false,
            overridesName: false,
            originalProfileName: "OrigName",
            sharedProfileName: "SharedName"
        )
        XCTAssertEqual(sharedWithIcon, .init(autoNameFormat: "Custom", profileName: "OrigName"))

        let divorcedOverride = PTYSessionProfileApplication.resolveProfileNameChange(
            newName: "Local",
            existingAutoNameFormat: "Icon",
            existingProfileName: "Fallback",
            hasIconOrTriggerNameOverride: true,
            isDivorced: true,
            overridesName: true,
            originalProfileName: "OrigName",
            sharedProfileName: "SharedName"
        )
        XCTAssertEqual(divorcedOverride, .init(autoNameFormat: "Local", profileName: "SharedName"))

        let divorcedMissingShared = PTYSessionProfileApplication.resolveProfileNameChange(
            newName: "Local",
            existingAutoNameFormat: nil,
            existingProfileName: "Fallback",
            hasIconOrTriggerNameOverride: false,
            isDivorced: true,
            overridesName: true,
            originalProfileName: "OrigName",
            sharedProfileName: nil
        )
        XCTAssertEqual(divorcedMissingShared, .init(autoNameFormat: "Local", profileName: "Fallback"))
    }

    func testProfileApplicationPoliciesTmuxSyncLibtickitTabColorAndPresetModes() {
        XCTAssertFalse(PTYSessionProfileApplication.shouldMarkTmuxTitleOutOfSync(
            isTmuxClient: false, currentProfileName: "A", newProfileName: "B"
        ))
        XCTAssertTrue(PTYSessionProfileApplication.shouldMarkTmuxTitleOutOfSync(
            isTmuxClient: true, currentProfileName: nil, newProfileName: "B"
        ))
        XCTAssertTrue(PTYSessionProfileApplication.shouldMarkTmuxTitleOutOfSync(
            isTmuxClient: true, currentProfileName: "A", newProfileName: "B"
        ))
        XCTAssertFalse(PTYSessionProfileApplication.shouldMarkTmuxTitleOutOfSync(
            isTmuxClient: true, currentProfileName: "A", newProfileName: "A"
        ))

        XCTAssertTrue(PTYSessionProfileApplication.shouldEnableCSIuForLibtickit(modifyOtherKeysSetting: -1, profileWantsTickit: true))
        XCTAssertFalse(PTYSessionProfileApplication.shouldEnableCSIuForLibtickit(modifyOtherKeysSetting: -1, profileWantsTickit: false))
        XCTAssertFalse(PTYSessionProfileApplication.shouldEnableCSIuForLibtickit(modifyOtherKeysSetting: 2, profileWantsTickit: true))

        XCTAssertEqual(PTYSessionProfileApplication.tmuxTabColorString(useTabColor: false, color: .red), iTermTmuxTabColorNone)
        XCTAssertEqual(PTYSessionProfileApplication.tmuxTabColorString(useTabColor: true, color: nil), iTermTmuxTabColorNone)
        XCTAssertEqual(
            PTYSessionProfileApplication.tmuxTabColorString(useTabColor: true, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)),
            NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).hexString()
        )

        XCTAssertFalse(PTYSessionProfileApplication.presetUsesModes([KEY_FOREGROUND_COLOR: [:]]))
        XCTAssertTrue(PTYSessionProfileApplication.presetUsesModes([KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX: [:]]))
    }

    func testWave25BellConfigurationAndRevealPolicies() {
        XCTAssertTrue(PTYSessionBellNotificationPolicy.shouldSendNotification(
            flagChanged: true,
            bellOn: true,
            keyIsARepeat: false,
            shouldPostUserNotification: true,
            sendBellAlertEnabled: true
        ))
        XCTAssertFalse(PTYSessionBellNotificationPolicy.shouldSendNotification(
            flagChanged: false,
            bellOn: true,
            keyIsARepeat: false,
            shouldPostUserNotification: true,
            sendBellAlertEnabled: true
        ))
        XCTAssertFalse(PTYSessionBellNotificationPolicy.shouldSendNotification(
            flagChanged: true,
            bellOn: false,
            keyIsARepeat: false,
            shouldPostUserNotification: true,
            sendBellAlertEnabled: true
        ))
        XCTAssertFalse(PTYSessionBellNotificationPolicy.shouldSendNotification(
            flagChanged: true,
            bellOn: true,
            keyIsARepeat: true,
            shouldPostUserNotification: true,
            sendBellAlertEnabled: true
        ))
        XCTAssertEqual(
            PTYSessionBellNotificationPolicy.notificationDescription(sessionName: "zsh", tabNumber: 3),
            String(
                format: NSLocalizedString("Session “%@” in tab #%d rang the bell.", comment: "User notification"),
                "zsh",
                Int32(3)
            )
        )

        XCTAssertNil(PTYSessionConfigurationPolicy.composerDesiredRows(
            autoComposerEnabled: false,
            promptAllowsAutoComposer: true,
            desiredHeight: 40,
            lineHeight: 16
        ))
        XCTAssertNil(PTYSessionConfigurationPolicy.composerDesiredRows(
            autoComposerEnabled: true,
            promptAllowsAutoComposer: false,
            desiredHeight: 40,
            lineHeight: 16
        ))
        XCTAssertNil(PTYSessionConfigurationPolicy.composerDesiredRows(
            autoComposerEnabled: true,
            promptAllowsAutoComposer: true,
            desiredHeight: 40,
            lineHeight: 0
        ))
        XCTAssertEqual(PTYSessionConfigurationPolicy.composerDesiredRows(
            autoComposerEnabled: true,
            promptAllowsAutoComposer: true,
            desiredHeight: 8,
            lineHeight: 16
        ), 1)
        XCTAssertEqual(PTYSessionConfigurationPolicy.composerDesiredRows(
            autoComposerEnabled: true,
            promptAllowsAutoComposer: true,
            desiredHeight: 50,
            lineHeight: 16
        ), 3)

        XCTAssertFalse(PTYSessionProfileSettingRevealPolicy.shouldUseSessionsPreferencePanel(
            isDivorced: false,
            overridesStatusBarLayout: true,
            overridesShowStatusBar: true
        ))
        XCTAssertFalse(PTYSessionProfileSettingRevealPolicy.shouldUseSessionsPreferencePanel(
            isDivorced: true,
            overridesStatusBarLayout: false,
            overridesShowStatusBar: false
        ))
        XCTAssertTrue(PTYSessionProfileSettingRevealPolicy.shouldUseSessionsPreferencePanel(
            isDivorced: true,
            overridesStatusBarLayout: true,
            overridesShowStatusBar: false
        ))
        XCTAssertTrue(PTYSessionProfileSettingRevealPolicy.shouldUseSessionsPreferencePanel(
            isDivorced: true,
            overridesStatusBarLayout: false,
            overridesShowStatusBar: true
        ))
    }
}
