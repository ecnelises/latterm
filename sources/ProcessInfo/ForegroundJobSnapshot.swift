import Darwin
import Foundation

/// Built on the scan queue while the process collection is still alive.
/// UI lookups must not inspect another process's file descriptors.
struct ForegroundJobSnapshot {
    struct Terminal {
        let start: Date
        let device: dev_t
    }

    let deepest: iTermProcessInfo?
    let display: iTermProcessInfo?
    let names: [String]
    let chain: [NSNumber]
    let terminal: Terminal?
    let tree: ProcessTreeMonitor.Tree

    init(root: iTermProcessInfo?, previous: Terminal?, monitoring: Bool, diagnostics: Bool) {
        deepest = root?.deepestForegroundJob
        names = deepest?.foregroundJobAncestorNames ?? []
        chain = diagnostics ? deepest?.foregroundJobAncestorChainPids ?? [] : []
        guard let root else {
            tree = [:]
            terminal = nil
            display = nil
            return
        }
        tree = monitoring ? ProcessTreeMonitor.tree(root: root) : [:]
        let device: dev_t
        if let previous, root.startTime == previous.start {
            terminal = previous
            device = previous.device
        } else {
            device = root.sessionControllingTTYRdev
            if let start = root.startTime, device != 0 {
                terminal = Terminal(start: start, device: device)
            } else {
                // Never remember an unknown device or uncertain identity.
                terminal = nil
            }
        }
        display = root.deepestForegroundJob(attachedToTTYRdev: device) ?? deepest
    }

    func diagnoseShrink(from old: Self, pid: pid_t, collection: ProcessCollection) {
        let missing = old.names.enumerated().filter { !names.contains($0.element) }
        guard !missing.isEmpty else { return }
        RLog("[ANCESTRYDIAG] tracked pid \(pid) changed from \(old.names) to \(names)")
        for (index, name) in missing {
            guard old.chain.indices.contains(index) else {
                RLog("[ANCESTRYDIAG] removed \(name) had no recorded pid")
                continue
            }
            let dropped = old.chain[index].int32Value
            let alive = kill(dropped, 0) == 0
            if let info = collection.info(forProcessID: dropped) {
                RLog("[ANCESTRYDIAG] removed \(name) pid \(dropped) still present as \(info.name ?? "?") ppid=\(info.parentProcessID) parent=\(String(describing: info.parent?.processID)) fg=\(info.isForegroundJob) aliveNow=\(alive)")
            } else {
                RLog("[ANCESTRYDIAG] removed \(name) pid \(dropped) absent from snapshot, aliveNow=\(alive)")
            }
        }
        if let deepest { RLog("[ANCESTRYDIAG] \(deepest.foregroundJobAncestryDiagnostic())") }
    }
}
