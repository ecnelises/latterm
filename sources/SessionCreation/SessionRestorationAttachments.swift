import Foundation

/// Restoring the PTY task must reuse the manager and serial queue that opened the connection.
final class RestoredJobAttachment: NSObject, iTermPartialAttachment {
    var partialResult: iTermJobManagerPartialResult!
    var jobManager: iTermJobManager!
    var queue: DispatchQueue!
    var claimed = false
    var queuedForAdoption = false

    init(result: iTermJobManagerPartialResult, manager: iTermJobManager, queue: DispatchQueue) {
        partialResult = result
        jobManager = manager
        self.queue = queue
    }

    deinit {
        if !claimed, let partialResult {
            (jobManager as? MultiServerJobManager)?.releaseReservation(partialResult)
        }
    }
}

typealias RestorationAttachments = [NSDictionary: iTermPartialAttachment]

/// Both saved windows and individual panes use the same lookup. Keep the
/// original dictionary as the map key for shared servers. Dedicated helpers
/// use a separate key, derived only from the legacy top-level PID.
enum RestorationJob {
    case shared(PTYTab.Arrangement)
    case dedicated(pid_t)

    init?(in arrangement: PTYTab.Arrangement) {
        var current = arrangement
        while let child = current[SESSION_ARRANGEMENT_LIVE_SESSION] {
            guard let live = child as? PTYTab.Arrangement else { return nil }
            current = live
        }
        guard current[SESSION_ARRANGEMENT_TMUX_PANE] == nil else { return nil }
        if let value = current[SESSION_ARRANGEMENT_SERVER_PID] {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
                  let pid = pid_t(exactly: number), pid > 0 else { return nil }
            self = .dedicated(pid)
        } else {
            guard let fields = current[SESSION_ARRANGEMENT_SERVER_DICT] as? PTYTab.Arrangement,
                  fields[SESSION_ARRANGEMENT_SERVER_PID] == nil else { return nil }
            self = .shared(fields)
        }
    }

    var key: NSDictionary {
        switch self {
        case .shared(let fields): return fields as NSDictionary
        case .dedicated(let pid): return [SESSION_ARRANGEMENT_SERVER_PID: pid]
        }
    }

    var available: Bool {
        switch self {
        case .shared: return MultiServerJobManager.available()
        case .dedicated: return true
        }
    }

    func open(completion: @escaping (RestorationAttachments) -> Void) {
        switch self {
        case .shared(let fields):
            guard available else { return completion([:]) }
            PTYSession.openJobAttachment(for: fields, makeManager: MultiServerJobManager.init(queue:),
                                         completion: completion)
        case .dedicated(let pid):
            Self.reserve(pid: pid) { attachment in
                guard let attachment else { return completion([:]) }
                completion([self.key: attachment])
            }
        }
    }

    // A slow helper must never hold up AppKit or the other panes. A late
    // reservation can be handed to the orphan adopter without reconnecting.
    static func reserve(pid: pid_t,
                        connect: @escaping (pid_t) -> iTermFileDescriptorServerConnection = iTermFileDescriptorClientRun,
                        completion: @escaping (RestoredJobAttachment?) -> Void) {
        let queue = DispatchQueue(label: "app.latterm.job-server.reconnect")
        queue.async {
            let manager = SingleJobManager(queue: queue, server: true)
            let connection = connect(pid)
            let reserved = manager.reserve(connection)
            let matches = connection.serverPid == pid
            DispatchQueue.main.async {
                guard let reserved, matches else { return completion(nil) }
                completion(RestoredJobAttachment(result: reserved, manager: manager, queue: queue))
            }
        }
    }
}

extension PTYSession {
    @objc(tryToFinishAttachingToMultiserverWithPartialAttachment:)
    func finishAttaching(_ attachment: iTermPartialAttachment?) -> iTermJobManagerAttachResults {
        guard let attachment else { return [] }
        return withRestorationAttachment { task in
            // A damaged layout can contain the same daemon job in two panes.
            // Only one PTY may own the file descriptor and register its reads.
            if let job = attachment as? RestoredJobAttachment {
                guard !job.claimed else { return [] }
                job.claimed = true
            }
            return task.finishAttaching(toMultiserver: attachment.partialResult,
                                 jobManager: attachment.jobManager, queue: attachment.queue)
        }
    }

    /// Only the live session inside a replay owns a process. Never query
    /// a wrapper’s stale server identifier or fall back to it on a miss.
    static func restorationServer(in arrangement: PTYTab.Arrangement) -> PTYTab.Arrangement? {
        guard case .shared(let fields) = RestorationJob(in: arrangement) else { return nil }
        return fields
    }

