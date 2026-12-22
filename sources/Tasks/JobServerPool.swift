import Foundation

/// The pool owns a connection until its control channel closes. The client
/// tracks every child, while this list contains only jobs still up for adoption.
final class JobServerConnection: MultiServerClientDelegate {
    let number: Int32
    let client: MultiServerClient
    private weak var pool: JobServerPool?
    fileprivate let unclaimed = MultiServerChildInventory()

    fileprivate init(number: Int32, client: MultiServerClient, pool: JobServerPool) {
        self.number = number
        self.client = client
        self.pool = pool
        client.delegate = self
    }

    func client(_ client: MultiServerClient, discovered child: MultiServerChild) {
        pool?.discovered(child, on: self)
    }

    func client(_ client: MultiServerClient, childDidTerminate child: MultiServerChild) {
        // An extended job can still have detached bytes. Its PTY owner
        // waits after EOF. Only legacy jobs need an immediate wait.
        if child.launchID == 0 { client.wait(for: child, removing: false) }
    }

    func clientDidClose(_ client: MultiServerClient) {
        pool?.closed(self)
    }
}

/// All registry, inventory and pending-list changes happen on one queue.
/// Nothing in the pool blocks on a socket, a PTY, the UI or a job manager.
@objc final class JobServerPool: NSObject {
    typealias Reply = (JobServerConnection?) -> Void
    typealias MakeClient = (_ number: Int32, _ allowLaunch: Bool) -> MultiServerClient?
    enum Ownership { case local, inherited }
    typealias Open = (JobServerConnection, Bool, @escaping (Ownership?) -> Void) -> Void

    static let shared = JobServerPool()
    private let queue = DispatchQueue(label: "app.latterm.job-server.pool")
    private let makeClient: MakeClient
    private let open: Open
    private let canLaunch: () -> Bool
    private struct Attempt {
        let connection: JobServerConnection
        let allowLaunch: Bool
        var waiting: [Reply]
    }
    private var active = [Int32: JobServerConnection]()
    private var pending = [Int32: Attempt]()
    private weak var local: JobServerConnection?
    private var launches = [Reply]()

    init(canLaunch: @escaping () -> Bool = iTermAdvancedSettingsModel.runJobsInServers,
         makeClient: @escaping MakeClient = { number, allowLaunch in
             MultiServerSocketPaths.current.path(for: number, allowCreation: allowLaunch).map(MultiServerClient.init(path:))
         },
         open: @escaping Open = { connection, allowLaunch, reply in
             let client = connection.client
             client.connect(allowLaunch: allowLaunch) { [weak client] success in
                 guard success, let client else { return reply(nil) }
                 reply(client.belongsToCurrentProcess ? .local : .inherited)
             }
         }) {
        self.canLaunch = canLaunch
        self.makeClient = makeClient
        self.open = open
    }

    func forNewJob(on destination: DispatchQueue, completion: @escaping Reply) {
        queue.async {
            guard self.canLaunch() else { return destination.async { completion(nil) } }
            self.launches.append { connection in destination.async { completion(connection) } }
            if self.launches.count == 1 { self.findLocal(start: 1, failures: 0, inherited: 0) }
        }
    }

    func claim(_ identity: MultiServerJobIdentity, on destination: DispatchQueue,
               completion: @escaping (JobServerConnection?, MultiServerChild?) -> Void) {
        queue.async {
            self.lookup(identity.socket, allowLaunch: false) { connection in
                let child = connection?.unclaimed.claim(pid: identity.pid, launchID: identity.launchID)
                destination.async { completion(connection, child) }
            }
        }
    }

    func unclaimed(on socket: Int32, completion: @escaping ([MultiServerChild]) -> Void) {
        queue.async {
            self.lookup(socket, allowLaunch: false) { connection in
                let children = connection?.unclaimed.children ?? []
                DispatchQueue.main.async { completion(children) }
            }
        }
    }

    @objc(unclaimedChildrenOnSocket:completion:)
    static func unclaimedChildren(on socket: Int32, completion: @escaping ([MultiServerChild]) -> Void) {
        shared.unclaimed(on: socket, completion: completion)
    }

    static func firstAvailable(from start: Int32, inUse: (Int32) -> Bool) -> Int32 {
        var number = max(start, 1)
        while inUse(number) { number += 1 }
        return number
    }

    // A healthy inherited connection may restore its existing jobs, but
    // new jobs need this app as their responsible process for TCC. Keep a
    // separate retry budget for actual connection or launch failures.
    private func findLocal(start: Int32, failures: Int, inherited: Int) {
        if let local { return finishLaunches(with: local) }
        guard failures < 6, inherited <= 128 else { return finishLaunches(with: nil) }
        let candidate = Self.firstAvailable(from: start) { active[$0] != nil }
        let joiningRestore = pending[candidate]?.allowLaunch == false
        lookup(candidate, allowLaunch: true) { [weak self] connection in
            guard let self else { return }
            if let local = self.local { return self.finishLaunches(with: local) }
            if connection != nil {
                self.findLocal(start: candidate + 1, failures: failures, inherited: inherited + 1)
            } else if joiningRestore {
                // An attach-only attempt cannot create the missing daemon.
                self.findLocal(start: candidate, failures: failures, inherited: inherited)
            } else {
                self.findLocal(start: candidate + 1, failures: failures + 1, inherited: inherited)
            }
        }
    }

    private func finishLaunches(with connection: JobServerConnection?) {
        let replies = launches
        launches.removeAll()
        for reply in replies { reply(connection) }
    }

    private func lookup(_ number: Int32, allowLaunch: Bool, completion: @escaping Reply) {
        guard number > 0 else { return completion(nil) }
        if let connection = active[number] { return completion(connection) }
        if pending[number] != nil {
            pending[number]?.waiting.append(completion)
            return
        }
        guard let client = makeClient(number, allowLaunch) else { return completion(nil) }
        let connection = JobServerConnection(number: number, client: client, pool: self)
        pending[number] = Attempt(connection: connection, allowLaunch: allowLaunch, waiting: [completion])
        open(connection, allowLaunch) { [weak self, weak connection] result in
            guard let self, let connection else { return }
            self.queue.async { self.finish(connection, ownership: result) }
        }
    }

    private func finish(_ connection: JobServerConnection, ownership: Ownership?) {
        let number = connection.number
        guard pending[number]?.connection === connection,
              let attempt = pending.removeValue(forKey: number) else { return }
        if let ownership {
            active[number] = connection
            if ownership == .local { local = connection }
        }
        for waiting in attempt.waiting { waiting(ownership == nil ? nil : connection) }
    }

    func returnUnclaimed(_ child: MultiServerChild, on connection: JobServerConnection) {
        queue.async {
            guard self.active[connection.number] === connection, child.fd >= 0,
                  !connection.unclaimed.contains(child) else { return }
            connection.unclaimed.discover(child)
        }
    }

    fileprivate func discovered(_ child: MultiServerChild, on connection: JobServerConnection) {
        queue.async {
            let number = connection.number
            guard self.pending[number]?.connection === connection || self.active[number] === connection else { return }
            connection.unclaimed.discover(child)
        }
    }

    fileprivate func closed(_ connection: JobServerConnection) {
        queue.async {
            let number = connection.number
            if self.active[number] === connection {
                self.active.removeValue(forKey: number)
                if self.local === connection { self.local = nil }
            }
            // A late close must not evict a newer channel on the same socket.
            self.finish(connection, ownership: nil)
        }
    }
}
