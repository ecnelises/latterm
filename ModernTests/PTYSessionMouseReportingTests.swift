import AppKit
import XCTest
@testable import iTerm2SharedARC

final class PTYSessionMouseReportingTests: XCTestCase {
    private final class Destination: NSObject, PTYSessionMouseReportingOutput {
        var reports = [Data]()
        var hints = 0
        func writeMouseReport(_ data: Data) { reports.append(data) }
        func showHorizontalScrollInfo() { hints += 1 }
    }

    private let destination = Destination()
    private lazy var mouse = PTYSessionMouseReporting(destination: destination)
    private let output = VT100Output()

    private func report(_ event: NSEvent.EventType, mode: MouseMode, x: Int32 = 1, pointX: CGFloat = 3,
                        button: Int32 = MOUSE_BUTTON_LEFT.rawValue, delta: CGSize = .zero,
                        probe: Bool = false, allowDrag: Bool = false) -> Bool {
        mouse.report(event, mode: mode, output: output, modifiers: 0, button: button,
                     coordinate: VT100GridCoordMake(x, 2), point: CGPoint(x: pointX, y: 4),
                     delta: delta, allowDragBeforeMouseDown: allowDrag, testOnly: probe)
    }

    func testProbeDoesNotPressAndReleaseClearsEvenAfterModeChange() {
        output.mouseFormat = .MOUSE_FORMAT_SGR
        XCTAssertTrue(report(.leftMouseDown, mode: .MOUSE_REPORTING_NORMAL, probe: true))
        XCTAssertFalse(report(.leftMouseUp, mode: .MOUSE_REPORTING_NORMAL))
        XCTAssertTrue(destination.reports.isEmpty)
        XCTAssertTrue(report(.leftMouseDown, mode: .MOUSE_REPORTING_NORMAL))
        XCTAssertEqual(destination.reports, [Data("\u{1b}[<0;2;3M".utf8)])
        XCTAssertFalse(report(.rightMouseUp, mode: .MOUSE_REPORTING_NORMAL))
        XCTAssertFalse(report(.leftMouseUp, mode: .MOUSE_REPORTING_NONE))
        XCTAssertFalse(report(.leftMouseUp, mode: .MOUSE_REPORTING_NORMAL))
        XCTAssertEqual(destination.reports.count, 1)
    }

    func testDragDeduplicatesInCellsOrPixelsAndNormalModeConsumesWithoutWriting() {
        output.mouseFormat = .MOUSE_FORMAT_SGR
        XCTAssertFalse(report(.leftMouseDragged, mode: .MOUSE_REPORTING_BUTTON_MOTION))
        XCTAssertTrue(report(.leftMouseDown, mode: .MOUSE_REPORTING_NORMAL))
        XCTAssertTrue(report(.leftMouseDragged, mode: .MOUSE_REPORTING_NORMAL, x: 2))
        XCTAssertEqual(destination.reports.count, 1)
        XCTAssertFalse(report(.leftMouseDragged, mode: .MOUSE_REPORTING_BUTTON_MOTION, x: 2, pointX: 9))
        output.mouseFormat = .MOUSE_FORMAT_SGR_PIXEL
        XCTAssertTrue(report(.leftMouseDragged, mode: .MOUSE_REPORTING_BUTTON_MOTION, x: 2, pointX: 9))
        XCTAssertEqual(destination.reports.count, 2)
        XCTAssertFalse(report(.mouseMoved, mode: .MOUSE_REPORTING_ALL_MOTION, x: 2, pointX: 9))
        XCTAssertTrue(report(.mouseMoved, mode: .MOUSE_REPORTING_ALL_MOTION, x: 2, pointX: 10))
        XCTAssertTrue(report(.leftMouseUp, mode: .MOUSE_REPORTING_NORMAL))
        XCTAssertTrue(report(.leftMouseDragged, mode: .MOUSE_REPORTING_BUTTON_MOTION, x: 3, pointX: 11, allowDrag: true))
    }

