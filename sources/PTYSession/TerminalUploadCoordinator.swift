import Cocoa

/// Owns the panel and the single terminal-initiated upload for a pane.
/// A selection returned after a restart must never reach the new task.
@objc final class TerminalUploadCoordinator: NSObject {
    private weak var session: PTYSession?
    private var panel: iTermOpenPanel?
    private var operation: TerminalUploadOperation?
    private var requestGeneration = 0
    @objc var isUploading: Bool { operation != nil }

    init(session: PTYSession) {
        self.session = session
    }

    struct Request {
        let supported: Bool
        let includeExtendedAttributes: Bool

        init(_ arguments: String) {
            var fields = [Substring: Substring]()
            for part in arguments.split(separator: ";") {
                guard let separator = part.firstIndex(of: "=") else { continue }
                fields[part[..<separator]] = part[part.index(after: separator)...]
            }
            supported = fields["format"].map { $0 == "tgz" } ?? true
            let version = fields["version"].flatMap { Data(base64Encoded: String($0)) }
                .flatMap { String(data: $0, encoding: .utf8) }
            includeExtendedAttributes = version?.contains("tar (GNU tar)") != true
        }
    }

    @objc(request:completion:)
    func request(_ arguments: String, completion: @escaping () -> Void) {
        let generation = session?.swiftState.inputQueueCoordinator.generation
        let requestGeneration = self.requestGeneration
        // Presenting the panel can run a nested event loop. Leave the paused
        // terminal side effect first, and always release its unpauser.
        DispatchQueue.main.async { [weak self] in
            defer { completion() }
            guard let self, requestGeneration == self.requestGeneration, let session = self.session, let generation,
                  session.swiftState.inputQueueCoordinator.acceptsInput(for: generation) else { return }
            let request = Request(arguments)
            guard request.supported else {
                let announcements = session.swiftState.announcementCoordinator
                let identifier = "UploadInUnsupportedFormatRequested"
                guard announcements.announcement(withIdentifier: identifier) == nil else { return }
                let message = "An upload with an unsupported archive format was requested. You may need a newer version of Latterm."
                let alert = iTermAnnouncementViewController.announcement(withTitle: message, style: .warning,
                                                                         withActions: []) { _ in }
                announcements.queueAnnouncement(alert, identifier: identifier)
                return
            }
            guard self.panel == nil, self.operation == nil else { return }
            let panel = iTermOpenPanel()
            self.panel = panel
            panel.preferredSSHIdentity = session.conductor?.sshIdentity ?? .localhost
            NSApp.activate(ignoringOtherApps: true)
            panel.beginWithFallback(window: session.textview?.window) { [weak self, weak panel] response, urls in
                guard let self, let panel, self.panel === panel else { return }
                self.panel = nil
                guard let session = self.session,
                      session.swiftState.inputQueueCoordinator.acceptsInput(for: generation) else { return }
                guard response == .OK, let urls, !urls.isEmpty else {
                    session.writeLatin1EncodedData(Data([3]), broadcastAllowed: false, reporting: false)
                    return
                }
                self.enqueue(urls: urls, includeExtendedAttributes: request.includeExtendedAttributes)
            }
        }
    }

    func enqueue(urls: [URL], includeExtendedAttributes: Bool) {
        guard operation == nil, let session, !session.exited, let helper = session.pasteHelper,
              let first = urls.first else { return }
        let label = first.lastPathComponent + (urls.count > 1 ? " plus \(urls.count - 1) more" : "")
        guard let file = TerminalFileUpload(name: label, size: -1) else { return }
        let writer = TerminalUploadOperation(session: session, file: file, urls: urls,
                                             includeExtendedAttributes: includeExtendedAttributes)
        writer.onFinish = { [weak self] in
            self?.operation = nil
            self?.session?.naggingController.didFinishUpload()
        }
        operation = writer
        helper.enqueue(writer)
    }

    @objc func stopIfCurrent(_ file: AnyObject) {
        guard let operation, operation.file === file else { return }
        cancel()
    }

    @objc func cancel() {
        guard let operation else { return }
        operation.interrupt()
        if self.operation === operation { session?.pasteHelper?.abort() }
    }

    @objc func discard() {
        requestGeneration &+= 1
        panel = nil
        // SSH can change destinations without replacing the PTY. Drop the
        // upload and keys typed behind it before the next shell can see them.
        if operation != nil { session?.pasteHelper?.abort() }
        operation?.abort()
    }
}

