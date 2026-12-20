import XCTest
@testable import iTerm2SharedARC

final class TerminalDownloadWriterTests: XCTestCase {
    private func destination() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,
                                                                                      isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock {
            try FileManager.default.removeItem(at: directory)
        }
        return directory.appendingPathComponent("报告 🧪.bin")
    }

    private func writer(_ url: URL, size: Int = -1, replace: Bool = false) throws -> TerminalDownloadWriter {
        try TerminalDownloadWriter(destinationPath: url.path, expectedSize: size, allowReplacement: replace)
    }

    private func contents(beside url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
    }

    func testArbitraryChunkBoundariesPreserveEveryByteAndEncodedPromptLength() throws {
        let target = try destination()
        for tail in 0...2 {
            let bytes = Data((0..<(768 + tail)).map { UInt8(truncatingIfNeeded: $0) })
            let encoded = bytes.base64EncodedString()
            let download = try writer(target, size: bytes.count)
            for (index, value) in encoded.enumerated() {
                try download.append("\r" + String(value) + "\n")
                XCTAssertEqual(download.encodedLength, index + 1)
            }
            XCTAssertEqual(download.decodedLength, bytes.count)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            try download.finish { _ in true }
            XCTAssertEqual(try Data(contentsOf: target), bytes)
            XCTAssertNil(download.stagingPath)
            try FileManager.default.removeItem(at: target)
        }
    }

    func testLargeUnknownSizeWritesPrivateStagingFileBeforePublishing() throws {
        let target = try destination()
        let download = try writer(target)
        let path = try XCTUnwrap(download.stagingPath)
        let bytes = Data(repeating: 0xa5, count: 2 * 1024 * 1024 + 1)
        try download.append(bytes.base64EncodedString(options: [.lineLength76Characters]))
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        let written = try XCTUnwrap(attributes[.size] as? NSNumber).intValue
        XCTAssertGreaterThan(written, bytes.count - 64 * 1024)
        XCTAssertEqual(try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue, 0o600)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        try download.finish { staged in
            XCTAssertEqual(staged, path)
            XCTAssertEqual(try? Data(contentsOf: URL(fileURLWithPath: staged)), bytes)
            return true
        }
        XCTAssertEqual(try Data(contentsOf: target), bytes)
        XCTAssertEqual(try contents(beside: target), [target.lastPathComponent])
    }

    func testPaddingThatEndsExactlyAtBlockBoundaryCannotBeFollowedByMoreData() throws {
        let target = try destination()
        let bytes = Data(repeating: 42, count: 48 * 1024 - 1)
        let download = try writer(target)
        try download.append(bytes.base64EncodedString())
        XCTAssertThrowsError(try download.append("AAAA"))
        XCTAssertTrue(try contents(beside: target).isEmpty)
    }

    func testMalformedOrTruncatedTransfersLeaveExistingFileUnchanged() throws {
        let target = try destination()
        let existing = Data("keep".utf8)
        try existing.write(to: target)
        for encoded in ["?", "Z", "Zm8", "=AAA", "AA=A", "A===", "YW Jj", "YQ==Yg==", "YR==", "ZgAé"] {
            let download = try writer(target, replace: true)
            XCTAssertThrowsError(try {
                try download.append(encoded)
                try download.finish { _ in
                    XCTFail("A malformed stream reached publication")
                    return true
                }
            }(), encoded)
            XCTAssertEqual(try Data(contentsOf: target), existing)
            XCTAssertEqual(try contents(beside: target), [target.lastPathComponent])
        }
        let truncated = try writer(target, size: 4, replace: true)
        try truncated.append("YWJj")
        XCTAssertThrowsError(try truncated.finish { _ in true })
        XCTAssertEqual(try Data(contentsOf: target), existing)
        XCTAssertNil(truncated.stagingPath)
    }

    func testExplicitEmptyFileAndExactSizeLimit() throws {
        let target = try destination()
        XCTAssertThrowsError(try writer(target, size: -2))
        let tooLarge = try writer(target, size: 0)
        XCTAssertThrowsError(try tooLarge.append("YQ=="))
        XCTAssertTrue(tooLarge.exceededDeclaredSize)
        XCTAssertTrue(try contents(beside: target).isEmpty)
        let empty = try writer(target, size: 0)
        try empty.finish { _ in true }
        XCTAssertEqual(try Data(contentsOf: target), Data())
    }

    func testReplacementIsPublishedOnlyAfterQuarantineSucceeds() throws {
        let target = try destination()
        let original = Data("before".utf8)
        try original.write(to: target)
        let cancelled = try writer(target, size: 3, replace: true)
        try cancelled.append("YWJj")
        XCTAssertThrowsError(try cancelled.finish { _ in false })
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try contents(beside: target), [target.lastPathComponent])

        let accepted = try writer(target, size: 3, replace: true)
        try accepted.append("YWJj")
        try accepted.finish { path in
            XCTAssertNotEqual(path, target.path)
            XCTAssertEqual(try? Data(contentsOf: target), original)
            return true
        }
        XCTAssertEqual(try Data(contentsOf: target), Data("abc".utf8))
        XCTAssertThrowsError(try accepted.finish { _ in true })
        accepted.cancel()
        XCTAssertEqual(try Data(contentsOf: target), Data("abc".utf8))
    }

    func testConcurrentDestinationChangesAreNotOverwritten() throws {
        let target = try destination()
        XCTAssertThrowsError(try TerminalDownloadWriter(destinationPath: target.path + "\0suffix",
                                                        expectedSize: 0,
                                                        allowReplacement: false))
        for replacing in [false, true] {
            let download = try writer(target, replace: replacing)
            try download.append("YWJj")
            let newer = Data((replacing ? "a different file" : "new").utf8)
            try newer.write(to: target, options: .atomic)
            XCTAssertThrowsError(try download.finish { _ in true })
            XCTAssertEqual(try Data(contentsOf: target), newer)
            XCTAssertEqual(try contents(beside: target), [target.lastPathComponent])
        }
    }

    func testCancellationAndAbandonedDownloadRemoveStagedData() throws {
        let target = try destination()
        let download = try writer(target)
        try download.append(String(repeating: "YWJj", count: 32_768))
        download.cancel()
        download.cancel()
        XCTAssertThrowsError(try download.append("YQ=="))
        XCTAssertThrowsError(try download.finish { _ in true })
        XCTAssertTrue(try contents(beside: target).isEmpty)
        try autoreleasepool {
            let abandoned = try writer(target)
            try abandoned.append("YQ==")
        }
        XCTAssertTrue(try contents(beside: target).isEmpty)
    }

    func testCancellationDuringQuarantinePreventsPublication() throws {
        let target = try destination()
        let download = try writer(target)
        try download.append("YWJj")
        XCTAssertThrowsError(try download.finish { _ in
            download.cancel()
            return true
        })
        XCTAssertTrue(try contents(beside: target).isEmpty)
    }

    func testSystemQuarantineSurvivesFinalRename() throws {
        let target = try destination()
        let download = try writer(target)
        try download.append("YWJj")
        let policy = TransferrableFile()
        try download.finish { path in
            policy.quarantine(path, sourceURL: nil)
        }
        var quarantine: AnyObject?
        try (target as NSURL).getResourceValue(&quarantine, forKey: .quarantinePropertiesKey)
        XCTAssertNotNil(quarantine)
        XCTAssertEqual(try Data(contentsOf: target), Data("abc".utf8))
    }

    @MainActor
    func testCancelledInlineReceiverCannotConsumeNextFileAfterAbortOrRelaunch() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let screen = try XCTUnwrap(session.screen)
        for relaunch in [false, true] {
            screen.performBlock(joinedThreads: { _, state, _ in
                state.terminalEnabled = true
                state.inlineImageHelper = VT100InlineImageHelper(sixelData: Data(), scaleFactor: 1)
                XCTAssertNotNil(state.inlineImageHelper)
            })
            if relaunch {
                session.resetForRelaunch()
            } else {
                session.abortFileDownload()
            }
            screen.performBlock(joinedThreads: { _, state, _ in
                XCTAssertNil(state.inlineImageHelper)
            })
        }
    }

    private final class ReentrantDownload: TerminalFile {
        var stopCount = 0

        override func downloadsDirectory() -> String {
            NSTemporaryDirectory()
        }

        @objc func didStop(_ note: Notification) {
            stopCount += 1
            endOfData()
        }
    }

    func testSynchronousStopObserverAndRepeatedEndOnlyCompleteOnce() throws {
        // Mirror PTYSession's observer without adding entries to the downloads menu.
        let transfer = try XCTUnwrap(ReentrantDownload(name: UUID().uuidString, size: 5))
        let path = try XCTUnwrap(transfer.localPath())
        XCTAssertTrue(TransferrableFile.fileNameIsLocked(path))
        NotificationCenter.default.addObserver(transfer,
                                               selector: #selector(ReentrantDownload.didStop(_:)),
                                               name: .terminalFileShouldStop,
                                               object: transfer)
        defer { NotificationCenter.default.removeObserver(transfer) }
        var completions = 0
        transfer.completionBlock = { [weak transfer] success, _ in
            completions += 1
            XCTAssertFalse(success)
            transfer?.endOfData()
        }
        transfer.stop()
        transfer.stop()
        transfer.endOfData()
        XCTAssertEqual(completions, 1)
        XCTAssertEqual(transfer.stopCount, 1)
        XCTAssertFalse(TransferrableFile.fileNameIsLocked(path))
    }
}
