import AppKit
import Darwin

/// The registry owns registrations, pending requests and the published
/// snapshot. Only the worker enumerates processes or resolves their names.
@objc(iTermProcessCache)
final class LocalProcessCache: NSObject {
    @objc(sharedInstance) static let shared: LocalProcessCache = {
        let cache = LocalProcessCache()
        if Thread.isMainThread {
            MainActor.assumeIsolated { cache.start() }
        } else {
            DispatchQueue.main.async { cache.start() }
        }
        return cache
    }()

    @objc static let ancestorsDidChange = Notification.Name("iTermProcessCacheForegroundJobAncestorsDidChangeNotification")
    @objc static let ancestorPIDKey = "pid"
    @objc static let ancestorsKey = "ancestors"

    private final class Root {
        let monitor = ProcessTreeMonitor()
        var snapshot: ForegroundJobSnapshot?
        var dirty = false
    }
    private struct Input {
        let root: Root
        let previous: ForegroundJobSnapshot?
    }

    private let registry = DispatchQueue(label: "app.latterm.process-cache.registry")
    private let worker = DispatchQueue(label: "app.latterm.process-cache.scan")
    private let collect: () -> ProcessCollection
    private let monitorProcesses: () -> Bool
    private let pruneNames: Bool
    private var roots = [pid_t: Root]()
    private var collection: ProcessCollection?
    private var completions = [() -> Void]()
    private var pendingScan = false
    private var needsUpdate = false
    private var forcing = false
    @MainActor private var rate: iTermRateLimitedUpdate?

    init(collect: @escaping () -> ProcessCollection = ProcessCollection.localSnapshot,
         monitor: @escaping () -> Bool = iTermAdvancedSettingsModel.fastForegroundJobUpdates,
         pruneNames: Bool = true) {
        self.collect = collect
        self.monitorProcesses = monitor
        self.pruneNames = pruneNames
    }

    @MainActor private func start() {
        rate = iTermRateLimitedUpdate(name: "Process cache", minimumInterval: 0.5)
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            center.addObserver(self, selector: #selector(activityChanged(_:)), name: name, object: nil)
        }
        setNeedsUpdate(true)
    }

    @MainActor @objc private func activityChanged(_ note: Notification) {
        rate?.minimumInterval = note.name == NSApplication.didBecomeActiveNotification ? 0.5 : 5
    }

    func setNeedsUpdate(_ value: Bool) {
        registry.async {
            self.needsUpdate = value
            if value { DispatchQueue.main.async { self.schedule(urgent: false) } }
        }
    }

    private func processChanged() {
        dispatchPrecondition(condition: .onQueue(registry))
        needsUpdate = true
        guard !forcing else { return }
        forcing = true
        DispatchQueue.main.async {
            self.schedule(urgent: true)
            self.registry.async { self.forcing = false }
        }
    }

    @MainActor private func schedule(urgent: Bool) {
        rate?.performRateLimitedBlock { [weak self] in self?.refreshIfNeeded() }
        if urgent { rate?.perform(withinDuration: 0.0167) }
    }

    func refreshIfNeeded() {
        registry.async {
            if self.needsUpdate { self.enqueueScan() }
        }
    }

    func requestImmediateUpdate(completion: @escaping () -> Void) {
        registry.async {
            self.completions.append(completion)
            self.enqueueScan()
        }
    }

    private func enqueueScan() {
        dispatchPrecondition(condition: .onQueue(registry))
        guard !pendingScan else { return }
        pendingScan = true
        worker.async { self.scan(forced: false) }
    }

    func updateSynchronously() {
        // No wait on a main-queue completion. The scanner never syncs
        // back to the main queue, even when this is called by AppKit.
        worker.sync { self.scan(forced: true) }
    }

