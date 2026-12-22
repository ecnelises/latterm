import AppKit
import Darwin

/// Process watches outlive control connections. Disconnecting a client or
/// failing its handshake must not leave a zombie when the daemon later exits.
final class JobServerProcess {
    static let shared = JobServerProcess()
    private let queue = DispatchQueue(label: "app.latterm.job-server.reaper")
    private struct Watch {
        let path: String
        let source: DispatchSourceProcess
    }
    private var watches = [pid_t: Watch]()
    @MainActor private static let alerts = iTermRateLimitedUpdate(name: "Job server", minimumInterval: 2)

    static func installedExecutable() -> String? {
        do {
            return try JobServerInstallation.install(processProvider: ProcessCollection.localSnapshot)
        } catch {
            RLog("Could not install the job server: \(error)")
            let reason = error.localizedDescription
            DispatchQueue.main.async {
                alerts.performRateLimitedBlock {
                    let alert = NSAlert()
                    alert.messageText = "Problem Starting Latterm Daemon"
                    alert.informativeText = reason
                    alert.runModal()
                }
            }
            return nil
        }
    }

    // A short fallback path and the normal directory can contain the same
    // socket number. Reuse only the exact live helper this process spawned.
    func owns(_ pid: pid_t, at path: String) -> Bool {
        queue.sync { watches[pid]?.path == path }
    }

    func watch(_ pid: pid_t, at path: String) {
        queue.async { [self] in
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: self.queue)
            self.watches[pid] = Watch(path: path, source: source)
            source.setEventHandler { [weak self] in self?.reap(pid) }
            source.activate()
            // The child can exit before dispatch registers the watch.
            self.reap(pid)
        }
    }

    private func reap(_ pid: pid_t) {
        guard let source = watches[pid]?.source else { return }
        var status: Int32 = 0
        var result: pid_t
        repeat {
            result = waitpid(pid, &status, WNOHANG)
        } while result < 0 && errno == EINTR
        guard result != 0 else { return }
        let error = errno
        source.cancel()
        watches.removeValue(forKey: pid)
        if result < 0 {
            RLog("Could not reap job server \(pid): errno \(error)")
        } else {
            RLog("Job server \(pid) ended with wait status \(status)")
        }
    }
}
