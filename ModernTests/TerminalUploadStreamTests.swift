import XCTest
@testable import iTerm2SharedARC

final class TerminalUploadStreamTests: XCTestCase {
    private func stream(_ source: Data, declaredSize: Int? = nil) throws -> TerminalUploadStream {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try source.write(to: url, options: .withoutOverwriting)
        let archive = TerminalUploadArchive(adoptingTemporaryFile: url,
                                            size: declaredSize ?? source.count, label: "sample")
        return try TerminalUploadStream(archive: archive)
    }

    func testWireBytesAndProgressMatchExistingUploadFormat() async throws {
        for size in [1, 2, 3, 56, 57, 58, 114, 57 * 512 - 1, 57 * 512, 57 * 512 + 1, 192 * 1024 + 1] {
            let source = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
            let expected = source.base64EncodedData(options: [.lineLength76Characters, .endLineWithCarriageReturn])
                + Data([13, 13])
            let reader = try stream(source)
            XCTAssertEqual(reader.wireSize, expected.count)
            var received = Data()
            var turn = 0
            while received.count < expected.count {
                let limit = [1, 16, 77, 768, 40_960, Int.max][turn % 6]
                let bytes = try await reader.next(limit: limit)
                guard !bytes.isEmpty else { return XCTFail("Short read at \(size)") }
                XCTAssertLessThanOrEqual(bytes.count, min(limit, 40_960))
                received.append(bytes)
                turn += 1
            }
            XCTAssertEqual(received, expected, "Archive size \(size)")
            let tail = try await reader.next(limit: 10)
            XCTAssertTrue(tail.isEmpty)
        }
    }

    func testRejectsMissingOrUnrepresentableArchiveLengths() {
        for length in [-1, 0, Int.max] {
            XCTAssertThrowsError(try TerminalUploadStream.wireSize(for: length))
        }
    }

    func testShortReadDoesNotProduceACompletedStanza() async throws {
        let reader = try stream(Data(repeating: 0x42, count: 57 * 512), declaredSize: 57 * 512 + 1)
        let first = try await reader.next(limit: 100)
        XCTAssertFalse(first.isEmpty)
        do {
            _ = try await reader.next(limit: 40_960)
            XCTFail("A truncated archive must fail before the final empty line")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadCorruptFile)
        }
    }

    func testRequestParsesPaddedVersionAndRejectsUnknownFormats() {
        let encoded = Data("tar (GNU tar)".utf8).base64EncodedString()
        XCTAssertTrue(encoded.hasSuffix("="))
        let gnu = TerminalUploadCoordinator.Request("version=\(encoded);format=tgz")
        XCTAssertTrue(gnu.supported)
        XCTAssertFalse(gnu.includeExtendedAttributes)
        XCTAssertTrue(TerminalUploadCoordinator.Request("").supported)
        XCTAssertTrue(TerminalUploadCoordinator.Request("format=tgz;version=invalid").includeExtendedAttributes)
        XCTAssertFalse(TerminalUploadCoordinator.Request("format=zip").supported)
    }
}

final class TerminalUploadOperationTests: XCTestCase {
    private final class DirectedSession: PTYSession {
        var directedWrites = 0

        override func writeLatin1EncodedData(_ data: Data, broadcastAllowed: Bool, reporting: Bool) {
            XCTAssertFalse(broadcastAllowed, "An upload cannot be sent to other panes")
            XCTAssertFalse(reporting, "Upload data must respect the normal input gates")
            directedWrites += 1
            super.writeLatin1EncodedData(data, broadcastAllowed: broadcastAllowed, reporting: reporting)
        }
    }

    private final class RecordingTask: PTYTask {
        var writes: [Data] = []
        var blocked: XCTestExpectation?
        var writable = true

        override var writeBufferHasRoom: Bool {
            if !writable {
                blocked?.fulfill()
                blocked = nil
            }
            return writable
        }

        override func write(_ data: Data!) {
            writes.append(data)
        }
    }

    // Keep the real paste queue and task write path, without adding test
    // transfers to the user's history.
    private final class Progress: TerminalFileUpload {
        var starts = 0
        var stops = 0
        var counts = [Int]()
        var done: XCTestExpectation?

        override func upload() { starts += 1 }
        override func endOfData() { stops += 1 }
        override func didUploadBytes(_ count: Int) {
            counts.append(count)
            if count == fileSize { done?.fulfill() }
        }
    }

