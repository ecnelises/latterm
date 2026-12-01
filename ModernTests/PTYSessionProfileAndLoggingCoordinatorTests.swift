import XCTest
@testable import iTerm2SharedARC

final class PTYSessionProfileAndLoggingCoordinatorTests: XCTestCase {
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
}