    func testFocusRecoveryUsesOneOfferAndRespectsTheSavedAnswer() throws {
        let suite = "test.focus." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        var offers = [iTermAnnouncementViewController]()
        let announcements = PTYSessionAnnouncementCoordinator(session: nil) { offers.append($0) }
        let recovery = PTYSessionReportRecovery(screen: session.screen, expect: iTermExpect(dry: true),
                                                 announcements: announcements, defaults: defaults)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminal?.reportFocus = true
            recovery.disableOrOffer(.focus, in: state.terminal)
            recovery.disableOrOffer(.focus, in: state.terminal)
        })
        XCTAssertEqual(offers.count, 1)
        offers.first?.completion?(2)
        recovery.dismissFocusOffer()
        let key = "NoSyncTurnOffFocusReportingOnHostChange"
        XCTAssertEqual(defaults.object(forKey: key) as? Bool, false)
        recovery.disableOrOffer(.focus, in: nil)
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.reportFocus, true)
        })
        defaults.removeObject(forKey: key)
        recovery.disableOrOffer(.focus, in: nil)
        XCTAssertEqual(offers.count, 2)
        offers.last?.completion?(1)
        recovery.dismissFocusOffer()
        XCTAssertEqual(defaults.object(forKey: key) as? Bool, true)
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.reportFocus, false)
            terminal?.reportFocus = true
        })
        recovery.disableOrOffer(.focus, in: nil)
        session.screen.performBlock(joinedThreads: { terminal, _, _ in
            XCTAssertEqual(terminal?.reportFocus, false)
        })
        XCTAssertEqual(offers.count, 2)
    }

    func testResizeEchoExpectationIgnoresEscapesAndRetainsAtMostThirtyTwoBytes() {
        let expect = iTermExpect(dry: true)
        let announcements = PTYSessionAnnouncementCoordinator(session: nil) { _ in }
        let recovery = PTYSessionReportRecovery(screen: VT100Screen(), expect: expect, announcements: announcements)
        let first = Data("\u{1b}[<12;34;56M".utf8)
        XCTAssertTrue(recovery.observe(first, kind: .resize))
        XCTAssertTrue(expect.dirty)
        XCTAssertEqual(PTYSessionReportRecovery.echoSuffix(previous: Data(), report: first), Data("12;34;56M".utf8))
        let second = Data("\u{1b}[<7;8;9M".utf8)
        let extended = PTYSessionReportRecovery.echoSuffix(previous: Data("12;34;56M".utf8), report: second)
        XCTAssertEqual(extended, Data("12;34;56M7;8;9M".utf8))
        XCTAssertEqual(PTYSessionReportRecovery.echoSuffix(previous: Data(repeating: 0x61, count: 32),
                                                            report: Data([0x07, 0x01, 0x62])),
                       Data(repeating: 0x61, count: 31) + Data([0x62]))
    }

    func testScrollProbesRequireVerticalDeltaAndScrollRepeatsHaveBoundedMagnitude() {
        let horizontal = CGSize(width: 7, height: 0)
        XCTAssertFalse(report(.scrollWheel, mode: .MOUSE_REPORTING_NORMAL, button: MOUSE_BUTTON_SCROLLRIGHT.rawValue,
                              delta: horizontal, probe: true))
        XCTAssertTrue(report(.scrollWheel, mode: .MOUSE_REPORTING_NORMAL, delta: CGSize(width: 0, height: 1), probe: true))
        XCTAssertTrue(destination.reports.isEmpty)
        XCTAssertEqual(PTYSessionMouseReporting.scrollSteps(delta: horizontal, proportional: true, double: false), 7)
        XCTAssertEqual(PTYSessionMouseReporting.scrollSteps(delta: CGSize(width: -100, height: 1), proportional: true, double: true), 32)
        XCTAssertEqual(PTYSessionMouseReporting.scrollSteps(delta: .zero, proportional: true, double: true), 0)
        XCTAssertEqual(PTYSessionMouseReporting.scrollSteps(delta: horizontal, proportional: false, double: true), 2)
    }
}
