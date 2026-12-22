import Foundation

/// Restoring the PTY task must reuse the manager and serial queue that opened the connection.
private final class RestoredJobAttachment: NSObject, iTermPartialAttachment {
    var partialResult: iTermJobManagerPartialResult!
    var jobManager: iTermJobManager!
    var queue: DispatchQueue!
    var claimed = false

    init(result: iTermJobManagerPartialResult, manager: iTermJobManager, queue: DispatchQueue) {
        partialResult = result
        jobManager = manager
        self.queue = queue
    }
}

typealias RestorationAttachments = [NSDictionary: iTermPartialAttachment]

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
        var current = arrangement
        while let child = current[SESSION_ARRANGEMENT_LIVE_SESSION] {
            guard let live = child as? PTYTab.Arrangement else { return nil }
            current = live
        }
        guard current[SESSION_ARRANGEMENT_TMUX_PANE] == nil,
              current[SESSION_ARRANGEMENT_SERVER_PID] == nil else { return nil }
        return current[SESSION_ARRANGEMENT_SERVER_DICT] as? PTYTab.Arrangement
    }

    static func openJobAttachment(for identifier: [AnyHashable: Any],
                                  makeManager: (DispatchQueue) -> iTermMultiServerJobManager?,
                                  completion: @escaping (RestorationAttachments) -> Void) {
        var connection = iTermGeneralServerConnection()
        guard iTermMultiServerJobManager.getGeneralConnection(&connection, fromRestorationIdentifier: identifier),
              connection.type == .multi else {
            completion([:])
            return
        }
        let pid = NSNumber(value: connection.multi.pid)
        let queue = DispatchQueue(label: iTermThread<AnyObject>.uniqueQueueLabel(withName: "com.iterm2.job-manager"))
        guard let manager = makeManager(queue) else {
            completion([:])
            return
        }
        DLog("Requesting partial attachment for pid \(pid)")
        manager.asyncPartialAttach(toServer: connection, withProcessID: pid) { result in
            RLog("Received partial attachment for pid \(pid)")
            completion([identifier as NSDictionary: RestoredJobAttachment(result: result, manager: manager, queue: queue)])
        }
    }
}

/// All panes in a window share one deadline. A slow sibling must never
/// withhold an already connected child from its original split.
final class RestorationAttachmentBatch {
    typealias Open = (PTYTab.Arrangement, @escaping (RestorationAttachments) -> Void) -> Void

    @discardableResult
    static func collect(tabs: [PTYTab.Arrangement], open: Open,
                        completion: @escaping (RestorationAttachments) -> Void,
                        late: @escaping ([iTermPartialAttachment]) -> Void) -> RestorationAttachmentBatch {
        var known = Set<NSDictionary>()
        var identifiers = [PTYTab.Arrangement]()
        for tab in tabs {
            guard let root = tab[TAB_ARRANGEMENT_ROOT] as? PTYTab.Arrangement else { continue }
            PTYTab.visitSessionLeaves(in: root) { session in
                if let session, let server = PTYSession.restorationServer(in: session),
                   known.insert(server as NSDictionary).inserted {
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
              iTermAdvancedSettingsModel.runJobsInServers(), iTermMultiServerJobManager.available(),
              let tabs = arrangement[TERMINAL_ARRANGEMENT_TABS] as? [PTYTab.Arrangement] else {
            DispatchQueue.main.async { completion([:]) }
            return
        }
        RestorationAttachmentBatch.collect(tabs: tabs, open: { identifier, reply in
            PTYSession.openJobAttachment(for: identifier, makeManager: iTermMultiServerJobManager.init(queue:),
                                         completion: reply)
        }, completion: completion, late: timeout)
    }
}
