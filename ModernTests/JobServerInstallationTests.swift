import Darwin
import XCTest
@testable import iTerm2SharedARC

final class JobServerInstallationTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("latterm-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func install(_ text: String, in folder: URL) throws -> URL {
        let source = folder.appendingPathComponent("bundle")
        try Data(text.utf8).write(to: source)
        return try JobServerInstallation.install(source: source, folders: [folder])
    }

    func testSameSizeBuildsGetDistinctFilesAndAnExactHitNeedsNoCopy() throws {
        let folder = try directory()
        let first = try install("build A", in: folder)
        let second = try install("build B", in: folder)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), Data("build A".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("build B".utf8))
        let result = try JobServerInstallation.install(source: folder.appendingPathComponent("bundle"),
                                                       folders: [folder]) { _, _ in
            XCTFail("Unexpected copy of the same bytes")
        }
        XCTAssertEqual(second, result)
        var info = stat()
        XCTAssertEqual(lstat(result.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
    }

    func testFailedAndCorruptCopiesCannotDestroyAnExistingHelper() throws {
        let folder = try directory()
        let installed = try install("original", in: folder)
        let source = folder.appendingPathComponent("bundle")
        let prior = Data("modified".utf8)
        try prior.write(to: installed)
        XCTAssertThrowsError(try JobServerInstallation.install(source: source, folders: [folder]) { _, target in
            try Data("partial".utf8).write(to: target)
            throw POSIXError(.ENOSPC)
        })
        XCTAssertEqual(try Data(contentsOf: installed), prior)
        XCTAssertThrowsError(try JobServerInstallation.install(source: source, folders: [folder]) { _, target in
            try prior.write(to: target)
        })
        XCTAssertEqual(try Data(contentsOf: installed), prior)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
        XCTAssertEqual(try JobServerInstallation.install(source: source, folders: [folder]), installed)
        XCTAssertEqual(try Data(contentsOf: installed), Data("original".utf8))
    }

    func testLinksAndDirectoriesAreNeverReplacedAndOtherFoldersCanBeUsed() throws {
        let folder = try directory()
        let fallback = try directory()
        let target = try install("helper", in: fallback)
        let source = fallback.appendingPathComponent("bundle")
        let collision = folder.appendingPathComponent(target.lastPathComponent)
        let files = FileManager.default
        try files.createSymbolicLink(at: collision, withDestinationURL: source)
        XCTAssertEqual(try JobServerInstallation.install(source: source, folders: [folder, fallback]), target)
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: collision.path), source.path)
        try files.removeItem(at: collision)
        try files.linkItem(at: source, to: collision)
        XCTAssertThrowsError(try JobServerInstallation.install(source: source, folders: [folder]))
        XCTAssertEqual(try Data(contentsOf: collision), Data("helper".utf8))
        try files.removeItem(at: collision)
        try files.createDirectory(at: collision, withIntermediateDirectories: false)
        let unrelated = collision.appendingPathComponent("keep")
        try Data([2]).write(to: unrelated)
        XCTAssertThrowsError(try JobServerInstallation.install(source: source, folders: [folder]))
        XCTAssertEqual(try Data(contentsOf: unrelated), Data([2]))
    }

    func testCleanupRequiresDigestOwnershipAndSkipsActiveAndRecentBuilds() throws {
        let folder = try directory()
        let live = try install("running", in: folder)
        let old = try install("old", in: folder)
        let changed = try install("changed", in: folder)
        try Data("altered".utf8).write(to: changed)
        let current = try install("current", in: folder)
        let legacy = folder.appendingPathComponent("iTermServer-26.12.1")
        let unrelated = folder.appendingPathComponent("iTermServer-notes")
        try Data([1]).write(to: legacy)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let active = { Set([live.resolvingSymlinksInPath().path]) }
        JobServerInstallation.cleanUp(folders: [folder], keeping: current.lastPathComponent, activePaths: active)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        JobServerInstallation.cleanUp(folders: [folder], keeping: current.lastPathComponent,
                                      now: Date().addingTimeInterval(172_800), activePaths: active)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        for item in [live, current, changed, legacy, unrelated] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
        }
    }

    func testInstalledBundledHelperActuallyHandshakes() throws {
        let folder = try directory()
        let bundled = try XCTUnwrap(Bundle(for: MultiServerEndpoint.self).url(forAuxiliaryExecutable: "iTermServer"))
        let installed = try JobServerInstallation.install(source: bundled, folders: [folder])
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: installed.path, andPath: bundled.path))
        let path = folder.appendingPathComponent("job.socket").path
        var reader: Int32 = -1
        var writer: Int32 = -1
        let pid = MultiServerEndpoint.launch(path: path, executable: installed.path, readFD: &reader, writeFD: &writer)
        guard pid > 0 else { return XCTFail("Installed job server did not launch") }
        defer {
            close(writer)
            close(reader)
            var status: Int32 = -1
            XCTAssertEqual(waitpid(pid, &status, 0), pid)
            XCTAssertEqual(status, 0)
        }
        let data = try XCTUnwrap(MultiServerRequest.handshake(maximumVersion: 3))
        XCTAssertEqual(data.withUnsafeBytes { Darwin.write(writer, $0.baseAddress, $0.count) }, data.count)
        XCTAssertEqual(fcntl(reader, F_SETFL, O_NONBLOCK), 0)
        let response = MultiServerFrame()
        let deadline = ContinuousClock.now + .seconds(15)
        while response.receive(from: reader) == .pending {
            var event = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
            if ContinuousClock.now > deadline { return XCTFail("Handshake timed out") }
            _ = poll(&event, 1, 1000)
        }
        let reply = try XCTUnwrap(response.decoded).pointee
        XCTAssertEqual(reply.type, iTermMultiServerRPCTypeHandshake)
        XCTAssertEqual(reply.payload.handshake.pid, pid)
        XCTAssertEqual(reply.payload.handshake.protocolVersion, 3)
    }
}
