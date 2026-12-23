import Foundation

@MainActor
extension PTYTask: SessionProcessInfoProvider {
    // Registration, title polling, and ancestry notifications must all use
    // the same key. A local tmux pane tracks its client, not the gateway.
    @objc var foregroundRootPID: pid_t {
        tmuxClientProcessID?.int32Value ?? pid
    }

    func cachedProcessInfoIfAvailable() -> iTermProcessInfo? {
        cachedForegroundJob(in: LocalProcessCache.shared)
    }

    func cachedForegroundJob(in cache: ProcessInfoProvider) -> iTermProcessInfo? {
        cachedForegroundJob(for: foregroundRootPID, in: cache)
    }

    private func cachedForegroundJob(for root: pid_t, in cache: ProcessInfoProvider) -> iTermProcessInfo? {
        guard root > 0 else { return nil }
        if let job = cache.deepestForegroundJob(for: root), job.name != nil { return job }
        if requestedForegroundPID == root { cache.setNeedsUpdate(true) }
        return nil
    }

    func fetchProcessInfoForCurrentJob(completion: @escaping (iTermProcessInfo?) -> Void) {
        fetchForegroundJob(in: LocalProcessCache.shared, completion: completion)
    }

    func fetchForegroundJob(in cache: ProcessInfoProvider,
                            completion: @escaping (iTermProcessInfo?) -> Void) {
        let root = foregroundRootPID
        guard root > 0 else {
            completion(nil)
            return
        }
        if let job = cachedForegroundJob(for: root, in: cache) {
            completion(job)
            return
        }
        // Only the first cache miss per root bypasses rate limiting.
        // Subsequent title polls will pick up the refreshed snapshot.
        guard requestedForegroundPID != root else { return }
        requestedForegroundPID = root
        cache.requestImmediateUpdate { [weak self, weak cache] in
            guard let self, self.foregroundRootPID == root, let cache else { return }
            completion(cache.deepestForegroundJob(for: root))
        }
    }
}
