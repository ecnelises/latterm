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
        XCTAssertEqual(try rgbaBytes(of: image), rgba)
    }

    private func rgbaBytes(of image: CGImage) throws -> Data {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                                             bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: space, bitmapInfo: info))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(context.data), count: image.width * image.height * 4)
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
        let fixture = TerminalWindowTestFixture(showWindow: false)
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

    func testRedactionSpansBatchesEvenIfPanelAnnotationsChange() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let layout = try XCTUnwrap(iTermStreamingScreenshotEncoder.Layout(view, range: NSRange(location: 0, length: 1)))
        let boundary = layout.batchSize
        let range = NSRange(location: 1, length: boundary + 2)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            for _ in 0..<NSMaxRange(range) {
                state.appendString(atCursor: "secret")
                state.appendCarriageReturnLineFeed()
            }
        })
        let manager = iTermScreenshotRedactionManager()
        let textSelection = try XCTUnwrap(view.selection)
        let selection = VT100GridAbsCoordRangeMake(0, Int64(boundary), 6, Int64(boundary + 1))
        let sub = iTermSubSelection(absRange: VT100GridAbsWindowedRangeMake(selection, 0, 0),
                                    mode: .kiTermSelectionModeCharacter, width: session.screen.width())
        textSelection.add(sub)
        _ = try XCTUnwrap(manager.addAnnotation(from: textSelection, annotationType: .redaction, label: "test"))
        let applied = manager.imageRects(for: view, lineRange: range, annotationType: .redaction)
        XCTAssertEqual(applied.count, 2)
        textSelection.clear()
        let url = try destination()
        let mask = NSColor(srgbRed: 0.75, green: 0.25, blue: 0.5, alpha: 1)
        let encoder = iTermStreamingScreenshotEncoder(textView: view, lineRange: range, destinationURL: url,
                                                     redactionManager: manager, redactionMethod: .solidColor(mask),
                                                     session: session)
        var progress: [Int] = []
        encoder.onProgress = { completed, _ in
            progress.append(completed)
            manager.clearAll()
        }
        let done = expectation(description: "Redacted export")
        encoder.onCompletion = { result in
            XCTAssertEqual(result, url)
            done.fulfill()
        }
        encoder.start()
        wait(for: [done], timeout: 30)
        XCTAssertEqual(progress, [boundary, boundary + 2])

        let image = try decoded(url)
        let pixels = try rgbaBytes(of: image)
        let x = Int((CGFloat(iTermPreferences.sideMargins()) + 2 * view.charWidth) * layout.scale)
        for row in (boundary - 1)...(boundary + 1) {
            let y = Int((CGFloat(row) + 0.5) * layout.lineHeight * layout.scale)
            let offset = (y * image.width + x) * 4
            let color = pixels[offset..<(offset + 4)].map(Int.init)
            let matchesMask = abs(color[0] - 191) <= 1 && abs(color[1] - 64) <= 1 &&
                abs(color[2] - 128) <= 1 && color[3] == 255
            XCTAssertEqual(matchesMask, row < boundary + 1, "Output row \(row) has color \(color)")
        }
    }

    func testMissingObscuringMethodCannotPublishAnUnredactedImage() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let manager = iTermScreenshotRedactionManager()
        let textSelection = try XCTUnwrap(view.selection)
        let range = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 3, 0), 0, 0)
        let sub = iTermSubSelection(absRange: range, mode: .kiTermSelectionModeCharacter, width: session.screen.width())
        textSelection.add(sub)
        _ = try XCTUnwrap(manager.addAnnotation(from: textSelection, annotationType: .redaction, label: "test"))
        for existing in [false, true] {
            let url = try destination()
            let previous = Data("existing screenshot".utf8)
            if existing { try previous.write(to: url) }
            let encoder = iTermStreamingScreenshotEncoder(textView: view, lineRange: NSRange(location: 0, length: 1),
                                                         destinationURL: url, redactionManager: manager,
                                                         redactionMethod: nil, session: session)
            var completions = 0
            encoder.onProgress = { _, _ in XCTFail("An invalid export must not start writing") }
            encoder.onCompletion = { result in
                XCTAssertNil(result)
                completions += 1
            }
            encoder.start()
            encoder.start()
            XCTAssertEqual(completions, 1, "A missing mask must be rejected synchronously")
            let files = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            XCTAssertEqual(files, existing ? [url.lastPathComponent] : [])
            if existing { XCTAssertEqual(try Data(contentsOf: url), previous) }
        }
    }

    func testPreflightAndRenderingAgreeOnWhichRowsNeedObscuring() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let selection = try XCTUnwrap(view.selection)
        let manager = iTermScreenshotRedactionManager()
        let range = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(1, 2, 0, 4), 0, 0)
        selection.add(iTermSubSelection(absRange: range, mode: .kiTermSelectionModeCharacter, width: session.screen.width()))
        _ = try XCTUnwrap(manager.addAnnotation(from: selection, annotationType: .highlight, label: "highlight"))
        let all = NSRange(location: 0, length: 6)
        XCTAssertFalse(manager.requiresObscuring(for: view, lineRange: all))
        _ = try XCTUnwrap(manager.addAnnotation(from: selection, annotationType: .redaction, label: "redaction"))
        XCTAssertTrue(manager.requiresObscuring(for: view, lineRange: all))
        for index in 0..<all.length {
            let row = NSRange(location: index, length: 1)
            let expected = (2...3).contains(index)
            XCTAssertEqual(manager.requiresObscuring(for: view, lineRange: row), expected)
            XCTAssertEqual(manager.imageRects(for: view, lineRange: row, annotationType: .redaction).count, expected ? 1 : 0)
        }
        selection.clear()
        manager.clearAll()
        let box = iTermSubSelection(absRange: range, mode: .kiTermSelectionModeCharacter, width: session.screen.width())
        box.originatedFromBoxSelection = true
        box.boxColumnBounds = VT100GridRangeMake(1, 3)
        selection.add(box)
        _ = try XCTUnwrap(manager.addAnnotation(from: selection, annotationType: .redaction, label: "box"))
        let last = NSRange(location: 4, length: 1)
        XCTAssertTrue(manager.requiresObscuring(for: view, lineRange: last))
        XCTAssertEqual(manager.imageRects(for: view, lineRange: last, annotationType: .redaction).count, 1)
    }
}
