import AppKit
import ImageIO
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class StreamingPNGWriterTests: XCTestCase {
    private func destination() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("截图.png")
    }

    private func decoded(_ url: URL) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    func testMultipleBatchesAndWideScanlinesRoundTripThroughImageIO() throws {
        let url = try destination()
        let original = Data("existing".utf8)
        try original.write(to: url)
        // Each noisy scanline needs multiple deflate output buffers.
        let width = 24001
        var seed: UInt32 = 77
        var rgba = Data()
        for _ in 0..<(3 * width) {
            seed = seed &* 1664525 &+ 1013904223
            rgba.append(UInt8(truncatingIfNeeded: seed >> 24))
            rgba.append(UInt8(truncatingIfNeeded: seed >> 16))
            rgba.append(UInt8(truncatingIfNeeded: seed >> 8))
            rgba.append(255)
        }
        let writer = try iTermStreamingPNGWriter(destinationURL: url, width: width, height: 3, scaleFactor: 2)
        try writer.writeRows(rgba.prefix(4 * width), count: 1)
        try writer.writeRows(rgba.dropFirst(4 * width), count: 2)
        try writer.finish()
        XCTAssertEqual(try Data(contentsOf: url), original)
        try writer.publish()
        XCTAssertThrowsError(try writer.publish())
        XCTAssertThrowsError(try writer.finish())

        let image = try decoded(url)
        XCTAssertEqual(image.width, width)
        XCTAssertEqual(image.height, 3)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            XCTAssertEqual(try XCTUnwrap(properties[key as String] as? Double), 144, accuracy: 0.1)
        }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 3, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space, bitmapInfo: info))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: 3))
        XCTAssertEqual(Data(bytes: try XCTUnwrap(context.data), count: rgba.count), rgba)
    }

    func testRejectsInvalidDimensionsAndMismatchedRows() throws {
        let url = try destination()
        for (w, h, scale) in [(0, 1, CGFloat(1)), (1, -1, 2), (Int.max, 1, 1), (1, 1, .nan)] {
            XCTAssertThrowsError(try iTermStreamingPNGWriter(destinationURL: url, width: w, height: h, scaleFactor: scale))
        }
        let writer = try iTermStreamingPNGWriter(destinationURL: url, width: 2, height: 2, scaleFactor: 1)
        for (bytes, count) in [(0, 0), (7, 1), (9, 1), (8, 2), (24, 3), (1, Int.max)] {
            XCTAssertThrowsError(try writer.writeRows(Data(count: bytes), count: count))
        }
        try writer.writeRows(Data(count: 8), count: 1)
        XCTAssertThrowsError(try writer.finish())
        XCTAssertThrowsError(try writer.publish())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAbandoningPartialOrFinishedOutputPreservesExistingFile() throws {
        let url = try destination()
        let original = Data("original".utf8)
        try original.write(to: url)
        for height in [Int(Int32.max), 1] {
            try autoreleasepool {
                let writer = try iTermStreamingPNGWriter(destinationURL: url, width: 10, height: height, scaleFactor: 1)
                try writer.writeRows(Data(count: 40), count: 1)
                if height == 1 { try writer.finish() }
            }
            XCTAssertEqual(try Data(contentsOf: url), original)
            let entries = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            XCTAssertEqual(entries, [url.lastPathComponent])
        }
    }

    func testFailedPublishCleansUpOnlyItsTemporaryFile() throws {
        let url = try destination()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        try autoreleasepool {
            let writer = try iTermStreamingPNGWriter(destinationURL: url, width: 1, height: 1, scaleFactor: 1)
            try writer.writeRows(Data(count: 4), count: 1)
            try writer.finish()
            XCTAssertThrowsError(try writer.publish())
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path),
                       [url.lastPathComponent])
    }

    func testTerminalExportAndCancellationAtLastProgressUpdate() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        for cancel in [false, true] {
            let url = try destination()
            let initial = Data("previous".utf8)
            try initial.write(to: url)
            let done = expectation(description: "Export finished")
            let encoder = iTermStreamingScreenshotEncoder(textView: view, lineRange: NSRange(location: 0, length: 2),
                                                         destinationURL: url, redactionManager: nil,
                                                         redactionMethod: nil, session: session)
            var progress: [Int] = []
            encoder.onProgress = { [weak encoder] completed, total in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(total, 2)
                progress.append(completed)
                if cancel && completed == total { encoder?.cancel() }
            }
            encoder.onCompletion = { result in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(result, cancel ? nil : url)
                done.fulfill()
            }
            encoder.start()
            wait(for: [done], timeout: 30)
            XCTAssertEqual(progress.last, 2)
            if cancel {
                XCTAssertEqual(try Data(contentsOf: url), initial)
            } else {
                let image = try decoded(url)
                XCTAssertEqual(image.width, Int(view.frame.width * fixture.window.backingScaleFactor))
                XCTAssertEqual(image.height, Int(2 * view.lineHeight * fixture.window.backingScaleFactor))
            }
        }
    }
}
