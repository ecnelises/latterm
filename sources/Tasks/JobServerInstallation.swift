import CryptoKit
import Darwin
import Foundation
import Synchronization

/// Keep the daemon executable outside the replaceable application bundle.
/// Two builds can have the same size and version but different wire protocols.
@objc final class JobServerInstallation: NSObject {
    private static let prefix = "iTermServer-latterm-"
    private static let cleanupStarted = Synchronization.Atomic(false)

    @objc(installWithProcessProvider:error:)
    static func install(processProvider: @escaping () -> ProcessCollectionProvider) throws -> String {
        let files = FileManager.default
        guard let source = Bundle(for: self).url(forAuxiliaryExecutable: "iTermServer") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "iTermServer"])
        }
        let folders = [files.applicationSupportDirectory(), files.homeDirectoryDotDir()]
            .compactMap { $0 }.filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let result = try install(source: source, folders: folders)
        if !cleanupStarted.exchange(true, ordering: .relaxed) {
            DispatchQueue.global(qos: .utility).async {
                cleanUp(folders: folders, keeping: result.lastPathComponent, activePaths: {
                    let provider = processProvider()
                    return Set(provider.processIDs.compactMap { provider.info(forProcessID: $0)?.executable })
                })
            }
        }
        return result.path
    }

    private static func name(for bytes: Data) -> String {
        prefix + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func install(source: URL, folders: [URL],
                        copy: (URL, URL) throws -> Void = FileManager.default.copyItem) throws -> URL {
        var sourceInfo = stat()
        guard lstat(source.path, &sourceInfo) == 0 else { throw ProcessSpawn.error(errno) }
        guard sourceInfo.st_mode & S_IFMT == S_IFREG, sourceInfo.st_size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let bytes = try Data(contentsOf: source)
        let filename = name(for: bytes)
        var failure: Error = CocoaError(.fileWriteNoPermission)
        for folder in folders {
            let destination = folder.appendingPathComponent(filename, isDirectory: false)
            do {
                try install(source: source, bytes: bytes, at: destination, copy: copy)
                return destination
            } catch {
                failure = error
            }
        }
        throw failure
    }

    /// Refuse links, directories and other users' files even if their names
    /// happen to match. The old executable survives any error before rename.
    private static func inspect(_ url: URL) throws -> stat? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw ProcessSpawn.error(errno)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_nlink == 1 else {
            throw CocoaError(.fileWriteFileExists)
        }
        return info
    }

    private static func install(source: URL, bytes: Data, at destination: URL,
                                copy: (URL, URL) throws -> Void) throws {
        if let existing = try inspect(destination),
           existing.st_mode & 0o7777 == 0o700, existing.st_size == bytes.count,
           try Data(contentsOf: destination) == bytes {
            return
        }

        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".latterm-\(UUID().uuidString).part", isDirectory: false)
        defer { unlink(temporary.path) }
        try copy(source, temporary)
        guard let staged = try inspect(temporary), staged.st_size == bytes.count,
              try Data(contentsOf: temporary) == bytes else { throw CocoaError(.fileReadCorruptFile) }
        guard chmod(temporary.path, 0o700) == 0 else { throw ProcessSpawn.error(errno) }
        // Recheck after the potentially slow copy. Concurrent installers of
        // this payload may only publish the same verified bytes here.
        _ = try inspect(destination)
        guard rename(temporary.path, destination.path) == 0 else { throw ProcessSpawn.error(errno) }
    }

    /// Only remove regular files whose full digest matches our naming
    /// convention. A grace period covers other copies of the app that have
    /// just installed their binary but have not yet launched it.
    static func cleanUp(folders: [URL], keeping current: String, now: Date = Date(),
                        activePaths: () -> Set<String>) {
        let cutoff = now.timeIntervalSince1970 - 24 * 60 * 60
        let candidates = folders.flatMap { directory in
            (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        }.filter { url in
            let name = url.lastPathComponent
            guard name != current, name.hasPrefix(prefix) else { return false }
            let suffix = name.utf8.dropFirst(prefix.utf8.count)
            return suffix.count == 64 && suffix.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard !candidates.isEmpty else { return }
        let active = Set(activePaths().map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
        for file in candidates {
            guard let info = try? inspect(file), info.st_mode & 0o7777 == 0o700,
                  Double(info.st_ctimespec.tv_sec) < cutoff, info.st_size > 0, info.st_size < 64 * 1024 * 1024,
                  !active.contains(file.resolvingSymlinksInPath().path),
                  let bytes = try? Data(contentsOf: file), name(for: bytes) == file.lastPathComponent,
                  let checked = try? inspect(file), checked.st_ino == info.st_ino, checked.st_dev == info.st_dev,
                  checked.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
                  checked.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec else { continue }
            if unlink(file.path) != 0, errno != ENOENT {
                RLog("Could not remove retired job server: \(errno)")
            }
        }
    }
}
