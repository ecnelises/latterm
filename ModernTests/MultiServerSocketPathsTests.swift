import Darwin
import XCTest
@testable import iTerm2SharedARC

final class MultiServerSocketPathsTests: XCTestCase {
    private let files = FileManager.default
    private var root: URL!
    private let descriptors = LaunchDescriptors()

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("lt-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { [root, files] in try files.removeItem(at: XCTUnwrap(root)) }
    }

    private func bind(_ path: String) throws {
        _ = try descriptors.take(iTermFileDescriptorServerSocketBindListen(path))
    }

    func testLongSupportPathCreatesUsablePrivateDirectoryOnFirstAttempt() throws {
        let support = root.appendingPathComponent(String(repeating: "文", count: 21))
        try files.createDirectory(at: support, withIntermediateDirectories: false)
        let server = MultiServerSocketPaths(support: support, home: root, suite: "Beta")
        XCTAssertNil(server.path(for: 1, allowCreation: false))
        XCTAssertFalse(files.fileExists(atPath: root.appendingPathComponent(".Beta").path))
        let path = try XCTUnwrap(server.path(for: 1, allowCreation: true))
        XCTAssertEqual(path, root.appendingPathComponent(".Beta/1.socket").path)
        let directory = (path as NSString).deletingLastPathComponent
        XCTAssertEqual(try files.attributesOfItem(atPath: directory)[.posixPermissions] as? Int, 0o700)
        try bind(path)
        XCTAssertEqual(server.discover(), [1])
        // A shorter support path on the next launch must not strand the old job.
        let restored = MultiServerSocketPaths(support: root, home: root, suite: "Beta")
        XCTAssertEqual(restored.path(for: 1, allowCreation: false), path)
        XCTAssertEqual(restored.path(for: 1, allowCreation: true), path)
        XCTAssertEqual(restored.discover(), [1])
        var fd: Int32 = -1
        XCTAssertEqual(MultiServerEndpoint.connect(path: path, readFD: &fd), .success)
        if fd >= 0 { close(fd) }
    }

    func testOnlyCanonicalOwnedSocketsAreDiscoveredOnceInNumberOrder() throws {
        let server = MultiServerSocketPaths(support: root, home: root, suite: "Demo")
        let legacy = root.appendingPathComponent("Demo-daemon-2.socket").path
        let standard = root.appendingPathComponent("iterm2-daemon-2.socket").path
        XCTAssertEqual(server.path(for: 2, allowCreation: true), standard)
        try bind(standard)
        try bind(legacy)
        for name in ["iterm2-daemon-10", "other-daemon-12", "iterm2-daemon-00", "iterm2-daemon-1x",
                     "iterm2-daemon--1", "iterm2-daemon-3.lock", "iterm2-daemon-2147483648"] {
            try bind(root.appendingPathComponent(name + ".socket").path)
        }
        let ordinary = root.appendingPathComponent("iterm2-daemon-4.socket")
        let link = root.appendingPathComponent("iterm2-daemon-5.socket")
        try Data("keep".utf8).write(to: ordinary)
        try files.createSymbolicLink(atPath: link.path, withDestinationPath: legacy)
        XCTAssertEqual(server.path(for: 2, allowCreation: false), legacy)
        XCTAssertEqual(server.discover(), [2, 10])
        XCTAssertNil(server.path(for: 0, allowCreation: true))
        XCTAssertNil(server.path(for: 4, allowCreation: false))
        XCTAssertNil(server.path(for: 5, allowCreation: false))
        XCTAssertEqual(try Data(contentsOf: ordinary), Data("keep".utf8))
    }

    func testNoDirectoryIsOverwrittenAndSuitePathsCannotEscapeHome() throws {
        let sentinel = root.appendingPathComponent(".iterm2")
        try Data("stay".utf8).write(to: sentinel)
        for suite in [nil, "", "../outside", "A/B", ".", ".."] as [String?] {
            let server = MultiServerSocketPaths(support: nil, home: root, suite: suite)
            XCTAssertNil(server.path(for: 1, allowCreation: true))
            XCTAssertEqual(server.discover(), [])
        }
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("stay".utf8))
    }

    func testDedicatedServerDiscoveryRequiresACompletePositiveProcessID() throws {
        let names = ["term.123", "term.099", "term.-1", "term.8.lock", "term.1.2", "term.2147483648", "other.7"]
        for name in names { try bind(root.appendingPathComponent(name).path) }
        try Data().write(to: root.appendingPathComponent("term.2"))
        XCTAssertEqual(MultiServerSocketPaths.dedicatedSockets(in: root.path, prefix: "term."),
                       [root.appendingPathComponent("term.123").path])
    }

    func testSocketLengthIncludesTheTerminator() {
        let capacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)
        let exactFit = "/" + String(repeating: "x", count: capacity - 2)
        XCTAssertTrue(MultiServerSocketPaths.fits(exactFit))
        XCTAssertFalse(MultiServerSocketPaths.fits(exactFit + "x"))
        XCTAssertFalse(MultiServerSocketPaths.fits("/tmp/a\0b"))
        XCTAssertFalse(MultiServerSocketPaths.fits("relative"))
    }
}
