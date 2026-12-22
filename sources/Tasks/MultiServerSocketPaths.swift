import Darwin
import Foundation

/// Launch, reconnect and orphan discovery must agree on a server's name.
/// Prefer the older per-suite spelling when it already holds a socket.
@objc final class MultiServerSocketPaths: NSObject {
    private let support: URL?
    private let shortDirectory: URL?
    private let legacyPrefix: String?
    private let files = FileManager.default
    private let prefix = "iterm2-daemon-"

    @objc static var current: MultiServerSocketPaths {
        let support = FileManager.default.applicationSupportDirectory().map { URL(fileURLWithPath: $0) }
        return MultiServerSocketPaths(support: support, home: URL(fileURLWithPath: NSHomeDirectory()),
                                      suite: iTermUserDefaults.customSuiteName())
    }

    init(support: URL?, home: URL, suite: String?) {
        self.support = support
        if let suite {
            let isComponent = !suite.isEmpty && !suite.contains("/") && !suite.utf8.contains(0) &&
                suite != "." && suite != ".."
            shortDirectory = isComponent ? home.appendingPathComponent("." + suite, isDirectory: true) : nil
            legacyPrefix = isComponent ? suite + "-daemon-" : nil
        } else {
            shortDirectory = home.appendingPathComponent(".iterm2", isDirectory: true)
            legacyPrefix = nil
        }
    }

    static func fits(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.utf8.contains(0) &&
            path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path)
    }

    private static func isSocket(_ path: String) -> Bool {
        guard Self.fits(path) else { return false }
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK && info.st_uid == geteuid()
    }

    private func isUsableDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR &&
            info.st_uid == geteuid() && files.isWritableFile(atPath: url.path)
    }

    @objc(pathForNumber:allowCreation:)
    func path(for number: Int32, allowCreation: Bool) -> String? {
        guard number > 0 else { return nil }
        let name = "\(number).socket"
        if let legacyPrefix, let legacy = support?.appendingPathComponent(legacyPrefix + name),
           Self.isSocket(legacy.path) {
            return legacy.path
        }
        let standard = support?.appendingPathComponent(prefix + name)
        if let standard, Self.isSocket(standard.path) { return standard.path }
        let short = shortDirectory?.appendingPathComponent(name)
        if let short, Self.isSocket(short.path) { return short.path }
        guard allowCreation else { return nil }
        if let standard, let support, Self.fits(standard.path), isUsableDirectory(support),
           !files.fileExists(atPath: standard.path) {
            return standard.path
        }
        guard let short, let shortDirectory, Self.fits(short.path) else { return nil }
        if !files.fileExists(atPath: shortDirectory.path) {
            // Racing launches may both try to create the same directory.
            try? files.createDirectory(at: shortDirectory, withIntermediateDirectories: false,
                                       attributes: [.posixPermissions: 0o700])
        }
        guard isUsableDirectory(shortDirectory), !files.fileExists(atPath: short.path) else { return nil }
        return short.path
    }

    private func number(in filename: String, prefix: String) -> Int32? {
        let suffix = ".socket"
        guard filename.hasPrefix(prefix), filename.hasSuffix(suffix) else { return nil }
        let digits = filename.dropFirst(prefix.count).dropLast(suffix.count)
        guard let value = Int32(digits), value > 0, String(value) == digits else { return nil }
        return value
    }

    func discover() -> [Int32] {
        var numbers = Set<Int32>()
        func inspect(_ directory: URL?, prefixes: [String]) {
            guard let directory,
                  let names = try? files.contentsOfDirectory(atPath: directory.path) else { return }
            for name in names {
                for spelling in prefixes {
                    guard let id = number(in: name, prefix: spelling) else { continue }
                    if Self.isSocket(directory.appendingPathComponent(name).path) { numbers.insert(id) }
                    break
                }
            }
        }
        inspect(support, prefixes: [prefix, legacyPrefix].compactMap { $0 })
        inspect(shortDirectory, prefixes: [""])
        return numbers.sorted()
    }

    @objc(dedicatedSocketsInDirectory:prefix:)
    static func dedicatedSockets(in directory: String, prefix: String) -> [String] {
        guard !prefix.isEmpty,
              let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        return names.compactMap { name -> String? in
            guard name.hasPrefix(prefix) else { return nil }
            let digits = name.dropFirst(prefix.count)
            guard let pid = pid_t(digits), pid > 0, String(pid) == digits else { return nil }
            let path = root.appendingPathComponent(name).path
            return isSocket(path) ? path : nil
        }.sorted()
    }

    @objc var socketNumbers: [NSNumber] {
        discover().map(NSNumber.init(value:))
    }
}
