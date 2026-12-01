import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalInstantReplayTests: XCTestCase {
    func testReplayRestoresTheOriginalPaneAndWindowFrame() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let window = fixture.terminal
        let live = try XCTUnwrap(window.currentSession())
        live.screen.dvr = DVR(bufferCapacity: 1 << 20)
        live.screen.save(toDvr: IndexSet())
        let frame = fixture.window.frame

        window.irAdvance(-1)
        let replay = try XCTUnwrap(window.currentSession())
        XCTAssertTrue(replay.live === live)
        XCTAssertTrue(window.inInstantReplay())
        XCTAssertEqual(replay.savedWindowFrameForInstantReplay?.rectValue, frame)
        XCTAssertTrue(window.closeInstantReplay(nil, orTerminateSession: false))

        XCTAssertFalse(window.inInstantReplay())
        XCTAssertTrue(window.currentSession() === live)
        XCTAssertEqual(fixture.window.frame, frame)
        XCTAssertTrue(fixture.window.firstResponder === live.mainResponder)
    }

    func testExportControlsSeekConfirmAndCancel() throws {
        final class Playback: InstantReplayControlsDelegate {
            let recording = DVR(bufferCapacity: 4096)
            var playbackTimestamp: Int64? = 5
            var seeks: [Double] = []
            var exports: [ClosedRange<Int64>] = []
            func seek(to fraction: Double) { seeks.append(fraction) }
            func step(_ direction: Int32) {}
            func export(from start: Int64, to end: Int64) { exports.append(start...end) }
            func replayControlsDidClose() {}
        }
        let playback = Playback()
        let controls = InstantReplayControlsController(playback: playback)
        defer { controls.close() }
        let content = try XCTUnwrap(controls.window?.contentView)
        let buttons = content.subviews.compactMap { $0 as? NSButton }
        let cancel = try XCTUnwrap(buttons.first { !$0.keyEquivalent.isEmpty })
        let confirm = try XCTUnwrap(buttons.first { $0 !== cancel })
        func click(_ button: NSButton) {
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
        }
        XCTAssertTrue(cancel.isHidden)
        click(confirm)
        XCTAssertFalse(cancel.isHidden)
        click(cancel)
        XCTAssertTrue(cancel.isHidden)
        XCTAssertTrue(playback.exports.isEmpty)

        click(confirm)
        click(confirm)
        playback.playbackTimestamp = 15
        click(confirm)
        XCTAssertEqual(playback.seeks, [0, 0, 1])
        XCTAssertEqual(playback.exports, [5...15])
        XCTAssertTrue(cancel.isHidden)
    }

    func testEmptyRecordingKeepsTheLivePaneSelected() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let window = fixture.terminal
        let live = try XCTUnwrap(window.currentSession())
        live.screen.dvr = DVR(bufferCapacity: 4096)
        window.irAdvance(-1)
        XCTAssertTrue(window.currentSession() === live)
        XCTAssertFalse(window.inInstantReplay())
    }
}
