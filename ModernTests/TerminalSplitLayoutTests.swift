import Metal
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalSplitLayoutTests: XCTestCase {
    private typealias Pane = TerminalSplitLayout.PaneLength

    private func split(vertical: Bool, _ children: [NSView]) -> NSSplitView {
        let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 180, height: 120))
        split.dividerStyle = .thin
        split.isVertical = vertical
        children.forEach { split.addSubview($0) }
        return split
    }

    func testLockedPaneDeterminesBreadthAcrossNestedSplits() {
        let top = SessionView(frame: .zero)
        let bottom = SessionView(frame: .zero)
        let right = SessionView(frame: .zero)
        let column = split(vertical: false, [top, bottom])
        let root = split(vertical: true, [column, right])
        let sizes = [top: NSSize(width: 50, height: 13),
                     bottom: NSSize(width: 40, height: 20),
                     right: NSSize(width: 100, height: 60)]
        let measured = TerminalSplitLayout.size(of: root, lockedPane: bottom) { sizes[$0]! }
        XCTAssertEqual(measured, NSSize(width: 140 + root.dividerThickness, height: 33 + column.dividerThickness))
        let unlocked = TerminalSplitLayout.size(of: root, lockedPane: nil) { sizes[$0]! }
        XCTAssertEqual(unlocked, NSSize(width: 150 + root.dividerThickness, height: 60))
    }

    func testFractionalPaneMeasurementsKeepTheFirstBreadthWithinAWholePoint() {
        let first = SessionView(frame: .zero)
        let second = SessionView(frame: .zero)
        let root = split(vertical: true, [first, second])
        let size = TerminalSplitLayout.size(of: root, lockedPane: nil) { pane in
            NSSize(width: 20, height: pane === first ? 16.25 : 16.75)
        }
        XCTAssertEqual(size.height, 16.25)
    }

    func testZeroLengthPanesShareAvailableSpaceIncludingTheRemainder() {
        let panes = Array(repeating: Pane(previous: 0, minimum: 0, maximum: 200), count: 3)
        XCTAssertEqual(TerminalSplitLayout.lengths(for: panes, available: 100, respectPinning: true), [34, 33, 33])
        XCTAssertEqual(TerminalSplitLayout.lengths(for: panes, available: 2, respectPinning: true), [0, 1, 1])
    }

    func testPinnedWidthRedistributesOnlyTheAvailableRemainder() {
        let panes = [Pane(previous: 50, minimum: 50, maximum: 50),
                     Pane(previous: 50, minimum: 5, maximum: 250)]
        XCTAssertEqual(TerminalSplitLayout.lengths(for: panes, available: 250, respectPinning: true), [50, 200])
        XCTAssertNil(TerminalSplitLayout.lengths(for: panes, available: 20, respectPinning: true))
    }

    func testInfeasibleMinimaFallBackToTheOriginalProportions() {
        let panes = [Pane(previous: 10, minimum: 80, maximum: 100),
                     Pane(previous: 30, minimum: 80, maximum: 100)]
        XCTAssertEqual(TerminalSplitLayout.lengths(for: panes, available: 40, respectPinning: false), [10, 30])
    }

    func testResizePreservesSharedDividerAndMatchesCellRemainders() {
        let first = SessionView(frame: .zero)
        let second = SessionView(frame: .zero)
        let root = split(vertical: true, [first, second])
        let available = root.frame.width - root.dividerThickness
        first.frame.size.width = 50
        second.frame.size.width = 50
        XCTAssertTrue(TerminalSplitLayout.resize(root, lockedPane: nil, respectPinning: true,
                                                 minimumSize: { _ in .zero }, idealSize: { _ in .zero }) { pane, _ in
            pane === first ? 3 : -3
        })
        XCTAssertEqual(first.frame.width + second.frame.width, available)
        XCTAssertEqual(second.frame.minX, first.frame.maxX + root.dividerThickness)
        XCTAssertGreaterThan(second.frame.width, first.frame.width)
        XCTAssertEqual(first.frame.height, root.frame.height)
    }

    private func withMetalEnabled(_ body: () throws -> Void) throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "A Metal device is required")
        let preferences = [kPreferenceKeyUseMetal: true, kPreferenceKeyDisableInLowPowerMode: false,
                           kPreferenceKeyDisableMetalWhenUnplugged: false]
        let saved = preferences.map { ($0.key, iTermPreferences.bool(forKey: $0.key)) }
        for (key, value) in preferences { iTermPreferences.setBool(value, forKey: key) }
        defer { for (key, value) in saved { iTermPreferences.setBool(value, forKey: key) } }
        try body()
    }

    func testLiveWindowResizeKeepsTheMetalViewAttachedAndResizesItsDrawable() throws {
        try withMetalEnabled {
            let fixture = TerminalWindowTestFixture()
            defer { fixture.close() }
            let tab = try XCTUnwrap(fixture.terminal.currentTab())
            let session = try XCTUnwrap(tab.activeSession)
            let pane = try XCTUnwrap(session.view)
            tab.updateUseMetal()
            let metal = try XCTUnwrap(pane.metalView, "Metal unavailable: \(tab.metalUnavailableReason.rawValue)")
            let window = fixture.window
            let delegate = try XCTUnwrap(window.delegate)
            delegate.windowWillStartLiveResize?(Notification(name: NSWindow.willStartLiveResizeNotification, object: window))
            defer { delegate.windowDidEndLiveResize?(Notification(name: NSWindow.didEndLiveResizeNotification, object: window)) }
            tab.updateUseMetal()
            let previous = pane.bounds.size
            window.setContentSize(NSSize(width: window.contentView!.frame.width + 100,
                                         height: window.contentView!.frame.height + 60))
            window.layoutIfNeeded()
            XCTAssertTrue(session.useMetal)
            XCTAssertTrue(pane.metalView === metal)
            XCTAssertNotEqual(pane.bounds.size, previous)
            XCTAssertEqual(metal.frame, pane.bounds)
            XCTAssertEqual(metal.drawableSize, metal.convertToBacking(metal.bounds).size)
        }
    }

    func testSixVisiblePanesKeepTheirMetalSurfaces() throws {
        try withMetalEnabled {
            let fixture = TerminalWindowTestFixture()
            defer { fixture.close() }
            let tab = try XCTUnwrap(fixture.terminal.currentTab())
            let first = try XCTUnwrap(tab.activeSession)
            let right = fixture.split(first, vertically: true)
            let bottomLeft = fixture.split(first, vertically: false)
            let bottomRight = fixture.split(right, vertically: false)
            let middleLeft = fixture.split(bottomLeft, vertically: false)
            let middleRight = fixture.split(bottomRight, vertically: false)
            fixture.window.layoutIfNeeded()
            tab.updateUseMetal()
            for session in [first, right, bottomLeft, bottomRight, middleLeft, middleRight] {
                XCTAssertTrue(session.useMetal, "Unavailable reason: \(tab.metalUnavailableReason.rawValue)")
                let pane = try XCTUnwrap(session.view)
                let metal = try XCTUnwrap(pane.metalView)
                XCTAssertTrue(metal.window === fixture.window)
                XCTAssertEqual(metal.frame, pane.bounds)
            }
        }
    }

    func testFileDropTargetsRemainAboveTheClipViewWithoutReplacingTheMetalSurface() throws {
        try withMetalEnabled {
            let fixture = TerminalWindowTestFixture()
            defer { fixture.close() }
            let tab = try XCTUnwrap(fixture.terminal.currentTab())
            let session = try XCTUnwrap(tab.activeSession)
            let text = try XCTUnwrap(session.textview)
            let scroll = try XCTUnwrap(text.enclosingScrollView)
            tab.updateUseMetal()
            let original = try XCTUnwrap(session.view?.metalView)

            let point = fixture.center(of: text)
            text.updateFileDropTargets(atWindowPoint: point, visible: true)
            let overlay = try XCTUnwrap(scroll.subviews.compactMap { $0 as? TerminalFileDropOverlay }.first)
            tab.updateUseMetal()
            XCTAssertTrue(session.view?.metalView === original)
            XCTAssertEqual(overlay.frame, scroll.contentView.frame)
            XCTAssertGreaterThan(try XCTUnwrap(scroll.subviews.firstIndex(of: overlay)),
                                 try XCTUnwrap(scroll.subviews.firstIndex(of: scroll.contentView)))
            XCTAssertNil(overlay.hitTest(.zero))
            text.updateFileDropTargets(atWindowPoint: .zero, visible: true)
            XCTAssertEqual(overlay.windowDropPoint, .zero)
            text.draggingExited(nil)
            XCTAssertNil(overlay.superview)
        }
    }

    func testRemoteDirectoriesSeparatedByLocalRowsRemainSeparateDropTargets() {
        let labels = ["/src", "/src", nil, "/src", "/docs", nil]
        let targets = TerminalFileDropOverlay.targets(in: 10..<16) { labels[$0 - 10] }
        XCTAssertEqual(targets, [.init(label: "/src", lines: 10..<12), .init(label: "/src", lines: 13..<14),
                                 .init(label: "/docs", lines: 14..<15)])
    }

    func testTmuxDividerDragKeepsBothMetalDrawablesSized() throws {
        try withMetalEnabled {
            let fixture = TerminalWindowTestFixture()
            defer { fixture.close() }
            let tab = try XCTUnwrap(fixture.terminal.currentTab())
            let first = try XCTUnwrap(tab.activeSession)
            let second = fixture.split(first, vertically: true)
            fixture.window.layoutIfNeeded()
            let split = try XCTUnwrap(first.view?.superview as? PTYSplitView)
            let drag = try XCTUnwrap(split.delegate)
            let controller = try XCTUnwrap(TmuxController(gateway: nil, clientName: "metal-divider",
                                                          profile: first.profile, profileModel: nil))
            tab.setValue(controller, forKey: "tmuxController_")
            defer {
                tab.setValue(nil, forKey: "tmuxController_")
                TmuxControllerRegistry.sharedInstance().setController(nil, forClient: controller.clientName)
            }
            tab.updateUseMetal()
            let original = try XCTUnwrap(first.view?.metalView)
            drag.splitView(split, draggingWillBeginOfSplit: 0)
            defer { drag.splitView(split, draggingDidEndOfSplit: 0, pixels: .zero) }
            split.setPosition(split.bounds.width * 0.6, ofDividerAt: 0)
            tab.updateUseMetal()
            for session in [first, second] {
                let pane = try XCTUnwrap(session.view)
                let metal = try XCTUnwrap(pane.metalView)
                XCTAssertTrue(session.useMetal)
                XCTAssertEqual(metal.drawableSize, metal.convertToBacking(pane.bounds).size)
            }
            XCTAssertTrue(first.view?.metalView === original)
        }
    }

}
