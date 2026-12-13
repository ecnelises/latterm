//
//  iTermStreamingScreenshotEncoder.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/12/26.
//

import Accelerate
import AppKit

/// Coordinates streaming screenshot encoding, rendering lines incrementally
/// and writing to PNG without holding the full image in memory.
@MainActor
@objc(iTermStreamingScreenshotEncoder)
final class iTermStreamingScreenshotEncoder: NSObject {
    private weak var textView: PTYTextView?
    private let lineRange: NSRange
    private let destinationURL: URL
    private let redactionManager: iTermScreenshotRedactionManager?
    private let redactionMethod: iTermBlurredScreenshotObscureMethod?
    private let backgroundColor: NSColor
    /// The session, used to render a background slice per batch (bounded memory) so the
    /// screenshot's transparent margins and uncovered areas match what's on screen.
    private weak var session: PTYSession?

    // Only the main thread reads or changes the state of an export.
    private var cancelled = false
    private var started = false

    @objc var onProgress: ((Int, Int) -> Void)?
    @objc var onCompletion: ((URL?) -> Void)?

    /// Initialize the encoder.
    /// @param textView The text view to render from
    /// @param lineRange The range of lines to encode (0-based buffer-relative)
    /// @param destinationURL Where to write the PNG file
    /// @param redactionManager Optional manager for redaction annotations
    /// @param redactionMethod Optional method for applying redactions
    /// @param session The session, used to render the background behind the content.
    @objc init(textView: PTYTextView,
               lineRange: NSRange,
               destinationURL: URL,
               redactionManager: iTermScreenshotRedactionManager?,
               redactionMethod: iTermBlurredScreenshotObscureMethod?,
               session: PTYSession?) {
        self.textView = textView
        self.lineRange = lineRange
        self.destinationURL = destinationURL
        self.redactionManager = redactionManager
        self.redactionMethod = redactionMethod
        self.backgroundColor = textView.colorMap?.color(forKey: kColorMapBackground) ?? .black
        self.session = session
        super.init()
    }

    private struct Layout {
        let width: CGFloat
        let lineHeight: CGFloat
        let scale: CGFloat
        let pixelWidth: Int
        let pixelHeight: Int
        let batchSize: Int

        @MainActor init?(_ view: PTYTextView, range: NSRange) {
            width = view.frame.width
            lineHeight = view.lineHeight
            scale = view.window?.backingScaleFactor ?? 2
            guard range.location >= 0, range.length > 0, range.length <= Int.max - range.location,
                  lineHeight * scale >= 1,
                  let w = Int(exactly: (width * scale).rounded(.down)), w > 0, w <= Int(Int32.max),
                  let h = Int(exactly: (CGFloat(range.length) * lineHeight * scale).rounded(.down)),
                  h > 0, h <= Int(Int32.max) else { return nil }
            pixelWidth = w
            pixelHeight = h
            // Aim for at most 16 MiB per RGBA surface, even on wide Retina windows.
            let bytesPerLine = CGFloat(w) * 4 * lineHeight * scale
            batchSize = max(1, min(1000, Int(16 * 1024 * 1024 / bytesPerLine)))
        }
    }

    @objc func start() {
        guard !started else { return }
        started = true
        guard !cancelled, let textView, let layout = Layout(textView, range: lineRange) else {
            onCompletion?(nil)
            return
        }
        Task {
            do {
                let writer = try await encode(layout)
                guard !cancelled else { throw CancellationError() }
                try writer.publish()
                onCompletion?(destinationURL)
            } catch {
                onCompletion?(nil)
            }
        }
    }

    @objc func cancel() {
        cancelled = true
    }

