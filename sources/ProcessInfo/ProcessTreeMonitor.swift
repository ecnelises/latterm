import Foundation

/// One watch per PID under a tracked session. Reconcile by PID so adding
/// one process to a wide tree does not scan every sibling for every child.
final class ProcessTreeMonitor {
    typealias Tree = [pid_t: pid_t]

    private final class Watch {
        let source: DispatchSourceProcess

        init(pid: pid_t, queue: DispatchQueue) {
            source = DispatchSource.makeProcessSource(identifier: pid,
                                                       eventMask: [.exit, .fork, .exec, .signal],
                                                       queue: queue)
        }

        deinit { source.cancel() }
    }

    private var watches = [pid_t: Watch]()
    private var previous = Tree()

    static func tree(root: iTermProcessInfo) -> Tree {
        var result = Tree()
        var pending = [(root, 0)]
        while let (node, depth) = pending.popLast() {
            guard node.processID > 0, result[node.processID] == nil else { continue }
            result[node.processID] = node.parentProcessID
            if depth < 50 {
                for child in node.children { pending.append((child, depth + 1)) }
            }
        }
        return result
    }

    /// Called only on the registry queue. A queued event from an old
    /// watch must not invalidate its replacement when the PID is reused.
    func reconcile(_ tree: Tree, on queue: DispatchQueue, change: @escaping () -> Void) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        var changed = tree != previous
        previous = tree
        for pid in watches.keys where tree[pid] == nil { watches.removeValue(forKey: pid) }
        for pid in tree.keys where watches[pid] == nil {
            let watch = Watch(pid: pid, queue: queue)
            watches[pid] = watch
            watch.source.setEventHandler { [weak self, weak watch] in
                guard let self, let watch, self.watches[pid] === watch else { return }
                if watch.source.data.contains(.exit) { self.watches.removeValue(forKey: pid) }
                change()
            }
            watch.source.activate()
            changed = true
        }
        return changed
    }
}
