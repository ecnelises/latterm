import Foundation

/// Storage versions 0 and 1 predate launch identities. New servers echo the
/// original launch nonce across connections, even when the job has exited.
struct MultiServerJobIdentity: Hashable, Sendable {
    let socket: Int32
    let pid: pid_t
    let launchID: UInt64

    init?(socket: Int32, pid: pid_t, launchID: UInt64) {
        guard socket > 0, pid > 0 else { return nil }
        self.socket = socket
        self.pid = pid
        self.launchID = launchID
    }

    init?(restorationIdentifier fields: [AnyHashable: Any]) {
        func integer(_ key: String) -> Int32? {
            guard let number = fields[key] as? NSNumber,
                  CFGetTypeID(number) == CFNumberGetTypeID() else { return nil }
            return Int32(exactly: number)
        }

        guard fields["Type"] as? String == "multiserver",
              let version = integer("Version"), let socket = integer("Socket"),
              let pid = integer("Child PID") else { return nil }
        let launchID: UInt64
        switch version {
        case 0, 1:
            guard fields["Launch ID"] == nil else { return nil }
            launchID = 0
        case 2:
            guard let text = fields["Launch ID"] as? String, text.utf8.count == 16,
                  text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  let id = UInt64(text, radix: 16), id != 0 else { return nil }
            launchID = id
        default:
            return nil
        }
        self.init(socket: socket, pid: pid, launchID: launchID)
    }

    var restorationIdentifier: [String: Any] {
        var fields: [String: Any] = ["Type": "multiserver", "Version": launchID == 0 ? 1 : 2,
                                     "Socket": socket, "Child PID": pid]
        // A string preserves all 64 bits through both property lists and
        // graph archives, including values beyond the signed integer range.
        if launchID != 0 { fields["Launch ID"] = String(format: "%016llx", launchID) }
        return fields
    }

    var connection: iTermGeneralServerConnection {
        var result = iTermGeneralServerConnection()
        result.type = .multi
        result.multi.number = socket
        result.multi.pid = pid
        result.multi.launchID = launchID
        return result
    }
}

extension iTermMultiServerJobManager {
    @objc(restorationIdentifierWithSocket:pid:launchID:)
    static func restorationIdentifier(socket: Int32, pid: pid_t, launchID: UInt64) -> [String: Any]? {
        MultiServerJobIdentity(socket: socket, pid: pid, launchID: launchID)?.restorationIdentifier
    }
}

/// Owned by one connection queue. A stale checkpoint must leave the real
/// child available to the next pane or to orphan adoption.
@objc final class MultiServerChildInventory: NSObject {
    @objc private(set) var children = [MultiServerChild]()

    @objc func discover(_ child: MultiServerChild) {
        children.append(child)
    }

    @objc func contains(_ child: MultiServerChild) -> Bool {
        children.contains { $0 === child }
    }

    @objc func remove(_ child: MultiServerChild) {
        children.removeAll { $0 === child }
    }

    @objc func drain() -> [MultiServerChild] {
        defer { children = [] }
        return children
    }

    // A finished job may still be waiting to be claimed when the kernel
    // recycles its PID. A legacy request can only select an unambiguous PID.
    private func index(pid: pid_t, launchID: UInt64) -> Int? {
        var found: Int?
        for (index, child) in children.enumerated() where child.pid == pid {
            if launchID != 0 && child.launchID != launchID { continue }
            guard found == nil else { return nil }
            found = index
        }
        return found
    }

    @objc(matchProcessID:launchID:)
    func match(pid: pid_t, launchID: UInt64) -> MultiServerChild? {
        guard let index = index(pid: pid, launchID: launchID) else { return nil }
        return children[index]
    }

    @objc(claimProcessID:launchID:)
    func claim(pid: pid_t, launchID: UInt64) -> MultiServerChild? {
        guard let index = index(pid: pid, launchID: launchID) else { return nil }
        return children.remove(at: index)
    }
}
