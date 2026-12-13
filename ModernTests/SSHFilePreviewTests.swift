import QuickLookUI
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SSHFilePreviewTests: XCTestCase {
    func testPartialFailurePreservesOrderAndIsolatesDuplicateNames() async throws {
        let local = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("local".utf8).write(to: local)
        defer { try? FileManager.default.removeItem(at: local) }
        let name = "文件.txt"
        var request: SSHFilePreview? = SSHFilePreview()
        let sources: [SSHFilePreview.Source] = [
            .remote(name: name) { destination, _ in try Data("first".utf8).write(to: destination) },
            .remote(name: "failed.txt") { _, _ in throw CocoaError(.fileReadNoSuchFile) },
            .local(local),
            .remote(name: name) { destination, _ in try Data("last".utf8).write(to: destination) }
        ]
        await request?.load(sources, from: .zero)
        let preview = try XCTUnwrap(request?.controller)
        XCTAssertEqual(preview.numberOfPreviewItems(in: nil), 3)
        let urls = try (0..<3).map { index in
            try XCTUnwrap(preview.previewPanel(nil, previewItemAt: index)?.previewItemURL)
        }
        XCTAssertEqual(urls.map(\.lastPathComponent), [name, local.lastPathComponent, name])
        XCTAssertNotEqual(urls[0], urls[2])
        XCTAssertEqual(try urls.map { try String(contentsOf: $0, encoding: .utf8) }, ["first", "local", "last"])
        request = nil
        for index in [0, 2] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: urls[index].deletingLastPathComponent().path))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.path))
    }

    func testAllFailedOrInvalidSourcesDoNotCreateAPreview() async {
        let request = SSHFilePreview()
        var sources = ["", ".", "..", "bad/name"].map { name in
            SSHFilePreview.Source.remote(name: name) { _, _ in XCTFail("Invalid filename accepted") }
        }
        sources.append(.remote(name: "missing.txt") { _, _ in })
        sources.append(.remote(name: "broken.txt") { _, _ in throw CocoaError(.fileReadUnknown) })
        let directory = FileManager.default.temporaryDirectory
        sources.append(.local(directory))
        sources.append(.local(directory.appendingPathComponent(UUID().uuidString)))
        await request.load(sources, from: .zero)
        XCTAssertNil(request.controller)
    }

    func testCancelInvalidatesALateDownload() async {
        let request = SSHFilePreview()
        var didCancel = false
        let source = SSHFilePreview.Source.remote(name: "late.txt") { [weak request] destination, token in
            token.impl = { didCancel = true }
            request?.cancel()
            // Even if the transfer ignores cancellation and completes, it must not reopen the panel.
            try Data([1]).write(to: destination)
        }
        await request.load([source], from: .zero)
        XCTAssertTrue(didCancel)
        XCTAssertNil(request.controller)
    }

    func testOutlineAlreadyRoutesPreviewControlThroughItsScrollView() throws {
        let list = SSHFilePanelFileList()
        let outline = try XCTUnwrap(list.documentView as? NSOutlineView)
        var next: NSResponder? = outline
        while let responder = next, responder !== list {
            next = responder.nextResponder
        }
        XCTAssertTrue(next === list)
        XCTAssertFalse(list.acceptsPreviewPanelControl(nil))
        XCTAssertEqual(SSHFilePreview.sourceFrame(for: outline), .zero)
    }
}
