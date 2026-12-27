import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalTabActivityTests: XCTestCase {
    private final class Pane: PTYSession {
        var running = false
        var idle = false
        var eligible = true
        override var isProcessing: Bool { running }
        override var isIdle: Bool { idle }
        override var shouldPostUserNotification: Bool { eligible }
    }

    private let activity = TerminalTabActivity()
    private var alerts = [(PTYSession, TerminalTabActivity.Alert)]()

    @discardableResult
    private func update(_ panes: [Pane], state: PTYTabState = [], foreground: Bool = false,
                        broadcasting: Bool = false, windowAge: Double = 10, viewAge: Double = 10) -> PTYTabState {
        let context = TerminalTabActivity.Context(foreground: foreground, broadcasting: broadcasting,
                                                  sinceWindowResize: windowAge, sinceViewResize: viewAge)
        return activity.update(sessions: panes, state: state, context: context) { self.alerts.append(($0, $1)) }
    }

    func testOutputAndIdleFollowTheProducingPaneAcrossFocusChanges() throws {
        let focused = try XCTUnwrap(Pane(synthetic: true))
        let sibling = try XCTUnwrap(Pane(synthetic: true))
        sibling.running = true
        sibling.newOutput = true
        XCTAssertEqual(update([focused, sibling]), .newOutputState)
        XCTAssertTrue(activity.processing)
        XCTAssertTrue(sibling.havePostedNewOutputNotification)
        XCTAssertFalse(focused.havePostedNewOutputNotification)
        update([sibling, focused])
        XCTAssertEqual(alerts.map { $0.1 }, [.output])
        sibling.running = false
        XCTAssertEqual(update([focused, sibling], state: [.newOutputState, .bellState]), .newOutputState)
        XCTAssertFalse(activity.processing)
        sibling.idle = true
        XCTAssertEqual(update([focused, sibling]), .idleState)
        update([focused, sibling])
        XCTAssertTrue(sibling.havePostedIdleNotification)
        XCTAssertFalse(sibling.havePostedNewOutputNotification)
        sibling.idle = false
        sibling.running = true
        update([focused, sibling])
        XCTAssertEqual(alerts.map { $0.1 }, [.output, .idle, .output])
        XCTAssertTrue(alerts.allSatisfy { $0.0 === sibling })
    }

    func testIdleSiblingCannotClaimOutputFromAnotherPane() throws {
        let running = try XCTUnwrap(Pane(synthetic: true))
        let idle = try XCTUnwrap(Pane(synthetic: true))
        running.running = true
        idle.newOutput = true
        idle.idle = true
        XCTAssertEqual(update([running, idle]), .idleState)
        running.newOutput = true
        XCTAssertEqual(update([running, idle]), .newOutputState)
        XCTAssertEqual(alerts.map { $0.1 }, [.idle, .output])
        XCTAssertTrue(alerts.last?.0 === running)
    }

    func testResizeBroadcastAndForegroundSuppression() throws {
        let pane = try XCTUnwrap(Pane(synthetic: true))
        pane.newOutput = true
        pane.running = true
        XCTAssertEqual(update([pane], windowAge: 1.99), [])
        XCTAssertFalse(pane.newOutput)
        pane.newOutput = true
        XCTAssertEqual(update([pane], windowAge: 2, viewAge: 5), .newOutputState)
        update([pane], broadcasting: true)
        XCTAssertTrue(alerts.isEmpty)
        update([pane])
        XCTAssertEqual(alerts.count, 1)
        pane.eligible = false
        XCTAssertEqual(update([pane], foreground: true), [])
        XCTAssertFalse(activity.processing)
        XCTAssertFalse(pane.havePostedNewOutputNotification)
        XCTAssertEqual(alerts.count, 1)
    }

    func testResizeDoesNotLosePendingIdleAlert() throws {
        let pane = try XCTUnwrap(Pane(synthetic: true))
        pane.running = true
        pane.newOutput = true
        update([pane])
        pane.running = false
        pane.idle = true
        update([pane], windowAge: 1, viewAge: 1)
        XCTAssertTrue(pane.newOutput)
        XCTAssertEqual(alerts.map { $0.1 }, [.output])
        update([pane])
        XCTAssertEqual(alerts.map { $0.1 }, [.output, .idle])
    }

    func testStatusFallbackAndAcknowledgmentAreIndependentOfSessionMutation() {
        let focused = iTermSessionTabStatus(sessionID: "focused")
        focused.statusText = "working"
        let first = iTermSessionTabStatus(sessionID: "first")
        first.statusText = "waiting"
        let second = iTermSessionTabStatus(sessionID: "second")
        second.statusText = "waiting"
        func refresh() {
            activity.updateStatus(active: focused, others: { [first, second] },
                                  priority: { $0 == "waiting" ? 0 : 1 })
        }
        refresh()
        XCTAssertEqual(activity.status?.sessionID, "focused")
        focused.statusText = nil
        refresh()
        XCTAssertEqual(activity.status?.sessionID, "first")
        XCTAssertTrue(activity.prominent)
        activity.acknowledge()
        first.statusText = "working"
        XCTAssertEqual(activity.status?.statusText, "waiting")
        refresh()
        XCTAssertEqual(activity.status?.sessionID, "second")
        XCTAssertFalse(activity.prominent)
        second.statusText = nil
        refresh()
        first.statusText = "waiting"
        refresh()
        XCTAssertTrue(activity.prominent)
        activity.updateStatus(active: nil, others: { [] }, priority: { _ in 0 })
        XCTAssertFalse(activity.prominent)
        XCTAssertEqual(activity.status?.hasActiveStatus, false)
        XCTAssertEqual(first.statusText, "waiting")
    }

    func testChangingFocusRecomputesStatusWithoutNewTerminalOutput() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let left = try XCTUnwrap(tab.activeSession)
        let right = fixture.split(left, vertically: true)
        left.tabStatus?.statusText = "left"
        right.tabStatus?.statusText = "right"
        tab.activeSession = left
        XCTAssertEqual(tab.aggregatedTabStatus?.statusText, "left")
        tab.activeSession = right
        XCTAssertEqual(tab.aggregatedTabStatus?.statusText, "right")
    }
}