/// Reserves the paste queue across archive preparation and every wire chunk.
/// The transfer menu retains the progress object, never the file or its reader.
final class TerminalUploadOperation: NSObject, iTermPasteOperation {
    let file: TerminalFileUpload
    var onFinish: (() -> Void)?
    private weak var session: PTYSession?
    private let generation: Int
    private let urls: [URL]
    private let includeExtendedAttributes: Bool
    private var completion: (() -> Void)?
    private var worker: Task<Void, Never>?
    private var timer: Timer?
    private var stream: TerminalUploadStream?
    private var pacing: PasteContext?
    private var chunk: Data?
    private var sent = 0
    private var finished = false
    private var started = false

    init(session: PTYSession, file: TerminalFileUpload, urls: [URL], includeExtendedAttributes: Bool) {
        self.session = session
        self.file = file
        self.urls = urls
        self.includeExtendedAttributes = includeExtendedAttributes
        generation = session.swiftState.inputQueueCoordinator.generation
    }

    private var destination: PTYSession? {
        guard let session, session.swiftState.inputQueueCoordinator.acceptsInput(for: generation) else { return nil }
        return session
    }

    func start(completion: (() -> Void)!) {
        guard !finished, !started else { completion(); return }
        self.completion = completion
        guard let helper = destination?.pasteHelper,
              let event = helper.pasteEvent(with: "", slowly: false, escapeShellChars: false, isUpload: true,
                                            allowBracketing: false, tabTransform: .tabTransformNone,
                                            spacesPerTab: 0, progress: nil) else {
            abort()
            return
        }
        pacing = PasteContext(pasteEvent: event)
        started = true
        file.upload()
        guard !finished else { return }
        worker = Task { @MainActor [weak self, urls, includeExtendedAttributes] in
            do {
                let archive = try await TerminalUploadArchive.prepare(urls: urls,
                                                                    includeExtendedAttributes: includeExtendedAttributes)
                let stream = try TerminalUploadStream(archive: archive)
                guard let self, !self.finished else { return }
                self.file.fileSize = stream.wireSize
                self.stream = stream
                self.tick()
            } catch {
                self?.finish(.failed(error))
            }
        }
    }

    @MainActor private func tick() {
        guard !finished else { return }
        guard let session = destination, let stream, let pacing else { abort(); return }
        pacing.updateValues()
        let queue = session.swiftState.inputQueueCoordinator
        guard queue.readyForUpload else {
            schedule(after: max(0.01, TimeInterval(pacing.delayBetweenCalls)))
            return
        }
        if let chunk {
            self.chunk = nil
            // Keep the acknowledgement and first data in a single directed
            // write. Neither should be delivered before tar succeeds.
            let payload = sent == 0 ? Data("ok\n".utf8) + chunk : chunk
            session.writeLatin1EncodedData(payload, broadcastAllowed: false, reporting: false)
            guard !finished else { return }
            sent += chunk.count
            if sent == stream.wireSize {
                finish(.success)
            } else {
                file.didUploadBytes(sent)
                schedule(after: TimeInterval(pacing.delayBetweenCalls))
            }
            return
        }
        // Recheck backpressure on the main queue after each asynchronous read.
        let limit = Int(pacing.bytesPerCall)
        worker = Task { @MainActor [weak self] in
            do {
                let data = try await stream.next(limit: limit)
                guard let self, !self.finished else { return }
                guard !data.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                self.chunk = data
                self.tick()
            } catch {
                self?.finish(.failed(error))
            }
        }
    }

    private func schedule(after delay: TimeInterval) {
        guard !finished else { return }
        let timer = Timer(fire: Date(timeIntervalSinceNow: delay), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func interrupt() {
        guard !finished else { return }
        destination?.writeLatin1EncodedData(Data([3]), broadcastAllowed: false, reporting: false)
    }

    func abort() { finish(.cancelled) }

    private enum Outcome { case success, cancelled, failed(Error) }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        worker?.cancel()
        worker = nil
        timer?.invalidate()
        timer = nil
        stream = nil
        chunk = nil
        let resume = completion
        completion = nil
        onFinish?()
        onFinish = nil
        switch outcome {
        case .success:
            file.didUploadBytes(sent)
        case .cancelled:
            if started { file.endOfData() }
        case .failed(let error):
            if let session = destination {
                session.writeLatin1EncodedData(Data([3]), broadcastAllowed: false, reporting: false)
                let announcement = iTermAnnouncementViewController.announcement(
                    withTitle: "Could not upload files. \(error.localizedDescription)",
                    style: .warning, withActions: []) { _ in }
                session.queueAnnouncement(announcement, identifier: "TerminalUploadFailed")
            }
            FileTransferManager.sharedInstance().transferrableFile(file, didFinishTransmissionWithError: error)
        }
        resume?()
    }
}
