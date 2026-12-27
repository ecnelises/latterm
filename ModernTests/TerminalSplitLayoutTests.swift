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

    func testCompactUsesMeasuredNestedSizesAndLocalOriginsOnBothAxes() {
        let first = SessionView(frame: .zero), top = SessionView(frame: .zero)
        let left = SessionView(frame: .zero), right = SessionView(frame: .zero)
        let last = SessionView(frame: .zero)
        let row = split(vertical: true, [left, right])
        let column = split(vertical: false, [top, row])
        let root = split(vertical: true, [first, column, last])
        let sizes = [first: NSSize(width: 7.5, height: 20), top: NSSize(width: 12, height: 10),
                     left: NSSize(width: 11, height: 20), right: NSSize(width: 14, height: 22),
                     last: NSSize(width: 15, height: 25)]
        let rowWidth = 25 + row.dividerThickness
        let columnHeight = 32 + column.dividerThickness
        let columnX = 7.5 + root.dividerThickness
        let lastX = columnX + rowWidth + root.dividerThickness
        for _ in 0..<2 {
            var measured = [SessionView]()
            TerminalSplitLayout.compact(root) { pane in
                measured.append(pane)
                return sizes[pane]!
            }
            XCTAssertEqual(measured, [first, top, left, right, last])
            XCTAssertEqual(root.frame.size, NSSize(width: lastX + 15, height: columnHeight))
            XCTAssertEqual(column.frame, NSRect(x: columnX, y: 0, width: rowWidth, height: columnHeight))
            XCTAssertEqual(row.frame, NSRect(x: 0, y: 10 + column.dividerThickness, width: rowWidth, height: 22))
            XCTAssertEqual(right.frame.origin, NSPoint(x: 11 + row.dividerThickness, y: 0))
            XCTAssertEqual(last.frame.origin, NSPoint(x: lastX, y: 0))
        }
    }

    func testCompactEmptyRootDoesNotSubtractAPhantomDivider() {
        let root = split(vertical: true, [])
        TerminalSplitLayout.compact(root) { _ in XCTFail("No panes expected"); return .zero }
        XCTAssertEqual(root.frame, .zero)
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

    func testLiveShellPanesKeepBroadcastOutputAndMetalFramesIsolated() throws {
        try withMetalEnabled {
            let fixture = TerminalWindowTestFixture()
            defer { fixture.close() }
            let terminal = fixture.terminal
            let tab = try XCTUnwrap(terminal.currentTab())
            let first = try XCTUnwrap(tab.activeSession)
            let right = fixture.split(first, vertically: true)
            let panes = [first, fixture.split(first, vertically: false),
                         right, fixture.split(right, vertically: false)]
            fixture.window.layoutIfNeeded()
            tab.updateUseMetal()
            // Complete layout before the first display pass. The fixture
            // creates all three splits within a single AppKit turn.
            fixture.window.displayIfNeeded()
            for pane in panes { pane.updateMetalDriver() }
            CATransaction.flush()
            terminal.setBroadcastingSessions([Array(panes.prefix(2)), Array(panes.suffix(2))])

            // No interactive startup files or command evaluation. The second read
            // is a barrier: duplicated broadcasts would displace the end marker.
            let script = #"""
            test -t 0 && test -t 1 && /bin/stty -echo || exit 1
            printf 'ready\n'
            read -rt 60 token || exit 1
            for ((i=0; i<512; i++)); do
                printf '\033[48;2;%sm%s-%s-%04d\033[0m\n' "$2" "$1" "$token" "$i"
            done
            read -rt 60 end || exit 1
            printf '%s\n' "$end"
            read -rt 60 quit
            """#
            let colors = ["255;0;0", "0;255;0", "0;0;255", "255;255;0"]
            for (index, pane) in panes.enumerated() {
                pane.shell.launch(withPath: "/bin/bash",
                                  arguments: ["--noprofile", "--norc", "-c", script, "pane", "\(index)", colors[index]],
                                  environment: ["BASH_ENV": "/dev/null", "PWD": NSTemporaryDirectory()],
                                  customShell: "/bin/bash", gridSize: pane.screen.size, viewSize: pane.screen.viewSize,
                                  maybeScaleFactor: fixture.window.backingScaleFactor, isUTF8: true, completion: { XCTAssertTrue($0) })
            }

            defer { for pane in panes { pane.writeTaskNoBroadcast("quit\n") } }

            // Allocator diagnostics from the test host may precede the first marker.
            @MainActor func received(_ marker: String) -> Bool {
                fixture.waitUntil(marker) {
                    for pane in panes { pane.sync() }
                    return panes.allSatisfy { pane in
                        let screen = pane.screen
                        let visible = screen.numberOfScrollbackLines()..<screen.numberOfLines()
                        return visible.contains {
                            screen.screenCharArray(forLine: $0).stringValue == marker
                        }
                    }
                }
            }
            @MainActor func diagnostics() -> String {
                panes.enumerated().map { index, pane in
                    pane.sync()
                    let screen = pane.screen
                    let rows = screen.numberOfScrollbackLines()..<screen.numberOfLines()
                    let lines = rows.map { screen.screenCharArray(forLine: $0).stringValue }
                        .filter { !$0.isEmpty }
                    var fd = pollfd(fd: pane.shell.fd, events: Int16(POLLIN), revents: 0)
                    _ = poll(&fd, 1, 0)
                    return "pane \(index) pid=\(pane.shell.pid) fd=\(fd.fd) events=\(fd.revents)" +
                        " paused=\(pane.shell.paused) wantsRead=\(pane.shell.wantsRead)" +
                        " metal=\(pane.useMetal) reason=\(tab.metalUnavailableReason.rawValue)" +
                        " window=\(fixture.window.occlusionState.rawValue)" +
                        " alpha=\(pane.view?.metalView?.alphaValue ?? -1)" +
                        " size=\(pane.view?.metalView?.drawableSize ?? .zero)" +
                        " suppressed=\(pane.textview?.suppressDrawing == true)" +
                        " drawingHelper=\(pane.textview?.drawingHelperIsValid == true)" +
                        " exited=\(pane.exited) grid=\(pane.screen.width())x\(pane.screen.height())" +
                        " output=\(pane.shell.hasOutput) rows=\(lines.suffix(3))"
                }.joined(separator: "\n")
            }
            guard received("ready") else { return XCTFail("Not all PTYs became ready\n\(diagnostics())") }
            let action = try XCTUnwrap(iTermKeyBindingAction.withAction(.ACTION_TEXT, parameter: "left\n",
                                                                        escaping: .none, applyMode: .broadcasting))
            first.perform(action, event: nil)
            right.writeTask("right\n")
            for pane in panes { pane.writeTaskNoBroadcast("end\n") }
            guard received("end") else { return XCTFail("Missing or displaced end marker\n\(diagnostics())") }
            let displayed = fixture.waitUntil("Metal drew all panes") {
                panes.allSatisfy { $0.view?.metalView?.alphaValue == 1 && $0.textview?.suppressDrawing == true }
            }
            // A delayed onscreen transition must still report a failure.
            // Validate every row and capture the GPU output independently
            // so the failure distinguishes presentation from rendering.
            XCTAssertTrue(displayed, "Missing Metal frame\n\(diagnostics())")
            for (index, pane) in panes.enumerated() {
                let token = index < 2 ? "left" : "right"
                let end = pane.screen.numberOfLines() - 2
                let start = end - 512
                guard start > 0 else { return XCTFail("Incomplete scrollback") }
                XCTAssertEqual(pane.screen.screenCharArray(forLine: start - 1).stringValue, "ready")
                for row in 0..<512 {
                    let line = pane.screen.screenCharArray(forLine: start + Int32(row))
                    XCTAssertEqual(line.stringValue, "\(index)-\(token)-" + String(format: "%04d", row))
                }
                XCTAssertTrue(pane.useMetal)
                pane.updateMetalDriver()
                try checkMetalCapture(try XCTUnwrap(pane.view), index: index)
            }
        }
    }

    private func checkMetalCapture(_ view: SessionView, index: Int) throws {
        let image = try XCTUnwrap(view.drawMetalFrameToImage(), "Pane \(index)")
        let metal = try XCTUnwrap(view.metalView)
        XCTAssertEqual(image.size, metal.convertFromBacking(NSRect(origin: .zero, size: metal.drawableSize)).size)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        var samples = [0, 0, 0, 0]
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let (r, g, b) = (c.redComponent, c.greenComponent, c.blueComponent)
                if r > max(g, b) + 0.25 { samples[0] += 1 }
                if g > max(r, b) + 0.25 { samples[1] += 1 }
                if b > max(r, g) + 0.25 { samples[2] += 1 }
                if min(r, g) > b + 0.25 { samples[3] += 1 }
            }
        }
        XCTAssertGreaterThan(samples[index], 3, "Pane \(index) colors: \(samples)")
        XCTAssertEqual(samples[index], samples.max(), "Pane \(index) colors: \(samples)")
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
            tab.setTmuxController(controller)
            defer {
                tab.setTmuxController(nil)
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