    private func scan(forced: Bool) {
        dispatchPrecondition(condition: .onQueue(worker))
        // Consume the flag at the start. A fork or exec during collection
        // must request a later scan even if this one has not published yet.
        let pending = registry.sync { () -> ([pid_t: Input], [() -> Void])? in
            guard forced || pendingScan else { return nil }
            pendingScan = false
            needsUpdate = false
            defer { completions.removeAll() }
            return (roots.mapValues { Input(root: $0, previous: $0.snapshot) }, completions)
        }
        guard let (inputs, callbacks) = pending else { return }
        autoreleasepool {
            let current = collect()
            let diagnostics = iTermAdvancedSettingsModel.logForegroundJobAncestryDiagnostics()
            let monitoring = monitorProcesses()
            var results = [pid_t: ForegroundJobSnapshot]()
            for (pid, input) in inputs {
                let snapshot = ForegroundJobSnapshot(root: current.info(forProcessID: pid),
                                                     previous: input.previous?.terminal,
                                                     monitoring: monitoring, diagnostics: diagnostics)
                if diagnostics, let previous = input.previous, previous.names != snapshot.names {
                    snapshot.diagnoseShrink(from: previous, pid: pid, collection: current)
                }
                results[pid] = snapshot
            }
            if pruneNames { ProcessNameCache.shared.prune(toLivePids: current.processIDs) }
            let old = registry.sync { () -> ProcessCollection? in
                let old = collection
                collection = current
                var changes = [pid_t: [String]]()
                for (pid, snapshot) in results {
                    // A numeric PID alone does not identify a registration.
                    guard let root = roots[pid], root === inputs[pid]?.root else { continue }
                    let changed = root.monitor.reconcile(snapshot.tree, on: registry) { [weak self, weak root] in
                        guard let self, let root, self.roots[pid] === root else { return }
                        self.processChanged()
                    }
                    if changed || snapshot.deepest?.processID != root.snapshot?.deepest?.processID {
                        root.dirty = true
                    }
                    if (root.snapshot?.names ?? []) != snapshot.names { changes[pid] = snapshot.names }
                    root.snapshot = snapshot
                }
                post(changes)
                return old
            }
            // Release the previous process table off the registry queue.
            withExtendedLifetime(old) {}
            if !callbacks.isEmpty { DispatchQueue.main.async { callbacks.forEach { $0() } } }
        }
    }

    private func post(_ changes: [pid_t: [String]]) {
        guard !changes.isEmpty else { return }
        DispatchQueue.main.async {
            for (pid, names) in changes {
                NotificationCenter.default.post(name: Self.ancestorsDidChange, object: self,
                                                userInfo: [Self.ancestorPIDKey: pid, Self.ancestorsKey: names])
            }
        }
    }

    func register(trackedPID pid: pid_t) {
        guard pid > 0 else { return }
        registry.async {
            guard self.roots[pid] == nil else { return }
            self.roots[pid] = Root()
            self.enqueueScan()
        }
    }

    func unregister(trackedPID pid: pid_t) {
        registry.async {
            guard let removed = self.roots.removeValue(forKey: pid) else { return }
            // Announce a final exit even if the PTY and process disappeared
            // together and no subsequent title poll is possible.
            if removed.snapshot?.names.isEmpty == false { self.post([pid: []]) }
        }
    }

    func processIsDirty(_ pid: pid_t) -> Bool {
        registry.sync {
            guard let root = roots[pid], root.dirty else { return false }
            root.dirty = false
            return true
        }
    }

    func processInfo(for pid: pid_t) -> iTermProcessInfo? {
        registry.sync { collection?.info(forProcessID: pid) }
    }

    func deepestForegroundJob(for pid: pid_t) -> iTermProcessInfo? {
        registry.sync { roots[pid]?.snapshot?.deepest }
    }

    func displayForegroundJob(for pid: pid_t) -> iTermProcessInfo? {
        registry.sync { roots[pid]?.snapshot?.display }
    }

    func send(signal: Int32, toPID pid: Int32) {
        kill(pid, signal)
    }
}

extension LocalProcessCache: ProcessInfoProvider {}