    @MainActor
    func testBackpressureThenRealArchiveArrivesBeforeQueuedPaste() throws {
        let session = try XCTUnwrap(DirectedSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminal?.encoding = String.Encoding.utf8.rawValue
        })
        session.sync()

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var seed: UInt32 = 1
        let source = Data((0..<100_000).map { _ -> UInt8 in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: seed >> 24)
        })
        try source.write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }

        let blocked = expectation(description: "Task is full")
        let done = expectation(description: "Last packet")
        task.blocked = blocked
        task.writable = false
        let progress = try XCTUnwrap(Progress(name: url.lastPathComponent, size: -1))
        progress.done = done
        let helper = try XCTUnwrap(session.pasteHelper)
        helper.enqueue(TerminalUploadOperation(session: session, file: progress, urls: [url],
                                               includeExtendedAttributes: false))
        session.pasteLiteralString("!", afterDelay: 0)
        wait(for: [blocked], timeout: 10)
        XCTAssertTrue(task.writes.isEmpty)
        XCTAssertTrue(progress.counts.isEmpty)
        XCTAssertTrue(helper.isPasting)
        task.writable = true
        wait(for: [done], timeout: 15)
        XCTAssertFalse(helper.isPasting)
        XCTAssertEqual(progress.starts, 1)
        XCTAssertEqual(progress.stops, 0)
        XCTAssertGreaterThan(progress.counts.count, 1)
        XCTAssertEqual(session.directedWrites, progress.counts.count)
        XCTAssertEqual(progress.counts.last, progress.fileSize)
        XCTAssertEqual(task.writes.last, Data("!".utf8))

        let body = Data(task.writes.dropLast().joined())
        XCTAssertEqual(body.prefix(3), Data("ok\n".utf8))
        XCTAssertEqual(body.suffix(2), Data([13, 13]))
        XCTAssertEqual(body.count, progress.fileSize + 3)
        let bytes = try XCTUnwrap(Data(base64Encoded: body.dropFirst(3), options: .ignoreUnknownCharacters))
        let archive = url.appendingPathExtension("tgz")
        try bytes.write(to: archive, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: archive) }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xOzf", archive.path]
        let pipe = Pipe()
        tar.standardOutput = pipe
        try tar.run()
        let recovered = pipe.fileHandleForReading.readDataToEndOfFile()
        tar.waitUntilExit()
        XCTAssertEqual(tar.terminationStatus, 0)
        XCTAssertEqual(recovered, source)
    }

    @MainActor
    func testTaskChangeDiscardsBothPreparingAndPendingUploadsWithoutInterruptingNewTask() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let old = try XCTUnwrap(RecordingTask())
        let replacement = try XCTUnwrap(RecordingTask())
        session.shell = old
        let helper = try XCTUnwrap(session.pasteHelper)
        let first = try XCTUnwrap(Progress(name: "first", size: -1))
        let second = try XCTUnwrap(Progress(name: "second", size: -1))
        for progress in [first, second] {
            helper.enqueue(TerminalUploadOperation(session: session, file: progress, urls: [],
                                                   includeExtendedAttributes: false))
        }
        session.shell = replacement
        XCTAssertEqual(first.starts, 1)
        XCTAssertEqual(first.stops, 1)
        XCTAssertEqual(second.starts, 0)
        XCTAssertEqual(second.stops, 0)
        XCTAssertFalse(helper.isPasting)
        XCTAssertTrue(old.writes.isEmpty)
        XCTAssertTrue(replacement.writes.isEmpty)
    }

    @MainActor
    func testSSHWaitsForFramingAndCannotResumeOnUnderlyingShell() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let queue = session.swiftState.inputQueueCoordinator
        let ssh = Conductor("example.invalid", boolArgs: "", dcsID: "test", clientUniqueID: UUID().uuidString,
                            varsToSend: [:], clientVars: [:], initialDirectory: nil, parent: nil)
        session.replaceSSHConductor(with: ssh, removeChannelClients: false)
        XCTAssertFalse(queue.readyForUpload)
        ssh.framedPID = 1
        XCTAssertTrue(queue.readyForUpload)
        queue.toggleBufferInput()
        XCTAssertFalse(queue.readyForUpload)
        queue.toggleBufferInput()
        XCTAssertTrue(queue.readyForUpload)

        session.pasteLiteralString("\r", afterDelay: 60)
        let upload = session.swiftState.terminalUpload
        upload.enqueue(urls: [URL(fileURLWithPath: "/sample")], includeExtendedAttributes: false)
        session.replaceSSHConductor(with: ssh, removeChannelClients: false)
        XCTAssertTrue(upload.isUploading)
        session.replaceSSHConductor(with: nil, removeChannelClients: true)
        XCTAssertFalse(upload.isUploading)
        XCTAssertFalse(try XCTUnwrap(session.pasteHelper).isPasting)
        XCTAssertTrue(task.writes.isEmpty)
    }

    @MainActor
    func testDecliningInterruptDoesNotReplayControlCAtEndOfUpload() throws {
        let session = try XCTUnwrap(DirectedSession(synthetic: false))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        // Keep the upload queued so we exercise the real coordinator without
        // starting a menu item or accessing any source file.
        session.pasteLiteralString("\r", afterDelay: 60)
        let upload = session.swiftState.terminalUpload
        upload.enqueue(urls: [URL(fileURLWithPath: "/sample")], includeExtendedAttributes: false)
        XCTAssertTrue(upload.isUploading)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
                                                   timestamp: 0, windowNumber: 0, context: nil, characters: "\u{3}",
                                                   charactersIgnoringModifiers: "c", isARepeat: false,
                                                   keyCode: UInt16(kVK_ANSI_C)))
        XCTAssertFalse(session.textViewShouldAcceptKeyDownEvent(event))
        let announcements = session.swiftState.announcementCoordinator
        let prompt = try XCTUnwrap(announcements.announcement(withIdentifier: "AbortUploadOnKeyPressAnnouncement"))
        prompt.completion?(1)
        XCTAssertTrue(upload.isUploading)
        XCTAssertTrue(task.writes.isEmpty)
        upload.cancel()
        XCTAssertEqual(session.directedWrites, 1)
        XCTAssertEqual(task.writes, [Data([3])])
        XCTAssertFalse(upload.isUploading)
        XCTAssertFalse(try XCTUnwrap(session.pasteHelper).isPasting)
    }
}
