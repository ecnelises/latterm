import Foundation

@objc protocol SessionTitleTarget: AnyObject {
    var titleRootPID: pid_t { get }
    var jobName: String? { get }
    var processInfoProvider: ProcessInfoProvider? { get }
    var sessionProcessInfoProvider: SessionProcessInfoProvider? { get }
    @objc(updateTitleWithProcessInfo:) func updateTitle(with job: iTermProcessInfo?)
}

/// OSC 0/1/2 can change a title before the next process scan completes.
/// Reuse the last job only while both the provider and its root still match.
@objc final class SessionTitleRefresh: NSObject {
    private var lastPoll = ProcessInfo.processInfo.systemUptime
    private weak var source: SessionProcessInfoProvider?
    private var root: pid_t = 0
    private var lastJob: iTermProcessInfo?
    private var revision: UInt64 = 0

    @MainActor @objc var dirty = false

    @MainActor @objc func poll(_ target: SessionTitleTarget) {
        poll(target, now: ProcessInfo.processInfo.systemUptime)
    }

    @MainActor func poll(_ target: SessionTitleTarget, now: TimeInterval) {
        let due = now - lastPoll >= (dirty ? 0.02 : 0.7)
        if target.jobName != nil, target.processInfoProvider?.processIsDirty(target.titleRootPID) != true, !due {
            return
        }
        lastPoll = now
        let allowFallback = dirty
        // A reentrant update can dirty the title again.
        dirty = false
        refresh(target, allowFallback: allowFallback)
    }

    @MainActor @objc func refresh(_ target: SessionTitleTarget) {
        refresh(target, allowFallback: dirty)
    }

    @MainActor private func refresh(_ target: SessionTitleTarget, allowFallback: Bool) {
        let pid = target.titleRootPID
        let provider = target.sessionProcessInfoProvider
        if provider == nil || provider !== source || pid != root {
            revision &+= 1
            lastJob = nil
            source = provider
            root = pid
        }
        guard let provider else { return }
        if let job = provider.cachedProcessInfoIfAvailable() {
            revision &+= 1
            lastJob = job
            target.updateTitle(with: job)
            return
        }

        let pending = revision
        if allowFallback, let lastJob {
            target.updateTitle(with: lastJob)
        }
        provider.fetchProcessInfoForCurrentJob { [weak self, weak target, weak provider] job in
            // Several polls can share one outstanding scan. A newer cache
            // hit, provider switch or completed reply supersedes this result.
            guard let self, let target, let provider, self.revision == pending,
                  target.titleRootPID == pid, target.sessionProcessInfoProvider === provider else { return }
            self.revision &+= 1
            self.lastJob = job
            target.updateTitle(with: job)
        }
    }
}
