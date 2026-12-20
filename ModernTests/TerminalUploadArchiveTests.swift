import XCTest
@testable import iTerm2SharedARC

final class TerminalUploadArchiveTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func extract(_ archive: TerminalUploadArchive) throws -> URL {
        let destination = try makeDirectory()
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive.url.path, "-C", destination.path]
        try tar.run()
        tar.waitUntilExit()
        XCTAssertEqual(tar.terminationStatus, 0)
        return destination
    }

    func testFolderRoundTripKeepsRootAndDoesNotIncludeSiblings() async throws {
        let source = try makeDirectory()
        let folder = source.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let bytes = Data((0...65_536).map { UInt8(truncatingIfNeeded: $0) })
        let name = "-中文 🧪.bin"
        try bytes.write(to: folder.appendingPathComponent(name))
        try Data([1]).write(to: source.appendingPathComponent("other"))

        let archive = try await TerminalUploadArchive.prepare(urls: [folder], includeExtendedAttributes: false)
        XCTAssertEqual(archive.label, "folder")
        let attributes = try FileManager.default.attributesOfItem(atPath: archive.url.path)
        XCTAssertEqual((attributes[.size] as? NSNumber)?.intValue, archive.size)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let result = try extract(archive)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: result.path), ["folder"])
        XCTAssertEqual(try Data(contentsOf: result.appendingPathComponent("folder/\(name)")), bytes)
    }

    func testMultiselectionUsesCommonParentAndKeepsDistinctBasenames() async throws {
        let source = try makeDirectory()
        var selection = [URL]()
        for dir in ["foo", "foobar"] {
            let folder = source.appendingPathComponent(dir, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent("same")
            try Data(dir.utf8).write(to: file)
            selection.append(file)
        }
        let archive = try await TerminalUploadArchive.prepare(urls: selection, includeExtendedAttributes: true)
        XCTAssertEqual(archive.label, "same plus 1 more")
        let result = try extract(archive)
        for dir in ["foo", "foobar"] {
            XCTAssertEqual(try Data(contentsOf: result.appendingPathComponent("\(dir)/same")), Data(dir.utf8))
        }
    }

    func testRepeatedSelectionAndNestedFileAreIncludedOnce() async throws {
        let source = try makeDirectory()
        let directory = source.appendingPathComponent("foo", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let nested = directory.appendingPathComponent("nested")
        let neighbor = source.appendingPathComponent("foobar")
        let option = source.appendingPathComponent("--help")
        for file in [nested, neighbor, option] {
            try Data(file.lastPathComponent.utf8).write(to: file)
        }
        let archive = try await TerminalUploadArchive.prepare(
            urls: [nested, directory, directory, neighbor, option, neighbor], includeExtendedAttributes: false)
        XCTAssertEqual(archive.label, "foo plus 2 more")
        let tar = Process()
        let output = Pipe()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-tzf", archive.url.path]
        tar.standardOutput = output
        try tar.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        tar.waitUntilExit()
        XCTAssertEqual(tar.terminationStatus, 0)
        let names = String(decoding: data, as: UTF8.self).split(separator: "\n")
        XCTAssertEqual(names.sorted(), ["./--help", "./foo/", "./foo/nested", "./foobar"])
    }

    func testSameSourceProducesIndependentTemporaryFilesRemovedWithTheirOwner() async throws {
        let source = try makeDirectory().appendingPathComponent("file")
        try Data([1, 2, 3]).write(to: source)
        var first: TerminalUploadArchive? = try await TerminalUploadArchive.prepare(
            urls: [source], includeExtendedAttributes: false)
        let firstPath = try XCTUnwrap(first?.url.path)
        var second: TerminalUploadArchive? = try await TerminalUploadArchive.prepare(
            urls: [source], includeExtendedAttributes: false)
        let secondPath = try XCTUnwrap(second?.url.path)
        XCTAssertNotEqual(firstPath, secondPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstPath))
        first = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondPath))
        second = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondPath))
    }

    func testEmptyAndPartlyMissingSelectionsDoNotProduceAnArchive() async throws {
        let root = try makeDirectory()
        let existing = root.appendingPathComponent("existing")
        try Data([1]).write(to: existing)
        for selection in [[], [existing, root.appendingPathComponent("missing")]] {
            do {
                _ = try await TerminalUploadArchive.prepare(urls: selection, includeExtendedAttributes: false)
                XCTFail("Invalid selection should fail as a whole")
            } catch is CocoaError {
                XCTAssertEqual(try Data(contentsOf: existing), Data([1]))
            }
        }
    }

    func testCancellationBeforeLaunchIsReportedToTheCaller() async throws {
        let root = try makeDirectory()
        let preparing = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await TerminalUploadArchive.prepare(urls: [root], includeExtendedAttributes: false)
        }
        do {
            _ = try await preparing.value
            XCTFail("Cancelled preparation should fail")
        } catch is CancellationError {}
    }
}
