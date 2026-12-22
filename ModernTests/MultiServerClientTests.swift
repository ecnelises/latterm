import Darwin
import XCTest
@testable import iTerm2SharedARC

/// A private listener controls exactly which handshake frames arrive. No
/// process is launched and no assumption is made about a system-wide server.
final class MultiServerClientTests: XCTestCase, MultiServerClientDelegate {
    private var descriptors: LaunchDescriptors!
    private var listener: Int32 = -1
    private var path: String!
    private var closed: XCTestExpectation!
    private var client: MultiServerClient!

    override func setUpWithError() throws {
        let directory = URL(fileURLWithPath: "/tmp/lt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        descriptors = LaunchDescriptors()
        path = directory.appendingPathComponent("job.socket").path
        listener = try descriptors.take(iTermFileDescriptorServerSocketBindListen(path))
        closed = expectation(description: "One close notification")
        closed.assertForOverFulfill = true
    }

    override func tearDown() {
        client = nil
        descriptors = nil
        super.tearDown()
    }

    func client(_ client: MultiServerClient, discovered child: MultiServerChild) {
        XCTFail("Exposed a partial child inventory")
    }

    func client(_ client: MultiServerClient, childDidTerminate child: MultiServerChild) {
        XCTFail("Unexpected exit notification")
    }

    func clientDidClose(_ client: MultiServerClient) { closed.fulfill() }

    private func connect(expectSuccess: Bool, timeout: DispatchTimeInterval = .seconds(15)) -> XCTestExpectation {
        client = MultiServerClient(path: path, executable: {
            XCTFail("Attach must never launch a new daemon")
            return nil
        }, maximumVersion: 4, spawn: false, timeout: timeout)
        client.delegate = self
        let result = expectation(description: "One connection reply")
        result.assertForOverFulfill = true
        client.connect(allowLaunch: false) { ok in
            XCTAssertEqual(ok, expectSuccess)
            result.fulfill()
        }
        return result
    }

    private func acceptClient() throws -> Int32 {
        var event = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        guard poll(&event, 1, 5000) > 0 else { throw ProcessSpawn.error(ETIMEDOUT) }
        return try descriptors.take(accept(listener, nil, nil))
    }

    private func send(_ message: iTermMultiServerServerOriginatedMessage, to fd: Int32, passing: Int32 = -1) {
        var response = message
        var wire = iTermClientServerProtocolMessage()
        iTermClientServerProtocolMessageInitialize(&wire)
        defer { iTermClientServerProtocolMessageFree(&wire) }
        XCTAssertEqual(iTermMultiServerProtocolEncodeMessageFromServer(&response, &wire), 0)
        let vector = wire.ioVectors
        var size = vector.iov_len
        XCTAssertEqual(write(fd, &size, MemoryLayout<Int>.size), MemoryLayout<Int>.size)
        if passing >= 0 {
            XCTAssertEqual(iTermFileDescriptorServerSendMessageAndFileDescriptor(
                fd, vector.iov_base, size, passing), size)
        } else {
            XCTAssertEqual(write(fd, vector.iov_base, size), size)
        }
    }

    private func handshake(children: Int32) throws -> Int32 {
        let fd = try acceptClient()
        let (_, writer) = try descriptors.pipe()
        var hello = iTermMultiServerServerOriginatedMessage()
        hello.type = iTermMultiServerRPCTypeHello
        send(hello, to: fd, passing: writer)
        var reply = iTermMultiServerServerOriginatedMessage()
        reply.type = iTermMultiServerRPCTypeHandshake
        reply.payload.handshake.protocolVersion = 4
        reply.payload.handshake.numChildren = children
        reply.payload.handshake.pid = getpid()
        send(reply, to: fd)
        return fd
    }

    func testSilentListenerCannotStallRestoration() {
        let reply = connect(expectSuccess: false, timeout: .milliseconds(50))
        wait(for: [reply, closed], timeout: 5, enforceOrder: true)
        XCTAssertFalse(client.didLaunchDaemon)
    }

    func testIncompleteInventoryNeverPublishesItsFirstChildAndReleasesThePTY() throws {
        let reply = connect(expectSuccess: false)
        let fd = try handshake(children: 2)
        let (reader, writer) = try descriptors.pipe()
        var child = iTermMultiServerServerOriginatedMessage()
        child.type = iTermMultiServerRPCTypeReportChild
        child.payload.reportChild.pid = 67
        child.payload.reportChild.uniqueId = 74
        "/dev/ttys999".withCString { tty in
            child.payload.reportChild.tty = tty
            send(child, to: fd, passing: writer)
        }
        close(descriptors.release(writer))
        XCTAssertEqual(shutdown(fd, SHUT_WR), 0)
        wait(for: [reply, closed], timeout: 5, enforceOrder: true)
        XCTAssertEqual(client.protocolVersion, 4)
        var event = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
        XCTAssertEqual(poll(&event, 1, 5000), 1)
        XCTAssertNotEqual(event.revents & Int16(POLLHUP), 0)
    }

    func testDisconnectSettlesEveryLaunchOnceAndRejectsReuse() throws {
        let ready = connect(expectSuccess: true)
        _ = try handshake(children: 0)
        wait(for: [ready], timeout: 5)
        let count = 6
        let finished = expectation(description: "Pending requests settle")
        finished.expectedFulfillmentCount = count
        finished.assertForOverFulfill = true
        for _ in 0..<count {
            let request = try XCTUnwrap(MultiServerLaunch(executable: "/bin/sh", arguments: ["sh"],
                                                          environment: [], directory: "/", ttyState: iTermTTYState()))
            client.launch(request) { child, error in
                XCTAssertNil(child)
                XCTAssertEqual(error?.code, MultiServerFailure.connectionLost.rawValue)
                finished.fulfill()
            }
        }
        client.disconnect()
        client.disconnect()
        let refused = expectation(description: "Closed channel cannot be reused")
        client.connect(allowLaunch: true) { ok in
            XCTAssertFalse(ok)
            refused.fulfill()
        }
        wait(for: [finished, closed, refused], timeout: 5, enforceOrder: true)
    }
}
