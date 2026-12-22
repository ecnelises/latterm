import Darwin
import Foundation

/// Launch an absolute executable without running application code in a
/// post-fork copy of the multithreaded GUI. Only the listed descriptors
/// survive exec, in the order given. The caller retains its descriptors.
enum ProcessSpawn {
    static var originalLimits: String {
        (0..<Int32(RLIM_NLIMITS)).compactMap { resource in
            var original = rlimit()
            guard iTermResourceLimitsHelperChangedLimit(resource, &original) != 0 else { return nil }
            return "\(resource)=\(original.rlim_cur):\(original.rlim_max)/"
        }.joined()
    }

    static func start(executable: String, arguments: [String], environment: [String],
                      descriptors: [Int32], newSession: Bool) throws -> pid_t {
        guard executable.hasPrefix("/"), !executable.utf8.contains(0) else { throw POSIXError(.EINVAL) }
        var attributes: posix_spawnattr_t?
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        var flags = POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        if newSession { flags |= POSIX_SPAWN_SETSID }
        try check(posix_spawnattr_setflags(&attributes, Int16(flags)))
        var defaults = sigset_t()
        var mask = sigset_t()
        sigfillset(&defaults)
        sigemptyset(&mask)
        try check(posix_spawnattr_setsigdefault(&attributes, &defaults))
        try check(posix_spawnattr_setsigmask(&attributes, &mask))

        var actions: posix_spawn_file_actions_t?
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }

        // An earlier dup2 can overwrite a later source (including the lock
        // descriptor when stdin or stdout was closed). Move just those
        // sources out of the target range in the parent.
        var temporary = [Int32]()
        defer { for fd in temporary { close(fd) } }
        for (index, original) in descriptors.enumerated() {
            guard original >= 0 else { throw POSIXError(.EBADF) }
            let target = Int32(index)
            var source = original
            if source < target {
                source = fcntl(original, F_DUPFD_CLOEXEC, Int32(descriptors.count))
                guard source >= 0 else { throw error(errno) }
                temporary.append(source)
            }
            if source == target {
                try check(posix_spawn_file_actions_addinherit_np(&actions, source))
            } else {
                try check(posix_spawn_file_actions_adddup2(&actions, source, target))
            }
        }

        var pid = pid_t(-1)
        try withStrings([executable] + arguments) { argv in
            try withStrings(environment) { envp in
                try check(posix_spawn(&pid, executable, &actions, &attributes, argv, envp))
            }
        }
        return pid
    }

    static func withStrings<T>(_ strings: [String],
                               perform: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T) throws -> T {
        var array = [UnsafeMutablePointer<CChar>?]()
        array.reserveCapacity(strings.count + 1)
        defer { for pointer in array { free(pointer) } }
        for string in strings {
            guard !string.utf8.contains(0) else { throw POSIXError(.EINVAL) }
            guard let copy = strdup(string) else { throw POSIXError(.ENOMEM) }
            array.append(copy)
        }
        array.append(nil)
        return try array.withUnsafeMutableBufferPointer { try perform($0.baseAddress!) }
    }

    static func error(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    private static func check(_ code: Int32) throws {
        guard code == 0 else { throw error(code) }
    }
}

/// Own all descriptors acquired during a launch attempt. Only the handles
/// explicitly transferred to the parent survive success or failure.
final class LaunchDescriptors {
    private var owned = Set<Int32>()

    deinit { for fd in owned { close(fd) } }

    func take(_ fd: Int32) throws -> Int32 {
        guard fd >= 0 else { throw ProcessSpawn.error(errno) }
        owned.insert(fd)
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) >= 0 else { throw ProcessSpawn.error(errno) }
        return fd
    }

    func release(_ fd: Int32) -> Int32 {
        let removed = owned.remove(fd)
        it_assert(removed != nil)
        return fd
    }

    func transfer(_ fd: Int32, from source: LaunchDescriptors) {
        owned.insert(source.release(fd))
    }

    func adopt(_ first: Int32, _ second: Int32) throws {
        owned.insert(first)
        owned.insert(second)
        for fd in [first, second] {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) >= 0 else { throw ProcessSpawn.error(errno) }
        }
    }

    func socketPair() throws -> (Int32, Int32) {
        try pair { socketpair(AF_UNIX, SOCK_STREAM, 0, $0) }
    }

    func pipe() throws -> (Int32, Int32) {
        try pair { Darwin.pipe($0) }
    }

    private func pair(_ create: (UnsafeMutablePointer<Int32>) -> Int32) throws -> (Int32, Int32) {
        var fds = [Int32](repeating: -1, count: 2)
        guard create(&fds) == 0 else { throw ProcessSpawn.error(errno) }
        try adopt(fds[0], fds[1])
        return (fds[0], fds[1])
    }
}
