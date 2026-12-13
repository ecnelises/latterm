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

    func testRecordingRoundTripKeepsDisplaySettingsAndFramesOnly() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let screen = try XCTUnwrap(fixture.terminal.currentSession()?.screen)
        let source = try XCTUnwrap(DVR(bufferCapacity: 1 << 20))
        screen.dvr = source
        screen.save(toDvr: IndexSet())
        let recording = TerminalRecording(dvr: source.dictionaryValue, profile: [
            KEY_NORMAL_FONT: "Menlo-Regular 14", KEY_GUID: "source",
            KEY_SSH_CONFIG: ["host": "private"], KEY_KEYBOARD_MAP: ["private": "value"],
            KEY_COMMAND_LINE: "private", KEY_INITIAL_TEXT: "private"
        ])
        let encoded = try recording.encoded()
        XCTAssertEqual(encoded.prefix(2), Data([0x1f, 0x8b]))
        let bytes = try XCTUnwrap((encoded as NSData).gunzippedData())
        let archive = try NSKeyedUnarchiver(forReadingFrom: bytes)
        archive.requiresSecureCoding = false
        let root = try XCTUnwrap(archive.decodeObject(forKey: "object") as? [String: Any])
        archive.finishDecoding()
        XCTAssertEqual(root["version"] as? Int, 4)
        let exported = try XCTUnwrap(root["profile"] as? [String: Any])
        XCTAssertEqual(Set(exported.keys), [KEY_GUID, KEY_NORMAL_FONT])
        let restored = try TerminalRecording(data: encoded)
        XCTAssertNotEqual(restored.profile[KEY_GUID] as? String, exported[KEY_GUID] as? String)
        XCTAssertEqual(restored.profile[KEY_NORMAL_FONT] as? String, "Menlo-Regular 14")
        let destination = try XCTUnwrap(DVR(bufferCapacity: 4096))
        XCTAssertTrue(destination.load(restored.dvr))
        XCTAssertEqual(destination.lastTimeStamp, source.lastTimeStamp)
        let decoder = try XCTUnwrap(destination.getDecoder())
        defer { destination.release(decoder) }
        XCTAssertTrue(decoder.seek(source.firstTimeStamp))
        XCTAssertEqual(decoder.info().width, screen.size.width)
        XCTAssertEqual(decoder.migrateFromVersion, 0)
    }

    func testLegacyRecordingEnvelopesAndMalformedRoots() throws {
        func archive(_ root: Any) -> Data {
            let encoder = NSKeyedArchiver(requiringSecureCoding: false)
            encoder.encode(root, forKey: "object")
            encoder.finishEncoding()
            return encoder.encodedData
        }
        for version in 1...4 {
            let bytes = archive(["version": version, "dvr": ["version": version],
                                 "profile": [KEY_INITIAL_TEXT: "ignored", KEY_NORMAL_FONT: "Menlo-Regular 12"]] as NSDictionary)
            let recording = try TerminalRecording(data: bytes)
            XCTAssertNil(recording.profile[KEY_INITIAL_TEXT])
            XCTAssertEqual(recording.dvr["version"] as? Int, version)
        }
        XCTAssertThrowsError(try TerminalRecording(data: archive([1, 2])))
        XCTAssertThrowsError(try TerminalRecording(data: archive(["version": 5])))
        XCTAssertThrowsError(try TerminalRecording(data: archive(["version": 4, "dvr": 1, "profile": 2])))
        XCTAssertThrowsError(try TerminalRecording(data: Data([0x1f, 0x8b, 0])))
    }

    func testExportOmitsUnusedBufferBytesAndRejectsInvalidOffsets() throws {
        let recorder = try XCTUnwrap(DVR(bufferCapacity: 256))
        let frame: [String: Any] = ["position": 24, "frameLength": 24,
                                    "info": ["width": 1, "height": 1, "frameType": 0, "timestamp": 10]]
        var buffer: [String: Any] = ["store": Data(repeating: 42, count: 256),
                                     "firstKey": 0, "nextKey": 1, "begin": 24, "end": 48,
                                     "index": [0: frame]]
        func load() -> Bool {
            recorder.load(["version": 4, "capacity": 256, "buffer": buffer])
        }
        XCTAssertTrue(load())
        let result = try XCTUnwrap(recorder.dictionaryValue["buffer"] as? [String: Any])
        let store = try XCTUnwrap(result["store"] as? Data)
        XCTAssertEqual(store.prefix(24), Data(count: 24))
        XCTAssertEqual(store[24..<48], Data(repeating: 42, count: 24))
        XCTAssertEqual(store.dropFirst(48), Data(count: 208))
        buffer["index"] = [0: frame.merging(["position": 250]) { _, new in new }]
        XCTAssertFalse(load())
        XCTAssertEqual(recorder.lastTimeStamp, 10)
    }
}
