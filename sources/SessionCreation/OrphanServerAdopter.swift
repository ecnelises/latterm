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
            // A legacy helper can take seconds to send the master descriptor.
            // It must never hold up AppKit or discovery of unrelated jobs.
            let queue = DispatchQueue(label: "app.latterm.job-server.reconnect")
            queue.async {
                let manager = SingleJobManager(queue: queue, server: true)
                let reservation = manager.reserve(iTermFileDescriptorClientRun(pid))
                DispatchQueue.main.async {
                    guard let reservation else { return completion([]) }
                    let attachment = RestoredJobAttachment(result: reservation, manager: manager, queue: queue)
                    completion([.reserved(attachment)])
                }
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

    private static func present(_ job: Job, in window: PseudoTerminal?,
                                completion: @escaping (PseudoTerminal?) -> Void) {
        guard iTermAdvancedSettingsModel.runJobsInServers() else { return completion(nil) }
        let launcher = iTermSessionLauncher(profile: nil, windowController: window)
        launcher.style = .tab
        launcher.makeKey = false
        launcher.canActivate = false
        launcher.respectTabbingMode = false
        launcher.makeSession = { profile, terminal, ready in
            guard let factory = terminal.sessionFactory else { return ready(nil) }
            let session = factory.newSession(withProfile: profile, parent: nil)
            terminal.addSession(inNewTab: session)
            let connection: iTermGeneralServerConnection?
            let attachment: iTermPartialAttachment?
            switch job {
            case .shared(let identity):
                connection = identity.connection
                attachment = nil
            case .reserved(let reserved):
                connection = nil
                attachment = reserved
            }
            let request = iTermSessionAttachOrLaunchRequest(
                session: session, canPrompt: false, objectType: .windowObject,
                hasServerConnection: connection != nil, serverConnection: connection ?? iTermGeneralServerConnection(),
                urlString: nil, allowURLSubs: false, environment: [:],
                customShell: ITAddressBookMgr.customShell(forProfile: profile), oldCWD: nil, forceUseOldCWD: false,
                command: nil, isUTF8: nil, substitutions: nil, windowController: terminal,
                ready: { ok in
                    if ok, attachment != nil { session.updateSizeAfterAttach() }
                    ready(ok ? session : nil)
                }, completion: nil)
            request.partialAttachment = attachment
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