    private nonisolated func encode(_ layout: Layout) async throws -> iTermStreamingPNGWriter {
        let writer = try iTermStreamingPNGWriter(destinationURL: destinationURL,
                                                  width: layout.pixelWidth,
                                                  height: layout.pixelHeight,
                                                  scaleFactor: layout.scale)
        var completed = 0
        var rowsWritten = 0
        while completed < lineRange.length {
            let count = min(layout.batchSize, lineRange.length - completed)
            let range = NSRange(location: lineRange.location + completed, length: count)
            // Round cumulative endpoints so fractional line heights never lose a row.
            let endRow = Int(CGFloat(completed + count) * layout.lineHeight * layout.scale)
            let rows = endRow - rowsWritten
            let batch = try await render(range, layout: layout)
            try autoreleasepool {
                let pixels = try pixelData(for: batch, width: layout.pixelWidth, height: rows)
                try writer.writeRows(pixels, count: rows)
            }
            completed += count
            rowsWritten = endRow
            try await reportProgress(completed)
        }
        try writer.finish()
        return writer
    }

    private func reportProgress(_ completed: Int) throws {
        if !cancelled { onProgress?(completed, lineRange.length) }
        guard !cancelled else { throw CancellationError() }
    }

    private struct Batch {
        let method: iTermBlurredScreenshotObscureMethod?
        let backgroundColor: NSColor
        let image: NSImage
        let background: NSImage?
        let redactions: [NSValue]
        let highlights: [[NSValue]]
    }

    private enum Failure: Error {
        case invalidRender, annotation, bitmap
    }

    private func render(_ range: NSRange, layout: Layout) throws -> Batch {
        guard !cancelled else { throw CancellationError() }
        let size = NSSize(width: layout.width, height: CGFloat(range.length) * layout.lineHeight)
        guard let textView, textView.lineHeight == layout.lineHeight,
              (textView.window?.backingScaleFactor ?? 2) == layout.scale,
              textView.frame.width == layout.width,
              let image = textView.renderLines(toImage: range), image.size == size else {
            throw Failure.invalidRender
        }
        // Background slices and annotations use bottom-left image coordinates.
        let y = CGFloat(NSMaxRange(lineRange) - NSMaxRange(range)) * layout.lineHeight
        let slice = NSRect(origin: NSPoint(x: 0, y: y), size: size)
        let total = NSSize(width: layout.width, height: CGFloat(lineRange.length) * layout.lineHeight)
        let background = session?.screenshotBackgroundSlice(for: slice, ofTotalSize: total)
        let redactions = redactionManager?.imageRects(for: textView, lineRange: range, annotationType: .redaction)
        let highlights = redactionManager?.groupedHighlightRects(for: textView, lineRange: range)
        return Batch(method: redactionMethod, backgroundColor: backgroundColor, image: image,
                     background: background, redactions: redactions ?? [], highlights: highlights ?? [])
    }

    private nonisolated func pixelData(for batch: Batch, width: Int, height: Int) throws -> Data {
        var image = batch.image
        if !batch.redactions.isEmpty {
            guard let method = batch.method,
                  let result = iTermAnnotatedScreenshot.applyObscuring(
                    to: image, imageRects: batch.redactions, method: method) else { throw Failure.annotation }
            image = result
        }
        if !batch.highlights.isEmpty {
            guard let result = iTermAnnotatedScreenshot.applyHighlights(
                to: image, groupedRects: batch.highlights, outlineColor: .systemYellow,
                outlineWidth: 3, shadowRadius: 20, backgroundColor: batch.backgroundColor) else { throw Failure.annotation }
            image = result
        }

        let bytesPerRow = width * 4
        let (length, overflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        guard !overflow, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let content = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw Failure.bitmap
        }
        var pixels = Data(count: length)
        try pixels.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let address = raw.baseAddress,
                  let context = CGContext(data: address, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: info) else {
                throw Failure.bitmap
            }
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            if let background = batch.background?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                context.draw(background, in: rect)
            }
            context.draw(content, in: rect)
            // PNG stores straight alpha, whereas the drawing context premultiplies RGB.
            var source = vImage_Buffer(data: address, height: vImagePixelCount(height),
                                       width: vImagePixelCount(width), rowBytes: bytesPerRow)
            var destination = source
            guard vImageUnpremultiplyData_RGBA8888(&source, &destination, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
                throw Failure.bitmap
            }
        }
        return pixels
    }
}
