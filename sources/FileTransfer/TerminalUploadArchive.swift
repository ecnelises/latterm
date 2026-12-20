import Foundation
import os

/// Owns the on-disk payload until the last reader releases the archive.
final class TerminalUploadArchive: Sendable {
    let url: URL
    let size: Int
    let label: String

    /// Transfers responsibility for removing this private temporary file.
    init(adoptingTemporaryFile url: URL, size: Int, label: String) {
        self.url = url
        self.size = size
        self.label = label
    }

    deinit {
        unlink(url.path)
    }

    static func prepare(urls: [URL], includeExtendedAttributes: Bool) async throws -> TerminalUploadArchive {
        try Task.checkCancellation()
        let job = ArchiveJob()
        return try await withTaskCancellationHandler {
            // Metadata and waitUntilExit can block. Each transfer owns a
            // serial queue so it never waits behind unrelated blocking UI
            // work on the global concurrent queue or another pane's tar job.
            let queue = DispatchQueue(label: "com.latterm.upload.archive", qos: .userInitiated)
            let archive = try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Result {
                        try job.run(urls: urls, includeExtendedAttributes: includeExtendedAttributes)
                    })
                }
            }
            try Task.checkCancellation()
            return archive
        } onCancel: {
            job.cancel()
        }
    }

    private struct Selection {
        let base: String
        let paths: [String]
        let label: String

        init(urls: [URL]) throws {
            var seen = Set<[String]>()
            var directories = Set<[String]>()
            var selected = [[String]]()
            for url in urls {
                let path = url.standardizedFileURL
                let parts = path.pathComponents
                guard url.isFileURL, parts.first == "/", parts.count > 1 else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                guard seen.insert(parts).inserted else { continue }
                let attributes = try FileManager.default.attributesOfItem(atPath: path.path)
                if attributes[.type] as? FileAttributeType == .typeDirectory {
                    directories.insert(parts)
                }
                selected.append(parts)
            }

            // An explicitly selected folder already archives its descendants.
            // Use path components so that selecting “foo” never drops “foobar”.
            let roots = selected.filter { parts in
                !parts.indices.contains { directories.contains(Array(parts.prefix($0))) }
            }
            guard let first = roots.first, let name = first.last else {
                throw CocoaError(.fileReadInvalidFileName)
            }
            var common = Array(first.dropLast())
            for root in roots.dropFirst() {
                common = zip(common, root.dropLast()).prefix { $0 == $1 }.map { $0.0 }
            }
            base = NSString.path(withComponents: common)
            paths = roots.map { "./" + $0.dropFirst(common.count).joined(separator: "/") }
            label = roots.count == 1 ? name : "\(name) plus \(roots.count - 1) more"
        }
    }

    private final class ArchiveJob: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (cancelled: false, process: Process?.none))

        func cancel() {
            let process = state.withLock {
                $0.cancelled = true
                return $0.process
            }
            if let process, process.isRunning { process.terminate() }
        }

        func run(urls: [URL], includeExtendedAttributes: Bool) throws -> TerminalUploadArchive {
            let selection = try Selection(urls: urls)
            guard !state.withLock({ $0.cancelled }) else { throw CancellationError() }

            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("Latterm-\(UUID().uuidString).tgz")
            let descriptor = open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            var completed = false
            defer {
                if !completed { unlink(url.path) }
            }

            // An anonymous file lets tar emit diagnostics without blocking on a
            // full pipe. Only a short prefix is needed to explain a failure.
            guard let diagnostics = tmpfile() else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { fclose(diagnostics) }
            let errors = FileHandle(fileDescriptor: fileno(diagnostics), closeOnDealloc: false)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            var args = includeExtendedAttributes ? [] : ["--no-xattrs"]
            args += ["-c", "-z", "-b", "1", "-f", "-", "-C", selection.base]
            process.arguments = args + selection.paths
            process.environment = ProcessInfo.processInfo.environment.merging(["COPYFILE_DISABLE": "1"]) { _, new in new }
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = errors

            try process.run()
            // Cancellation can race with launch. Publish only a started child
            // and catch cancellation that happened before publication.
            let cancelled = state.withLock {
                if $0.cancelled { return true }
                $0.process = process
                return false
            }
            if cancelled && process.isRunning { process.terminate() }
            process.waitUntilExit()
            guard !state.withLock({ $0.cancelled }) else { throw CancellationError() }
            guard process.terminationStatus == 0 else {
                try errors.seek(toOffset: 0)
                let data = try errors.read(upToCount: 8192) ?? Data()
                let details = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: details.isEmpty ? "Could not prepare the upload archive." : details
                ])
            }
            guard let size = Int(exactly: try output.seekToEnd()), size > 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try output.close()
            completed = true
            return TerminalUploadArchive(adoptingTemporaryFile: url, size: size, label: selection.label)
        }
    }
}
