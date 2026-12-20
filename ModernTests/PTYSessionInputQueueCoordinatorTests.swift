//
//  PTYSessionInputQueueCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionInputQueueCoordinatorTests: XCTestCase {
    private final class RecordingTask: PTYTask {
        var writes: [Data] = []
        override func write(_ data: Data!) {
            writes.append(data)
        }
    }

    func testReportsBypassHeldInputButCannotReleaseBufferOrPaste() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let queue = session.swiftState.inputQueueCoordinator
        queue.toggleBufferInput()
        let first = queue.beginBracketedPaste()
        session.writeTaskNoBroadcast("first")
        let second = queue.beginBracketedPaste()
        session.writeTaskNoBroadcast("second")
        let report = Data([0x1b, 0x5b, 0xff, 0x00])
        session.screenSendReport(report)
        session.screenDidSendAllPendingReports()
        XCTAssertEqual(task.writes, [report])
        queue.toggleBufferInput()
        queue.bracketedPasteDidExpect(generation: first)
        XCTAssertEqual(queue.queuedDataCount, 2)
        XCTAssertEqual(task.writes, [report])
        queue.bracketedPasteDidExpect(generation: second)
        session.screenDidSendAllPendingReports()
        XCTAssertEqual(task.writes, [report, Data("first".utf8), Data("second".utf8)])
        XCTAssertEqual(queue.queuedDataCount, 0)
    }

    func testReplacingTaskDiscardsAllHeldInputButPreservesBufferingMode() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let old = try XCTUnwrap(RecordingTask())
        let replacement = try XCTUnwrap(RecordingTask())
        session.shell = old
        let queue = session.swiftState.inputQueueCoordinator
        queue.toggleBufferInput()
        session.writeTaskNoBroadcast("old data")
        queue.enqueueCommand("old command")
        queue.submit(Data([42]), reporting: false, queueForSSH: true)
        session.pasteLiteralString("\r", afterDelay: 60)
        let helper = try XCTUnwrap(session.pasteHelper)
        XCTAssertTrue(helper.isPasting)
        session.shell = old
        XCTAssertTrue(helper.isPasting)
        XCTAssertEqual(queue.queuedDataCount, 1)
        XCTAssertEqual(queue.queuedCommandCount, 1)

        session.shell = replacement
        XCTAssertFalse(helper.isPasting)
        XCTAssertTrue(queue.buffering)
        XCTAssertNil(queue.dequeueNextCommand())
        XCTAssertEqual(queue.queuedDataCount, 0)
        queue.flushSSHWriteQueue()
        session.writeTaskNoBroadcast("new data")
        queue.toggleBufferInput()
        XCTAssertTrue(old.writes.isEmpty)
        XCTAssertEqual(replacement.writes, [Data("new data".utf8)])
    }

    func testInstalledPasteCallbackCannotReleaseAnotherTasksInput() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let old = try XCTUnwrap(RecordingTask())
        let replacement = try XCTUnwrap(RecordingTask())
        session.shell = old
        let paste = session.swiftState.pasteCoordinator
        let queue = session.swiftState.inputQueueCoordinator
        paste.writeFirstBracketedChunk("old data", prefix: "old")
        let pending = try XCTUnwrap(session.expect.expectations.first)
        _ = session.expect.copy()
        session.shell = replacement
        XCTAssertTrue(pending.hasCompleted)
        XCTAssertTrue(session.expect.expectations.isEmpty)
        XCTAssertEqual(queue.pendingPastes, 0)
        let current = queue.beginBracketedPaste()
        session.writeTaskNoBroadcast("new data")

        let installed = expectation(description: "Previous task’s installation callback ran")
        DispatchQueue.main.async { installed.fulfill() }
        wait(for: [installed], timeout: 5)
        XCTAssertEqual(queue.pendingPastes, 1)
        XCTAssertTrue(old.writes.isEmpty)
        XCTAssertTrue(replacement.writes.isEmpty)
        queue.bracketedPasteDidExpect(generation: current)
        XCTAssertEqual(replacement.writes, [Data("new data".utf8)])
    }

    func testExitCancelsPastesBeforeSameTaskIsRevived() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let queue = session.swiftState.inputQueueCoordinator
        let paste = session.swiftState.pasteCoordinator
        let files = paste.nonTextPasteHelper
        let pending = queue.beginBracketedPaste()
        session.writeTaskNoBroadcast("pending")
        session.pasteLiteralString("\r", afterDelay: 60)
        task.pendingHighSurrogate = 0xd83d
        session.setExitedSilently(true)
        XCTAssertFalse(try XCTUnwrap(session.pasteHelper).isPasting)
        XCTAssertNil(files.delegate)
        XCTAssertEqual(task.pendingHighSurrogate, 0)
        XCTAssertEqual(queue.pendingPastes, 0)
        queue.enqueueCommand("late command")
        queue.submit(Data([42]), reporting: false, queueForSSH: true)
        session.setExitedSilently(false)
        XCTAssertFalse(files === paste.nonTextPasteHelper)
        XCTAssertTrue(paste.nonTextPasteHelper.delegate === paste)
        queue.bracketedPasteDidExpect(generation: pending)
        queue.flushSSHWriteQueue()
        XCTAssertNil(queue.dequeueNextCommand())
        session.writeTaskNoBroadcast("fresh")
        XCTAssertEqual(task.writes, [Data("fresh".utf8)])
    }

    func testSupersededUploadRequestUnpausesWithoutActingOnReplacement() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let announcements = session.swiftState.announcementCoordinator
        let identifier = "UploadInUnsupportedFormatRequested"
        // Unsupported formats use the same dispatch path without opening a panel.
        let stale = expectation(description: "Old upload request unpaused")
        session.screenRequestUpload("format=unsupported") { stale.fulfill() }
        session.shell = try XCTUnwrap(RecordingTask())
        wait(for: [stale], timeout: 5)
        XCTAssertFalse(announcements.hasAnnouncement(withIdentifier: identifier))

        let current = expectation(description: "Current upload request handled")
        session.screenRequestUpload("format=unsupported") { current.fulfill() }
        wait(for: [current], timeout: 5)
        XCTAssertTrue(announcements.hasAnnouncement(withIdentifier: identifier))
    }

    func testReportCompletionRespectsManualBuffering() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let queue = session.swiftState.inputQueueCoordinator
        queue.toggleBufferInput()
        session.writeTask("pending")
        session.screenDidSendAllPendingReports()
        XCTAssertTrue(task.writes.isEmpty)
        queue.toggleBufferInput()
        XCTAssertEqual(task.writes, [Data("pending".utf8)])
    }

    func testOverlappingPastesWaitForBothExpectations() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let paste = session.swiftState.pasteCoordinator
        let queue = session.swiftState.inputQueueCoordinator
        paste.writeFirstBracketedChunk("first", prefix: "a[b.")
        session.writeTask("tail")
        paste.writeFirstBracketedChunk("second", prefix: "next")
        XCTAssertEqual(queue.pendingPastes, 2)
        XCTAssertEqual(queue.queuedDataCount, 3)
        XCTAssertTrue(task.writes.isEmpty)
        // Copying to a wet expect installs both callbacks on the main queue.
        _ = session.expect.copy()
        let installed = expectation(description: "Paste expectations installed")
        DispatchQueue.main.async { installed.fulfill() }
        wait(for: [installed], timeout: 5)
        XCTAssertEqual(queue.pendingPastes, 0)
        XCTAssertEqual(task.writes, ["first", "tail", "second"].map { Data($0.utf8) })
        paste.writeFirstBracketedChunk("third", prefix: "00~x")
        XCTAssertEqual(queue.pendingPastes, 0)
        XCTAssertEqual(task.writes.last, Data("third".utf8))
    }

    func testByteRoundTripAndActivityTimestamps() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let bytes = Data(UInt8.min...UInt8.max)
        session.writeLatin1EncodedData(bytes, broadcastAllowed: false, reporting: false)
        session.writeLatin1EncodedData(bytes, broadcastAllowed: true, reporting: false)
        XCTAssertEqual(task.writes, [bytes, bytes])
        XCTAssertGreaterThan(session.swiftState.activityAndCadenceCoordinator.activityInfo.lastNewline, 0)
        XCTAssertNotNil(session.swiftState.inputQueueCoordinator.lastNonFocusReportingWrite)
    }

    func testSplitSurrogatesAreScopedToTheTask() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let high = NSString(characters: [0xd83d], length: 1)
        let low = NSString(characters: [0xde00], length: 1)
        func write(_ text: NSString) {
            session.writeDirectInput(text, encoding: String.Encoding.utf8.rawValue,
                                     forceEncoding: true, reporting: false)
        }
        write(high)
        XCTAssertTrue(task.writes.isEmpty)
        write(low)
        write(high)
        write("a")
        write(low)
        XCTAssertEqual(task.writes, [Data("😀".utf8), Data("a".utf8)])
        write(high)
        let replacement = try XCTUnwrap(RecordingTask())
        session.shell = replacement
        write(low)
        XCTAssertTrue(replacement.writes.isEmpty)
    }

    func testSSHQueueCoalescesAndClearsIndependently() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let queue = session.swiftState.inputQueueCoordinator
        queue.submit(Data([0]), reporting: false, queueForSSH: true)
        queue.clearSSHWriteQueue()
        queue.flushSSHWriteQueue()
        queue.submit(Data([1]), reporting: false, queueForSSH: true)
        queue.submit(Data([2]), reporting: true, queueForSSH: true)
        XCTAssertTrue(task.writes.isEmpty)
        queue.flushSSHWriteQueue()
        queue.flushSSHWriteQueue()
        XCTAssertEqual(task.writes, [Data([1, 2])])
    }

    func testShouldDeferWritePolicy() {
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 0,
            reporting: false
        ))
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: true,
            sendingIsBlocked: false,
            bracketedPastePending: 0,
            reporting: false
        ))
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: false,
            sendingIsBlocked: true,
            bracketedPastePending: 0,
            reporting: false
        ))
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 1,
            reporting: false
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: true,
            sendingIsBlocked: true,
            bracketedPastePending: 2,
            reporting: true
        ))
    }

    func testShouldFlushDataQueuePolicy() {
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 0
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: true,
            sendingIsBlocked: false,
            bracketedPastePending: 0
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: false,
            sendingIsBlocked: true,
            bracketedPastePending: 0
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 1
        ))
    }

    func testCommandQueueFIFO() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.inputQueueCoordinator

        XCTAssertNil(coordinator.dequeueNextCommand())
        coordinator.enqueueCommand("echo one")
        coordinator.enqueueCommand("echo two")
        XCTAssertEqual(coordinator.queuedCommandCount, 2)
        XCTAssertEqual(coordinator.dequeueNextCommand(), "echo one")
        XCTAssertEqual(coordinator.dequeueNextCommand(), "echo two")
        XCTAssertNil(coordinator.dequeueNextCommand())
        XCTAssertEqual(coordinator.queuedCommandCount, 0)
    }

    func testDataQueueAndBufferToggle() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.inputQueueCoordinator

        XCTAssertFalse(coordinator.buffering)
        coordinator.toggleBufferInput()
        XCTAssertTrue(coordinator.buffering)
        session.writeTaskNoBroadcast("abc")
        XCTAssertEqual(coordinator.queuedDataCount, 1)

        coordinator.toggleBufferInput()
        XCTAssertFalse(coordinator.buffering)
        XCTAssertEqual(coordinator.queuedDataCount, 0)
    }
}
