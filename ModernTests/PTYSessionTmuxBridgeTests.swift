//
//  PTYSessionTmuxBridgeTests.swift
//  ModernTests
//

import Darwin
import XCTest
@testable import iTerm2SharedARC

final class PTYSessionTmuxBridgeTests: XCTestCase {
    func testGatewayDelegateAndRoleFollowTheLatestTransition() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let gateway: TmuxGatewayDelegate = session
        XCTAssertEqual(gateway.tmuxOwningSessionGUID(), session.guid)
        session.setSessionTmuxMode(TMUX_GATEWAY)
        session.setSessionTmuxMode(TMUX_NONE)
        session.setSessionTmuxMode(TMUX_GATEWAY)
        XCTAssertTrue(session.isTmuxGateway)
        XCTAssertTrue(session.tmuxGateway === session)
        drainMainQueue()
        XCTAssertEqual(session.genericScope.value(forVariableName: iTermVariableKeySessionTmuxRole) as? String,
                       "gateway")
        session.screen.performBlock(joinedThreads: { _, state, _ in
            XCTAssertTrue(state.isTmuxGateway)
        })

        session.setSessionTmuxMode(TMUX_NONE)
        drainMainQueue()
        XCTAssertNil(session.tmuxGateway)
        XCTAssertNil(session.genericScope.value(forVariableName: iTermVariableKeySessionTmuxRole))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            XCTAssertFalse(state.isTmuxGateway)
        })
    }

    func testDetachedClientSkipsPendingMonitorSetup() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.setSessionTmuxMode(TMUX_CLIENT)
        session.cleanUpAfterBrokenPipe()
        drainMainQueue()
        XCTAssertNil(session.genericScope.value(forVariableName: iTermVariableKeySessionTmuxRole))
        session.setSessionTmuxMode(TMUX_NONE)
        drainMainQueue()
    }

    private func drainMainQueue() {
        let drained = expectation(description: "Apply pending tmux role changes")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    func testClientNamePrefersHostThenTrimmedTitle() {
        let host = VT100RemoteHost(username: "me", hostname: "server", locality: .remote)
        XCTAssertEqual(PTYSession.preferredTmuxClientName(host: host, title: "title"), "me@server")
        XCTAssertEqual(PTYSession.preferredTmuxClientName(host: nil, title: " title\n"), "title")
        XCTAssertEqual(PTYSession.preferredTmuxClientName(host: nil, title: " \n"), "tmux")
        XCTAssertEqual(PTYSession.preferredTmuxClientName(host: nil, title: nil), "tmux")
    }

    func testAutomaticUnpauseDoesNotResumeANewerPause() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let state = session.swiftState.tmuxState
        state.setPaused(true)
        let stale = state.automaticUnpause(for: session)
        state.setPaused(false)
        state.setPaused(true)
        stale()
        XCTAssertTrue(session.tmuxPaused)
        let current = state.automaticUnpause(for: session)
        current()
        XCTAssertFalse(session.tmuxPaused)

        state.setPaused(true)
        let pendingAtDetach = state.automaticUnpause(for: session)
        session.setSessionTmuxMode(TMUX_NONE)
        XCTAssertFalse(session.tmuxPaused)
        state.setPaused(true)
        pendingAtDetach()
        XCTAssertTrue(session.tmuxPaused)
    }

    func testPanePipeManagerOwnsItsReaderAndClosesOnlyOnce() throws {
        let queue = DispatchQueue(label: "test.tmux.reader")
        var manager: ChannelJobManager?
        let pipe = try PTYSessionTmuxPipe { reader in
            manager = ChannelJobManager(queue: queue, taking: reader, readOnly: true)
        }
        defer { withExtendedLifetime(pipe) {} }
        let channel = try XCTUnwrap(manager)
        XCTAssertTrue(channel.queue === queue)
        XCTAssertTrue(channel.ioAllowed)
        XCTAssertTrue(channel.isReadOnly)
        XCTAssertFalse(channel.isSessionRestorationPossible)
        XCTAssertNil(channel.ioBuffer)
        XCTAssertTrue(channel.closeFileDescriptor())
        XCTAssertFalse(channel.ioAllowed)
        XCTAssertEqual(channel.fd, -1)
        XCTAssertFalse(channel.closeFileDescriptor())
    }

    func testPanePipePreservesByteOrderAndHasNonblockingReader() throws {
        var reader: Int32 = -1
        let pipe = try PTYSessionTmuxPipe { reader = $0 }
        defer { close(reader) }
        let flags = fcntl(reader, F_GETFL)
        XCTAssertGreaterThanOrEqual(flags, 0)
        XCTAssertNotEqual(flags & O_NONBLOCK, 0)
        XCTAssertEqual(fcntl(reader, F_GETFD) & FD_CLOEXEC, FD_CLOEXEC)

        let expected = Data(UInt8.min...UInt8.max)
        var received = Data()
        withExtendedLifetime(pipe) {
            pipe.write(expected.prefix(128))
            pipe.write(expected.suffix(128))
            var descriptor = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
            var bytes = [UInt8](repeating: 0, count: expected.count)
            while received.count < expected.count {
                guard poll(&descriptor, 1, 5000) == 1 else {
                    XCTFail("Timed out waiting for pane output")
                    return
                }
                let count = Darwin.read(reader, &bytes, expected.count)
                guard count > 0 else {
                    XCTFail("Could not read pane output")
                    return
                }
                received.append(contentsOf: bytes.prefix(count))
            }
        }
        XCTAssertEqual(received, expected)
    }

    func testTTLTrackerHysteresisAndReset() {
        var tracker = PTYSessionTmuxTTLTracker()

        // First sample establishes [9.0, 11.0].
        XCTAssertTrue(tracker.shouldUpdate(ttl: 10.0))
        XCTAssertEqual(tracker.lowerThreshold, 9.0, accuracy: 0.0001)
        XCTAssertEqual(tracker.upperThreshold, 11.0, accuracy: 0.0001)

        // Values strictly inside (9.0, 11.0) are suppressed.
        XCTAssertFalse(tracker.shouldUpdate(ttl: 9.5))
        XCTAssertFalse(tracker.shouldUpdate(ttl: 10.9))

        // Downward boundary equality triggers update and sets [ttl - 1, ttl + 1.5].
        XCTAssertTrue(tracker.shouldUpdate(ttl: 9.0))
        XCTAssertEqual(tracker.lowerThreshold, 8.0, accuracy: 0.0001)
        XCTAssertEqual(tracker.upperThreshold, 10.5, accuracy: 0.0001)

        // Upward boundary equality triggers update and sets [ttl - 1.5, ttl + 1].
        XCTAssertTrue(tracker.shouldUpdate(ttl: 10.5))
        XCTAssertEqual(tracker.lowerThreshold, 9.0, accuracy: 0.0001)
        XCTAssertEqual(tracker.upperThreshold, 11.5, accuracy: 0.0001)

        // Reset restores initial symmetric threshold behavior.
        tracker.reset()
        XCTAssertFalse(tracker.hasThresholds)
        XCTAssertTrue(tracker.shouldUpdate(ttl: 10.0))
        XCTAssertEqual(tracker.lowerThreshold, 9.0, accuracy: 0.0001)
        XCTAssertEqual(tracker.upperThreshold, 11.0, accuracy: 0.0001)
    }

    func testCommandOutputLinesStripsCarriageReturnsAndPreservesEmptyLines() {
        let lines = PTYSessionTmuxSupport.commandOutputLines(from: "line1\r\n\r\nline3\n")
        XCTAssertEqual(lines, ["line1", "", "line3", ""])
    }

    func testPauseWarningMessagePluralizationAndSafeTTLClamping() {
        XCTAssertEqual(
            PTYSessionTmuxSupport.pauseWarningMessage(for: 0.2),
            "This session will pause in about 1 second because it is buffering too much data."
        )
        XCTAssertEqual(
            PTYSessionTmuxSupport.pauseWarningMessage(for: 1.4),
            "This session will pause in about 1 second because it is buffering too much data."
        )
        XCTAssertEqual(
            PTYSessionTmuxSupport.pauseWarningMessage(for: 2.6),
            "This session will pause in about 3 seconds because it is buffering too much data."
        )
        XCTAssertEqual(PTYSessionTmuxSupport.safeRoundedTTL(.nan), Int.max)
        XCTAssertEqual(PTYSessionTmuxSupport.safeRoundedTTL(Double.infinity), Int.max)
        XCTAssertEqual(PTYSessionTmuxSupport.safeRoundedTTL(-Double.infinity), 1)
        XCTAssertEqual(PTYSessionTmuxSupport.safeRoundedTTL(-Double.greatestFiniteMagnitude), 1)
    }

    func testScrollbackLineCountCalculation() {
        XCTAssertEqual(
            PTYSessionTmuxSupport.scrollbackLineCount(unlimitedScrollback: true, configuredLines: 500),
            10_000_000
        )
        XCTAssertEqual(
            PTYSessionTmuxSupport.scrollbackLineCount(unlimitedScrollback: false, configuredLines: 2500),
            2500
        )
    }
}