    static func openJobAttachment(for identifier: [AnyHashable: Any],
                                  makeManager: (DispatchQueue) -> MultiServerJobManager?,
                                  completion: @escaping (RestorationAttachments) -> Void) {
        guard let identity = MultiServerJobIdentity(restorationIdentifier: identifier) else {
            completion([:])
            return
        }
        reserveJob(identity, makeManager: makeManager) { attachment in
            guard let attachment else { return completion([:]) }
            completion([identifier as NSDictionary: attachment])
        }
    }

    static func reserveJob(_ identity: MultiServerJobIdentity,
                           makeManager: (DispatchQueue) -> MultiServerJobManager? = MultiServerJobManager.init(queue:),
                           completion: @escaping (RestoredJobAttachment?) -> Void) {
        let queue = DispatchQueue(label: iTermThread<AnyObject>.uniqueQueueLabel(withName: "com.iterm2.job-manager"))
        guard let manager = makeManager(queue) else { return completion(nil) }
        DLog("Requesting partial attachment for pid \(identity.pid)")
        manager.reserve(identity) { result in
            guard let result else { return completion(nil) }
            RLog("Received partial attachment for pid \(identity.pid)")
            completion(RestoredJobAttachment(result: result, manager: manager, queue: queue))
        }
    }
}

/// All panes in a window share one deadline. A slow sibling must never
/// withhold an already connected child from its original split.
final class RestorationAttachmentBatch {
    typealias Open = (RestorationJob, @escaping (RestorationAttachments) -> Void) -> Void

    @discardableResult
    static func collect(tabs: [PTYTab.Arrangement], open: Open,
                        completion: @escaping (RestorationAttachments) -> Void,
                        late: @escaping ([iTermPartialAttachment]) -> Void) -> RestorationAttachmentBatch {
        var known = Set<NSDictionary>()
        var identifiers = [RestorationJob]()
        for tab in tabs {
            guard let root = tab[TAB_ARRANGEMENT_ROOT] as? PTYTab.Arrangement else { continue }
            PTYTab.visitSessionLeaves(in: root) { session in
                if let session, let server = RestorationJob(in: session),
                   known.insert(server.key).inserted {
                    identifiers.append(server)
                }
                return true
            }
        }
        let batch = RestorationAttachmentBatch(count: identifiers.count, completion: completion, late: late)
        for server in identifiers {
            open(server) { attachments in
                DispatchQueue.main.async { batch.receive(attachments) }
            }
        }
        if !identifiers.isEmpty { batch.scheduleDeadline() }
        return batch
    }

    private var remaining: Int
    private var pending = RestorationAttachments()
    private var completion: ((RestorationAttachments) -> Void)?
    private let late: (([iTermPartialAttachment]) -> Void)?

    init(count: Int, completion: @escaping (RestorationAttachments) -> Void,
         late: (([iTermPartialAttachment]) -> Void)? = nil) {
        remaining = count
        self.completion = completion
        self.late = late
        if count == 0 { DispatchQueue.main.async { self.finish() } }
    }

    func scheduleDeadline() {
        let timeout = iTermAdvancedSettingsModel.timeoutForDaemonAttachment()
        let duration = timeout.isFinite ? max(0, timeout) : 10
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: finish)
    }

    func receive(_ attachments: RestorationAttachments) {
        guard completion != nil else {
            late?(Array(attachments.values))
            return
        }
        pending.merge(attachments) { _, new in new }
        remaining -= 1
        if remaining == 0 { finish() }
    }

    func finish() {
        guard let completion else { return }
        self.completion = nil
        let result = pending
        pending.removeAll()
        completion(result)
    }
}

extension PseudoTerminal {
    @objc(openPartialAttachmentsForArrangement:timeout:completion:)
    func openPartialAttachments(forArrangement arrangement: PTYTab.Arrangement,
                                timeout: @escaping ([iTermPartialAttachment]) -> Void,
                                completion: @escaping (RestorationAttachments) -> Void) {
        // Snapshot windows must not claim a daemon child, even temporarily.
        guard arrangement[TERMINAL_ARRANGEMENT_ARCHIVE] == nil,
              iTermAdvancedSettingsModel.runJobsInServers(),
              let tabs = arrangement[TERMINAL_ARRANGEMENT_TABS] as? [PTYTab.Arrangement] else {
            DispatchQueue.main.async { completion([:]) }
            return
        }
        RestorationAttachmentBatch.collect(tabs: tabs, open: { job, reply in
            job.open(completion: reply)
        }, completion: completion, late: timeout)
    }
}
