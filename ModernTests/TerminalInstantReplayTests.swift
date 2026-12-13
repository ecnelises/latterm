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
        XCTAssertEqual(decoder.frame?.info.width, screen.size.width)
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

    func testDiffFrameKeepsCellsAndMetadataTogetherAndBadSeekIsAtomic() throws {
        func metadata(_ timestamp: Double) -> Data {
            let encoder = iTermTLVEncoder()
            encoder.encode(timestamp)
            encoder.encodeData(Data())
            return encoder.data
        }
        let stride = MemoryLayout<screen_char_t>.stride * 2
        let key = iTermTLVEncoder()
        key.encodeData(metadata(10))
        key.encodeData(metadata(20))
        let base = Data(count: stride * 2) + key.data
        let diff = iTermTLVEncoder()
        diff.encode(false) // Same first row.
        diff.encode(Int32(stride))
        diff.encode(true)
        var replacement = Data(count: stride)
        replacement[0] = 65
        diff.encodeData(replacement)
        diff.encode(false)
        diff.encode(Int32(0))
        diff.encode(true)
        diff.encodeData(metadata(30))
        let bytes = base + diff.data + diff.data.dropLast()
        func entry(_ location: Int, _ length: Int, _ timestamp: Int) -> [String: Any] {
            ["position": location, "frameLength": length,
             "info": ["width": 1, "height": 2, "frameType": location == 0 ? 0 : 1, "timestamp": timestamp]]
        }
        let index = [0: entry(0, base.count, 1),
                     1: entry(base.count, diff.data.count, 2),
                     2: entry(base.count + diff.data.count, diff.data.count - 1, 3)]
        let buffer: [String: Any] = ["store": bytes, "index": index, "firstKey": 0, "nextKey": 3,
                                     "begin": 0, "end": bytes.count]
        let dvr = try XCTUnwrap(DVR(bufferCapacity: 4096))
        XCTAssertTrue(dvr.load(["version": 4, "capacity": bytes.count, "buffer": buffer]))
        let decoder = try XCTUnwrap(dvr.getDecoder())
        defer { dvr.release(decoder) }
        XCTAssertTrue(decoder.seek(1))
        let first = try XCTUnwrap(decoder.frame)
        XCTAssertTrue(decoder.next())
        let second = try XCTUnwrap(decoder.frame)
        XCTAssertEqual(first.cells[stride], 0)
        XCTAssertEqual(first.metadata[1][0] as? Double, 20)
        XCTAssertEqual(second.cells[stride], 65)
        XCTAssertEqual(second.metadata[0][0] as? Double, 10)
        XCTAssertEqual(second.metadata[1][0] as? Double, 30)
        XCTAssertFalse(decoder.next())
        XCTAssertTrue(second === decoder.frame)
        XCTAssertEqual(decoder.timestamp, 2)
        XCTAssertTrue(decoder.prev())
        XCTAssertEqual(decoder.timestamp, 1)
        XCTAssertEqual(second.cells[stride], 65)
    }

    func testRebindingAndClearingReplayReleasesTheOldDecoder() throws {
        let replay = try XCTUnwrap(PTYSession(synthetic: true))
        let first = try XCTUnwrap(DVR(bufferCapacity: 4096))
        let second = try XCTUnwrap(DVR(bufferCapacity: 4096))
        replay.setDvr(first, live: nil)
        XCTAssertFalse(first.canClear)
        replay.setDvr(second, live: nil)
        XCTAssertTrue(first.canClear)
        XCTAssertFalse(second.canClear)
        replay.clearInstantReplay()
        XCTAssertTrue(second.canClear)
        XCTAssertNil(replay.dvrDecoder)
        XCTAssertNil(replay.dvr)
        XCTAssertFalse(replay.canInstantReplayNext)
    }

    func testSelectionZoomRestoresTheLiveViewWithoutChangingWindowSize() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let live = try XCTUnwrap(terminal.currentSession())
        let frame = fixture.window.frame
        let controller = TerminalInstantReplay(terminal: terminal)
        controller.zoom(on: NSRange(location: 0, length: 1), in: live)
        let zoomed = try XCTUnwrap(terminal.currentSession())
        XCTAssertTrue(zoomed.live === live)
        XCTAssertEqual(zoomed.view?.viewId, live.view?.viewId)
        XCTAssertNil(zoomed.dvr)
        XCTAssertNil(zoomed.savedWindowFrameForInstantReplay)
        XCTAssertFalse(terminal.inInstantReplay())
        terminal.replaceSyntheticActiveSessionWithLiveSessionIfNeeded()
        XCTAssertTrue(terminal.currentSession() === live)
        XCTAssertEqual(fixture.window.frame, frame)
        XCTAssertTrue(fixture.window.firstResponder === live.mainResponder)
    }

    func testV1ByteRunsAndLineRunsBothReplayWithoutMetadata() throws {
        // Early v1 writers compared bytes within each line. Later v1 writers
        // emitted a single same/different run for the whole line.
        let stride = 2 * MemoryLayout<screen_char_t>.stride
        let byteRuns = iTermTLVEncoder()
        byteRuns.encode(true)
        byteRuns.encodeData(Data([65]))
        byteRuns.encode(false)
        byteRuns.encode(Int32(stride - 1))
        let rowRun = iTermTLVEncoder()
        rowRun.encode(true)
        rowRun.encodeData(Data([66]) + Data(count: stride - 1))
        let frames = [Data(count: stride), byteRuns.data, rowRun.data]
        var store = Data()
        var index: [Int: [String: Any]] = [:]
        for (i, bytes) in frames.enumerated() {
            index[i] = ["position": store.count, "frameLength": bytes.count,
                        "info": ["width": 1, "height": 1, "frameType": i == 0 ? 0 : 1, "timestamp": i + 1]]
            store.append(bytes)
        }
        let buffer: [String: Any] = ["store": store, "index": index, "firstKey": 0, "nextKey": frames.count,
                                     "begin": 0, "end": store.count]
        let dvr = try XCTUnwrap(DVR(bufferCapacity: 4096))
        XCTAssertTrue(dvr.load(["version": 1, "capacity": store.count, "buffer": buffer]))
        let decoder = try XCTUnwrap(dvr.getDecoder())
        defer { dvr.release(decoder) }
        XCTAssertTrue(decoder.seek(2))
        XCTAssertEqual(decoder.frame?.cells.first, 65)
        XCTAssertTrue(decoder.next())
        XCTAssertEqual(decoder.frame?.cells.first, 66)
        XCTAssertTrue(decoder.prev())
        XCTAssertEqual(decoder.frame?.cells.first, 65)
        XCTAssertTrue(decoder.frame?.metadata.first?.isEmpty == true)
    }
}
