import Darwin
import Foundation

@objc enum MultiServerAttachStatus: Int {
    case success
    case connectFailed
    case fatalError
}

/// The first client uses a private socket pair. Only reconnecting clients
/// pass through the named listener. The advisory lock travels with the
/// listener and remains held by the server until it exits.
@objc final class MultiServerEndpoint: NSObject {
    private static func address(_ path: String) -> sockaddr_un? {
        var result = sockaddr_un()
        let bytes = path.utf8CString
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              bytes.count <= MemoryLayout.size(ofValue: result.sun_path) else { return nil }
        result.sun_family = sa_family_t(AF_UNIX)
        result.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &result.sun_path) { target in
            bytes.withUnsafeBytes { target.copyBytes(from: $0) }
        }
        return result
    }

    @objc(connectPath:readFD:)
    static func connect(path: String, readFD: UnsafeMutablePointer<Int32>) -> MultiServerAttachStatus {
        readFD.pointee = -1
        guard var address = address(path) else { return .fatalError }
        let handles = LaunchDescriptors()
        do {
            let fd = try handles.take(socket(AF_UNIX, SOCK_STREAM, 0))
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { return .fatalError }
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if result < 0 {
                switch errno {
                case EINPROGRESS, EINTR:
                    // Run on the connection queue, never on the main thread.
                    var event = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    var error: Int32 = 0
                    var size = socklen_t(MemoryLayout<Int32>.size)
                    guard poll(&event, 1, 3000) > 0,
                          getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size) == 0,
                          error == 0 else { return .fatalError }
                case ENOENT, ECONNREFUSED:
                    return .connectFailed
                default:
                    return .fatalError
                }
            }
            readFD.pointee = handles.release(fd)
            return .success
        } catch {
            RLog("Could not open job server socket: \(error)")
            return .fatalError
        }
    }

    @objc(launchAtPath:executable:readFD:writeFD:)
    static func launch(path: String, executable: String, readFD: UnsafeMutablePointer<Int32>,
                       writeFD: UnsafeMutablePointer<Int32>) -> pid_t {
        readFD.pointee = -1
        writeFD.pointee = -1
        guard address(path) != nil else { return -1 }
        let handles = LaunchDescriptors()
        do {
            let lock = try handles.take(iTermAcquireAdvisoryLock(path + ".lock"))
            // The shared bind helper removes a stale socket. Never let it
            // remove an unrelated file at the configured path.
            var existing = stat()
            if lstat(path, &existing) == 0 {
                guard existing.st_mode & S_IFMT == S_IFSOCK, existing.st_uid == getuid() else { return -1 }
            } else if errno != ENOENT {
                return -1
            }
            let listener = try handles.take(iTermFileDescriptorServerSocketBindListen(path))
            var started = false
            defer { if !started { unlink(path) } }
            let (client, server) = try handles.socketPair()
            let (input, output) = try handles.pipe()
            let stderr = try handles.take(open("/dev/null", O_WRONLY | O_CLOEXEC))

            var environment = [String]()
            let disclaim = iTermAdvancedSettingsModel.disclaimChildren()
            if disclaim || iTermAdvancedSettingsModel.usePosixSpawn() {
                environment.append("ITERM_FDMS_USE_SPAWN=1")
            }
            if disclaim { environment.append("ITERM_FDMS_DISCLAIM=1") }
            for resource in 0..<Int32(RLIM_NLIMITS) {
                var original = rlimit()
                if iTermResourceLimitsHelperChangedLimit(resource, &original) != 0 {
                    environment.append("ITERM_FDMS_LIMIT_\(resource)=\(original.rlim_cur),\(original.rlim_max)")
                }
            }

            // Keep the server a direct child but give it its own session so
            // a signal to the launching terminal cannot take down all jobs.
            let pid = try ProcessSpawn.start(executable: executable, arguments: [path],
                                             environment: environment,
                                             descriptors: [listener, server, stderr, input, lock],
                                             newSession: true)
            started = true
            readFD.pointee = handles.release(client)
            writeFD.pointee = handles.release(output)
            return pid
        } catch {
            RLog("Could not start job server: \(error)")
            return -1
        }
    }
}
