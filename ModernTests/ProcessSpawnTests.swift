import XCTest
@testable import iTerm2SharedARC

final class ProcessSpawnTests: XCTestCase {
    private func socketPath() throws -> String {
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("latterm-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("job.socket").path
    }

    func testSpawnIsolatesTheSessionAndPreservesArgumentAndEnvironmentBoundaries() throws {
        let handles = LaunchDescriptors()
        let (reader, childOutput) = try handles.pipe()
        let (childInput, writer) = try handles.pipe()
        let command = #"read answer && printf '%s|%s|%s' "$1" "$PROBE" "$answer""#
        let pid = try ProcessSpawn.start(executable: "/bin/sh",
                                         arguments: ["-c", command, "probe", "two words $x"],
                                         environment: ["PROBE=λ=three words"],
                                         descriptors: [childInput, childOutput, childOutput],
                                         newSession: true)
        XCTAssertEqual(getpgid(pid), pid)
        XCTAssertNotEqual(getpgrp(), pid)
        let input = Data("ok\n".utf8)
        XCTAssertEqual(input.withUnsafeBytes { Darwin.write(writer, $0.baseAddress, $0.count) }, input.count)
        close(handles.release(writer))
        close(handles.release(childOutput))
        var status: Int32 = -1
        XCTAssertEqual(waitpid(pid, &status, 0), pid)
        XCTAssertEqual(status, 0)
        let result = FileHandle(fileDescriptor: handles.release(reader), closeOnDealloc: true)
        XCTAssertEqual(try result.readToEnd(), Data("two words $x|λ=three words|ok".utf8))
    }

    func testFailedExecLeavesNoListenerOrLockedDescriptor() throws {
        let path = try socketPath()
        for _ in 0..<8 {
            var reader: Int32 = 1
            var writer: Int32 = 1
            XCTAssertEqual(MultiServerEndpoint.launch(path: path, executable: path + ".missing",
                                                       readFD: &reader, writeFD: &writer), -1)
            XCTAssertEqual(reader, -1)
            XCTAssertEqual(writer, -1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
            let lock = iTermAcquireAdvisoryLock(path + ".lock")
            XCTAssertGreaterThanOrEqual(lock, 0)
            if lock >= 0 { close(lock) }
        }
    }

    func testExistingFileAndBusyEndpointArePreserved() throws {
        let path = try socketPath()
        let contents = Data("unchanged".utf8)
        try contents.write(to: URL(fileURLWithPath: path))
        var reader: Int32 = -1
        var writer: Int32 = -1
        XCTAssertEqual(MultiServerEndpoint.launch(path: path, executable: path + ".missing",
                                                   readFD: &reader, writeFD: &writer), -1)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), contents)
        try FileManager.default.removeItem(atPath: path)
        let handles = LaunchDescriptors()
        _ = try handles.take(iTermAcquireAdvisoryLock(path + ".lock"))
        _ = try handles.take(iTermFileDescriptorServerSocketBindListen(path))
        defer { withExtendedLifetime(handles) {} }
        XCTAssertEqual(MultiServerEndpoint.launch(path: path, executable: path + ".missing",
                                                   readFD: &reader, writeFD: &writer), -1)
        XCTAssertEqual(MultiServerEndpoint.connect(path: path, readFD: &reader), .success)
        if reader >= 0 { close(reader) }
    }

    func testInvalidPathsAndEmbeddedNullsReturnErrors() throws {
        var descriptor: Int32 = 42
        for path in ["", "relative", "/" + String(repeating: "x", count: 128), "/tmp/a\0b"] {
            XCTAssertEqual(MultiServerEndpoint.connect(path: path, readFD: &descriptor), .fatalError)
            XCTAssertEqual(descriptor, -1)
        }
        XCTAssertThrowsError(try ProcessSpawn.start(executable: "/bin/echo", arguments: ["a\0b"],
                                                   environment: [], descriptors: [], newSession: false))
        XCTAssertThrowsError(try ProcessSpawn.start(executable: "/bin/echo", arguments: [],
                                                   environment: [], descriptors: [-1], newSession: false))
    }
}
