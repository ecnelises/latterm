import Foundation

/// Owns sessions while their panes are absent. Changing the attachment must
/// not pause or relaunch a PTY. Window callbacks can synchronously reenter
/// the registry, so keep the owner alive until the handoff has succeeded.
@MainActor
@objc final class DetachedSessionStore: NSObject {
    @objc private(set) var records = [iTermRestorableSession]()
    private var moving = Set<ObjectIdentifier>()

    @objc var sessions: [PTYSession] {
        records.flatMap { $0.sessions ?? [] }
    }

    @objc(registerRecord:)
    func register(_ record: iTermRestorableSession) -> Bool {
        guard let members = record.sessions, !members.isEmpty else { return false }
        var existing = Set(sessions.map(ObjectIdentifier.init))
        guard members.allSatisfy({ existing.insert(ObjectIdentifier($0)).inserted }) else { return false }
        records.append(record)
        return true
    }

    @objc(detachSession:record:removePane:)
    func detach(_ session: PTYSession, record: iTermRestorableSession?, removePane: () -> Void) -> Bool {
        guard let record, record.sessions?.contains(where: { $0 === session }) == true,
              register(record) else { return false }
        let key = ObjectIdentifier(record)
        moving.insert(key)
        defer { moving.remove(key) }
        removePane()
        return true
    }

    @objc(restoreSession:attachPane:)
    func restore(_ session: PTYSession, attachPane: (iTermRestorableSession) -> Bool) -> Bool {
        guard let record = records.first(where: { $0.sessions?.contains(where: { $0 === session }) == true }) else {
            return false
        }
        let key = ObjectIdentifier(record)
        guard moving.insert(key).inserted else { return false }
        defer { moving.remove(key) }
        guard attachPane(record) else { return false }
        records.removeAll { $0 === record }
        return true
    }

    @objc(replaceSession:withSession:)
    func replace(_ detached: PTYSession, with visible: PTYSession) -> Bool {
        guard !sessions.contains(where: { $0 === visible }),
              let record = records.first(where: { $0.sessions?.count == 1 && $0.sessions?.first === detached }),
              !moving.contains(ObjectIdentifier(record)) else { return false }
        record.sessions = [visible]
        record.channelParentGuid = visible.channelParentGuid
        return true
    }
}
