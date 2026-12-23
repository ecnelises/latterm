import AppKit

/// The app scans while saved windows are decoding. Wait for their claims
/// before querying the remaining jobs, then open them as tabs in one window.
@MainActor @objc final class OrphanServerAdopter: NSObject {
    enum Endpoint: Hashable {
        case dedicated(pid_t)
        case shared(Int32)
    }
    enum Job {
        case shared(MultiServerJobIdentity)
        case reserved(iTermPartialAttachment)
    }

    typealias Resolve = (Endpoint, @escaping ([Job]) -> Void) -> Void
    typealias Present = (Job, PseudoTerminal?, @escaping (PseudoTerminal?) -> Void) -> Void
    @objc static let shared: OrphanServerAdopter? = {
        guard iTermAdvancedSettingsModel.runJobsInServers(), !NSApp.isRunningUnitTests() else { return nil }
        return OrphanServerAdopter(scan: scan, resolve: resolve, present: present)
    }()

    @objc static func startScanning() { _ = shared }

    private let scanned = DispatchGroup()
    private let pending = DispatchGroup()
    private var requested = false
    private var endpoints = Set<Endpoint>()
    private var restored = Set<Endpoint>()
    private var jobs = FIFOQueue<Job>()
    private var presenting = false
    private weak var window: PseudoTerminal?
    private let resolve: Resolve
    private let present: Present

    init(scan: @escaping () -> Set<Endpoint>, resolve: @escaping Resolve, present: @escaping Present) {
        self.resolve = resolve
        self.present = present
        super.init()
        scanned.enter()
        DispatchQueue.global(qos: .utility).async {
            let endpoints = scan()
            DispatchQueue.main.async {
                self.endpoints = endpoints
                self.scanned.leave()
            }
        }
    }

    private nonisolated static func scan() -> Set<Endpoint> {
        let directory = String(cString: iTermFileDescriptorDirectory())
        let prefix = String(cString: iTermFileDescriptorSocketNamePrefix())
        var endpoints = Set<Endpoint>()
        for path in MultiServerSocketPaths.dedicatedSockets(in: directory, prefix: prefix) {
            let pid = iTermFileDescriptorProcessIdFromPath(path)
            if pid > 0 { endpoints.insert(.dedicated(pid)) }
        }
        if MultiServerJobManager.available() {
            for number in MultiServerSocketPaths.current.discover() { endpoints.insert(.shared(number)) }
        }
        return endpoints
    }

    func didRestore(serverPID: pid_t) {
        // Layout restoration may finish before the directory scan.
        restored.insert(.dedicated(serverPID))
    }

    @objc(openWindowWithOrphansWithCompletion:)
    func openWindow(completion: (() -> Void)?) {
        if !requested {
            requested = true
            pending.enter()
            scanned.notify(queue: .main) {
                PTYSessionRestoration.afterPendingLookups {
                    self.openRemaining()
                    self.pending.leave()
                }
            }
        }
        if let completion { pending.notify(queue: .main, execute: completion) }
    }

    private func openRemaining() {
        for endpoint in endpoints.subtracting(restored) {
            pending.enter()
            resolve(endpoint) { found in
                if !self.restored.contains(endpoint) {
                    for job in found { self.enqueue(job) }
                }
                self.pending.leave()
            }
        }
        endpoints.removeAll()
    }

    private static func resolve(_ endpoint: Endpoint, completion: @escaping ([Job]) -> Void) {
        switch endpoint {
        case .shared(let number):
            JobServerPool.shared.unclaimed(on: number) { children in
                let jobs: [Job] = children.compactMap { child in
                    guard let identity = MultiServerJobIdentity(socket: number, pid: child.pid,
                                                                launchID: child.launchID) else { return nil }
                    return .shared(identity)
                }
                completion(jobs)
            }
        case .dedicated(let pid):
            RestorationJob.reserve(pid: pid) { attachment in
                completion(attachment.map { [.reserved($0)] } ?? [])
            }
        }
    }

    @objc func adoptPartialAttachments(_ attachments: [iTermPartialAttachment]) {
        for attachment in attachments where attachment.partialResult?.shouldRegister == true {
            enqueue(.reserved(attachment))
        }
    }

    private func enqueue(_ job: Job) {
        if case .reserved(let attachment as RestoredJobAttachment) = job {
            guard !attachment.claimed, !attachment.queuedForAdoption else { return }
            attachment.queuedForAdoption = true
        }
        pending.enter()
        jobs.enqueue(job)
        presentNext()
    }

    private func presentNext() {
        guard !presenting, let job = jobs.dequeue() else { return }
        presenting = true
        present(job, window) { host in
            if self.window == nil { self.window = host }
            self.pending.leave()
            // A synchronous launch may itself restore another session.
            DispatchQueue.main.async {
                self.presenting = false
                self.presentNext()
            }
        }
    }

    // A saved pane can win the job after discovery. Only a confirmed
    // reservation warrants creating a window or showing a recovery notice.
    static func reserve(_ job: Job,
                        makeManager: (DispatchQueue) -> MultiServerJobManager? = MultiServerJobManager.init(queue:),
                        completion: @escaping (iTermPartialAttachment?) -> Void) {
        func deliver(_ attachment: iTermPartialAttachment?) {
            guard let attachment, attachment.partialResult?.shouldRegister == true,
                  (attachment as? RestoredJobAttachment)?.claimed != true else { return completion(nil) }
            completion(attachment)
        }
        switch job {
        case .reserved(let attachment):
            deliver(attachment)
        case .shared(let identity):
            PTYSession.reserveJob(identity, makeManager: makeManager) { attachment in
                DispatchQueue.main.async { deliver(attachment) }
            }
        }
    }

    private static func present(_ job: Job, in window: PseudoTerminal?,
                                completion: @escaping (PseudoTerminal?) -> Void) {
        guard iTermAdvancedSettingsModel.runJobsInServers() else { return completion(nil) }
        reserve(job) { attachment in
            guard let attachment else { return completion(nil) }
            present(attachment, in: window, completion: completion)
        }
    }

    private static func present(_ attachment: iTermPartialAttachment, in window: PseudoTerminal?,
                                completion: @escaping (PseudoTerminal?) -> Void) {
        let launcher = iTermSessionLauncher(profile: nil, windowController: window)
        launcher.style = .tab
        launcher.makeKey = false
        launcher.canActivate = false
        launcher.respectTabbingMode = false
        launcher.makeSession = { profile, terminal, ready in
            guard let factory = terminal.sessionFactory else { return ready(nil) }
            let session = factory.newSession(withProfile: profile, parent: nil)
            terminal.addSession(inNewTab: session)
            let request = SessionLaunchRequest(
                session: session, objectType: .windowObject, origin: .adoption(attachment),
                environment: [:], windowController: terminal,
                ready: { ok in
                    if ok { session.updateSizeAfterAttach() }
                    ready(ok ? session : nil)
                })
            factory.attachOrLaunch(with: request)
        }
        launcher.didCreateSession = { session in
            guard let session else { return completion(nil) }
            session.showOrphanAnnouncement()
            completion(iTermController.sharedInstance()?.terminal(with: session))
        }
        launcher.launch(completion: nil)
    }
}
