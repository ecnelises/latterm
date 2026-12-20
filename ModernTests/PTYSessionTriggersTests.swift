//
//  PTYSessionTriggersTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionTriggersTests: XCTestCase {
    func testScreenUsesSwiftExecutorAndBufferChangesAreIdempotent() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let delegate: VT100ScreenDelegate = session
        let executor = delegate.triggerExecutor
        XCTAssertTrue(executor === session)
        XCTAssertTrue(executor.triggerSideEffectVariableScope() === session.genericScope)
        for value in [true, true, false, false] {
            executor.triggerSessionSetBufferInput(value)
            XCTAssertEqual(session.buffering, value)
        }
    }

    func testTriggerMenuUsesLiveProfileAndIgnoresRemovedRows() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let triggers: [[AnyHashable: Any]] = [
            [kTriggerNameKey: "Named", kTriggerRegexKey: "ignored", kTriggerActionKey: "BellTrigger"],
            [kTriggerNameKey: "", kTriggerRegexKey: "done", kTriggerActionKey: "BellTrigger", kTriggerDisabledKey: "YES"]
        ]
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_TRIGGERS: triggers]
        let rows = session.triggerTuples()
        XCTAssertEqual(rows.compactMap { $0.firstObject as String? }, ["Named", "done"])
        XCTAssertEqual(rows.compactMap { $0.secondObject?.boolValue }, [true, false])
        XCTAssertTrue(session.anyTriggerCanBeEnabled())
        XCTAssertTrue(session.anyTriggerCanBeDisabled())
        session.toggleTriggerEnabled(at: -1)
        session.toggleTriggerEnabled(at: triggers.count)
        XCTAssertFalse(session.isDivorced)
        session.toggleTrigger(index: 1)
        XCTAssertFalse(session.anyTriggerCanBeEnabled())
        session.setAllTriggersEnabled(false)
        XCTAssertFalse(session.anyTriggerCanBeDisabled())
        session.setAllTriggersEnabled(true)
        XCTAssertFalse(session.anyTriggerCanBeEnabled())
        XCTAssertEqual(session.triggerTuples().compactMap { $0.firstObject as String? }, ["Named", "done"])
    }

    func testAddingALocalTriggerPreservesExistingRows() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!]
        session.addTrigger([kTriggerRegexKey: "first", kTriggerActionKey: "BellTrigger"], updateProfile: false)
        session.addTrigger([kTriggerRegexKey: "second", kTriggerActionKey: "BellTrigger"], updateProfile: false)
        XCTAssertEqual(session.triggerTuples().compactMap { $0.firstObject as String? }, ["first", "second"])
        XCTAssertTrue(session.overriddenProfileFields.contains(KEY_TRIGGERS))
        XCTAssertEqual(PTYSessionTriggerSupport.menuTitle(for: [:]), "(Unnamed trigger)")
    }

    func testTriggerNamesFormatsTitlesStripsEllipsisAndSkipsInvalidDicts() throws {
        let dicts: [[AnyHashable: Any]] = [
            [
                kTriggerActionKey: "AlertTrigger",
                kTriggerRegexKey: "fatal error"
            ],
            [
                kTriggerActionKey: "BellTrigger",
                kTriggerRegexKey: "done"
            ],
            [
                kTriggerActionKey: "NotARealTriggerClass",
                kTriggerRegexKey: "ignored"
            ],
            [
                kTriggerRegexKey: "missing action"
            ]
        ]

        let alertTrigger = try XCTUnwrap(Trigger(fromUntrustedDict: dicts[0]))
        let bellTrigger = try XCTUnwrap(Trigger(fromUntrustedDict: dicts[1]))
        XCTAssertTrue(type(of: alertTrigger).title.hasSuffix("…"))

        let names = PTYSessionTriggerSupport.triggerNames(from: dicts)
        XCTAssertEqual(names, [
            "\(type(of: alertTrigger).title.removingSuffix("…")) — fatal error",
            "\(type(of: bellTrigger).title.removingSuffix("…")) — done"
        ])
    }

    func testEnabledTriggerIndexesFiltersDisabledEntries() {
        let dicts: [[AnyHashable: Any]] = [
            [kTriggerActionKey: "BellTrigger"],
            [kTriggerActionKey: "BellTrigger", kTriggerDisabledKey: true],
            [kTriggerActionKey: "BellTrigger", kTriggerDisabledKey: false],
            [kTriggerActionKey: "BellTrigger", kTriggerDisabledKey: NSNumber(value: 1)]
        ]

        let indexes = PTYSessionTriggerSupport.enabledTriggerIndexes(from: dicts)
        XCTAssertEqual(indexes, IndexSet([0, 2]))
    }

    func testScrollRangeForStopScrollingInBounds() {
        let range = PTYSessionTriggerSupport.scrollRangeForStopScrolling(
            absLine: 150,
            totalScrollbackOverflow: 100,
            screenHeight: 24,
            numberOfLines: 80
        )
        XCTAssertEqual(range?.location, 27)
        XCTAssertEqual(range?.length, 24)
    }

    func testScrollRangeForStopScrollingNegativeAfterOverflowReturnsNil() {
        let range = PTYSessionTriggerSupport.scrollRangeForStopScrolling(
            absLine: 99,
            totalScrollbackOverflow: 100,
            screenHeight: 24,
            numberOfLines: 80
        )
        XCTAssertNil(range)
    }

    func testScrollRangeForStopScrollingBeyondNumberOfLinesReturnsNil() {
        let range = PTYSessionTriggerSupport.scrollRangeForStopScrolling(
            absLine: 181,
            totalScrollbackOverflow: 100,
            screenHeight: 24,
            numberOfLines: 80
        )
        XCTAssertNil(range)
    }

    func testScrollRangeForStopScrollingNearTopClampsLocationToZero() {
        let range = PTYSessionTriggerSupport.scrollRangeForStopScrolling(
            absLine: 105,
            totalScrollbackOverflow: 100,
            screenHeight: 24,
            numberOfLines: 80
        )
        XCTAssertEqual(range?.location, 0)
        XCTAssertEqual(range?.length, 24)
    }

    func testScrollRangeForStopScrollingClampsNonPositiveScreenHeightToOne() {
        let range = PTYSessionTriggerSupport.scrollRangeForStopScrolling(
            absLine: 110,
            totalScrollbackOverflow: 100,
            screenHeight: 0,
            numberOfLines: 80
        )
        XCTAssertEqual(range?.location, 10)
        XCTAssertEqual(range?.length, 1)
    }

    func testCanEnterWorkgroup() {
        XCTAssertTrue(PTYSessionTriggerSupport.canEnterWorkgroup(hasWorkgroup: false, isRestoring: false))
        XCTAssertFalse(PTYSessionTriggerSupport.canEnterWorkgroup(hasWorkgroup: true, isRestoring: false))
        XCTAssertFalse(PTYSessionTriggerSupport.canEnterWorkgroup(hasWorkgroup: false, isRestoring: true))
        XCTAssertFalse(PTYSessionTriggerSupport.canEnterWorkgroup(hasWorkgroup: true, isRestoring: true))
    }

    func testCanExitWorkgroup() {
        XCTAssertFalse(PTYSessionTriggerSupport.canExitWorkgroup(hasWorkgroup: false, leaderOnly: false, isLeader: true))
        XCTAssertFalse(PTYSessionTriggerSupport.canExitWorkgroup(hasWorkgroup: false, leaderOnly: true, isLeader: true))
        XCTAssertTrue(PTYSessionTriggerSupport.canExitWorkgroup(hasWorkgroup: true, leaderOnly: false, isLeader: false))
        XCTAssertTrue(PTYSessionTriggerSupport.canExitWorkgroup(hasWorkgroup: true, leaderOnly: false, isLeader: true))
        XCTAssertFalse(PTYSessionTriggerSupport.canExitWorkgroup(hasWorkgroup: true, leaderOnly: true, isLeader: false))
        XCTAssertTrue(PTYSessionTriggerSupport.canExitWorkgroup(hasWorkgroup: true, leaderOnly: true, isLeader: true))
    }
}
