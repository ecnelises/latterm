import Darwin
import Foundation

/// Both direct jobs and the compatibility server start in the small bundled
/// helper. It acquires the controlling TTY before exec. No fork callbacks,
/// temporary filesystem socket or cross-thread accept are needed in the app.
@objc final class PTYProcessLaunch: NSObject {
    @objc let pid: pid_t
    @objc let tty: String
    private let master: Int32
    private let connection: Int32
    private let death: Int32
    private let handles: LaunchDescriptors

    private init(pid: pid_t, tty: String, master: Int32, connection: Int32,
                 death: Int32, handles: LaunchDescriptors) {
        self.pid = pid
        self.tty = tty
        self.master = master
        self.connection = connection
        self.death = death
        self.handles = handles
    }

    @objc func takeMaster() -> Int32 { handles.release(master) }
    @objc func takeConnection() -> Int32 { handles.release(connection) }
    @objc func takeDeathPipe() -> Int32 { handles.release(death) }

    @objc(startWithCommand:arguments:environment:directory:state:server:error:)
    static func start(command: String, arguments: [String], environment: [String], directory: String?,
                      state: UnsafeMutablePointer<iTermTTYState>, server: Bool) throws -> PTYProcessLaunch {
        guard !arguments.isEmpty, !command.isEmpty else { throw POSIXError(.EINVAL) }
        guard let helper = Bundle(for: self).path(forAuxiliaryExecutable: "iTermServer") else {
            throw POSIXError(.ENOENT)
        }
        let setup = LaunchDescriptors()
        let parent = LaunchDescriptors()
        var master: Int32 = -1
        var slave: Int32 = -1
        guard iTermOpenPTY(&master, &slave, state) == 0 else { throw ProcessSpawn.error(errno) }
        try setup.adopt(master, slave)
        let flags = fcntl(master, F_GETFL)
        guard flags >= 0, fcntl(master, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw ProcessSpawn.error(errno)
        }
        let tty = withUnsafeBytes(of: &state.pointee.tty) {
            String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }

        var connection: Int32 = -1
        var death: Int32 = -1
        let mapped: [Int32]
        if server {
            let (client, socket) = try setup.socketPair()
            let (read, write) = try setup.pipe()
            parent.transfer(client, from: setup)
            parent.transfer(read, from: setup)
            connection = client
            death = read
            mapped = [master, slave, socket, write]
        } else {
            mapped = [slave, slave, slave]
        }

        let mode = server ? "--single-pty" : "--exec-pty"
        // The single-job server uses argv[0] as its executable. Pass the
        // same socket namespace that its reconnecting client will use.
        let parameter = server ? String(cString: iTermFileDescriptorSocketNamePrefix()) : command
        let bootstrap = [mode, ProcessSpawn.originalLimits, directory ?? "", parameter]
        let pid = try ProcessSpawn.start(executable: helper, arguments: bootstrap + arguments,
                                         environment: environment, descriptors: mapped, newSession: true)
        parent.transfer(master, from: setup)
        return PTYProcessLaunch(pid: pid, tty: tty, master: master, connection: connection,
                                death: death, handles: parent)
    }
}
