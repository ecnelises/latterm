import AppKit
import CoreFoundation
import Darwin

@objc(ApplicationMover)
final class ApplicationMover: NSObject {
    static let alertSuppressKey = "moveToApplicationsFolderAlertSuppress"
    static let translocationFixBootKey = "NoSyncLastTranslocationFixBootTime"

    enum AlertResponse {
        case move
        case doNotMove(suppress: Bool)
    }

    struct Environment {
        var bundlePath: () -> String = { Bundle.main.bundlePath }
        var userDefaults: () -> UserDefaults = { iTermUserDefaults.userDefaults() }
        var applicationDirectories: () -> [String] = {
            NSSearchPathForDirectoriesInDomains(.applicationDirectory, .allDomainsMask, true)
        }
        var downloadDirectories: () -> [String] = {
            NSSearchPathForDirectoriesInDomains(.downloadsDirectory, .allDomainsMask, true)
        }
        var userApplicationsDirectory: () -> String? = {
            NSSearchPathForDirectoriesInDomains(.applicationDirectory, .userDomainMask, true).first
        }
        var localApplicationsDirectory: () -> String? = {
            NSSearchPathForDirectoriesInDomains(.applicationDirectory, .localDomainMask, true).last
        }
        var fileExists: (String) -> (exists: Bool, isDirectory: Bool) = { path in
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            return (exists, isDir.boolValue)
        }
        var isWritable: (String) -> Bool = { path in
            FileManager.default.isWritableFile(atPath: path)
        }
        var directoryContents: (String) -> [String] = { path in
            (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        }
        var createDirectory: (String) throws -> Void = { path in
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        var resolveTranslocatedPath: (String) -> String? = ApplicationMover.defaultResolveTranslocatedPath
        var clearQuarantine: (String) -> Bool = ApplicationMover.defaultClearQuarantine
        var bootTimeSeconds: () -> Int = ApplicationMover.defaultBootTimeSeconds
        var synchronizeDefaults: () -> Void = {
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        }
        var containingDiskImageDevice: (String) -> String? = ApplicationMover.defaultContainingDiskImageDevice
        var isApplicationRunning: (String) -> Bool = ApplicationMover.defaultIsApplicationRunning
        var openApplication: (String) -> Void = ApplicationMover.defaultOpenApplication
        var trashItem: (String) throws -> Void = { path in
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
        }
        var copyItem: (String, String) throws -> Void = { src, dst in
            try FileManager.default.copyItem(atPath: src, toPath: dst)
        }
        var removeItem: (String) throws -> Void = { path in
            try FileManager.default.removeItem(atPath: path)
        }
        var relaunch: (String, String?) -> Void = ApplicationMover.defaultRelaunch
        var terminate: (Int32) -> Void = { code in exit(code) }
        var showConfirmAlert: (_ isUserDirectory: Bool, _ isInDownloads: Bool) -> AlertResponse =
            ApplicationMover.defaultShowConfirmAlert
        var showFailureAlert: () -> Void = ApplicationMover.defaultShowFailureAlert
    }

    @objc static func moveToApplicationsFolderIfNecessary() {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                moveToApplicationsFolderIfNecessary()
            }
            return
        }
        moveToApplicationsFolderIfNecessary(environment: Environment())
    }

    static func moveToApplicationsFolderIfNecessary(environment env: Environment) {
        var bundlePath = env.bundlePath()

        if let originalPath = validatedUntranslocatedPath(for: bundlePath, environment: env) {
            let bootTime = env.bootTimeSeconds()
            let defaults = env.userDefaults()
            let alreadyAttempted = bootTime != 0 &&
                (defaults.object(forKey: translocationFixBootKey) as? NSNumber)?.intValue == bootTime

            if isInApplicationsFolder(originalPath, environment: env),
               !isNestedApplication(originalPath),
               env.isWritable(originalPath),
               !alreadyAttempted,
               env.clearQuarantine(originalPath) {
                if bootTime != 0 {
                    defaults.set(bootTime, forKey: translocationFixBootKey)
                    env.synchronizeDefaults()
                }
                RLog("INFO -- Running translocated from an Applications folder; relaunching in place to disable translocation")
                env.relaunch(originalPath, nil)
                env.terminate(0)
                return
            }
            bundlePath = originalPath
        }

        let defaults = env.userDefaults()
        if defaults.bool(forKey: alertSuppressKey) {
            return
        }

        let nested = isNestedApplication(bundlePath)
        if isInApplicationsFolder(bundlePath, environment: env) && !nested {
            return
        }

        let diskImageDevice = env.containingDiskImageDevice(bundlePath)
        let preferred = preferredInstallLocation(environment: env)
        let bundleName = (bundlePath as NSString).lastPathComponent
        let destinationPath = (preferred.path as NSString).appendingPathComponent(bundleName)

        let inDownloads = isInDownloadsFolder(bundlePath, environment: env)
        let response = env.showConfirmAlert(preferred.isUserDirectory, inDownloads)
        switch response {
        case .doNotMove(let suppress):
            if suppress {
                defaults.set(true, forKey: alertSuppressKey)
            }
            return
        case .move:
            break
        }

        if preferred.isUserDirectory && !env.fileExists(preferred.path).exists {
            do {
                try env.createDirectory(preferred.path)
            } catch {
                NSLog("ERROR -- Could not create Applications directory %@: %@", preferred.path, error.localizedDescription)
                env.showFailureAlert()
                return
            }
        }

        if env.fileExists(destinationPath).exists {
            if env.isApplicationRunning(destinationPath) {
                NSLog("INFO -- Switching to an already running version")
                env.openApplication(destinationPath)
                env.terminate(0)
                return
            }
            do {
                try env.trashItem(destinationPath)
            } catch {
                NSLog("ERROR -- Could not trash existing app at %@: %@", destinationPath, error.localizedDescription)
                env.showFailureAlert()
                return
            }
        }

        do {
            try env.copyItem(bundlePath, destinationPath)
        } catch {
            NSLog("ERROR -- Could not copy %@ to %@: %@", bundlePath, destinationPath, error.localizedDescription)
            env.showFailureAlert()
            return
        }

        if !nested && diskImageDevice == nil {
            do {
                try env.removeItem(bundlePath)
            } catch {
                try? env.trashItem(bundlePath)
            }
        }

        env.relaunch(destinationPath, nested ? nil : diskImageDevice)
        env.terminate(0)
    }

    static func validatedUntranslocatedPath(for bundlePath: String, environment env: Environment) -> String? {
        guard bundlePath.contains("/AppTranslocation/"),
              let originalPath = env.resolveTranslocatedPath(bundlePath),
              !originalPath.isEmpty,
              originalPath != bundlePath,
              (originalPath as NSString).lastPathComponent == (bundlePath as NSString).lastPathComponent else {
            return nil
        }
        let status = env.fileExists(originalPath)
        guard status.exists && status.isDirectory else {
            return nil
        }
        return originalPath
    }

    static func preferredInstallLocation(environment env: Environment) -> (path: String, isUserDirectory: Bool) {
        if let userApps = env.userApplicationsDirectory() {
            let status = env.fileExists(userApps)
            if status.exists && status.isDirectory {
                let hasApp = env.directoryContents(userApps).contains { ($0 as NSString).pathExtension == "app" }
                if hasApp {
                    return ((userApps as NSString).resolvingSymlinksInPath, true)
                }
            }
        }

        if let localApps = env.localApplicationsDirectory(), env.isWritable(localApps) {
            return ((localApps as NSString).resolvingSymlinksInPath, false)
        }

        if let userApps = env.userApplicationsDirectory() {
            return ((userApps as NSString).resolvingSymlinksInPath, true)
        }

        let fallback = env.localApplicationsDirectory() ?? "/Applications"
        return ((fallback as NSString).resolvingSymlinksInPath, false)
    }

    static func isInApplicationsFolder(_ path: String, environment env: Environment) -> Bool {
        for dir in env.applicationDirectories() where path.hasPrefix(dir) {
            return true
        }
        return (path as NSString).pathComponents.contains("Applications")
    }

    static func isInDownloadsFolder(_ path: String, environment env: Environment) -> Bool {
        for dir in env.downloadDirectories() where path.hasPrefix(dir) {
            return true
        }
        return false
    }

    static func isNestedApplication(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        return (parent as NSString).pathComponents.contains { ($0 as NSString).pathExtension == "app" }
    }

    static func shellQuoted(_ string: String) -> String {
        return "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func defaultResolveTranslocatedPath(_ path: String) -> String? {
        typealias Fn = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        // RTLD_DEFAULT is (void *)-2 on Darwin.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecTranslocateCreateOriginalPathForURL") else {
            return nil
        }
        let resolve = unsafeBitCast(symbol, to: Fn.self)
        guard let originalURL = resolve(URL(fileURLWithPath: path) as CFURL, nil)?.takeRetainedValue() else {
            return nil
        }
        return (originalURL as URL).path
    }

    private static func defaultClearQuarantine(_ path: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-d", "-r", "com.apple.quarantine", path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            RLog("ERROR -- Could not run xattr to clear quarantine: \(error)")
            return false
        }
        let size = getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW)
        return size < 0 && errno == ENOATTR
    }

    private static func defaultBootTimeSeconds() -> Int {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        let result = mib.withUnsafeMutableBufferPointer { buffer in
            sysctl(buffer.baseAddress, UInt32(buffer.count), &bootTime, &size, nil, 0)
        }
        return result == 0 ? bootTime.tv_sec : 0
    }

    private static func defaultContainingDiskImageDevice(_ path: String) -> String? {
        let containingPath = (path as NSString).deletingLastPathComponent
        var fs = statfs()
        guard statfs(containingPath, &fs) == 0, (fs.f_flags & UInt32(MNT_ROOTFS)) == 0 else {
            return nil
        }
        let device = withUnsafeBytes(of: &fs.f_mntfromname) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["info", "-plist"]
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let images = info["images"] as? [[String: Any]] else {
            return nil
        }
        for image in images {
            guard let entities = image["system-entities"] as? [[String: Any]] else { continue }
            for entity in entities {
                if let devEntry = entity["dev-entry"] as? String, devEntry == device {
                    return device
                }
            }
        }
        return nil
    }

    private static func defaultIsApplicationRunning(_ bundlePath: String) -> Bool {
        let standardized = (bundlePath as NSString).standardizingPath
        return NSWorkspace.shared.runningApplications.contains { app in
            guard let path = app.bundleURL?.path else { return false }
            return (path as NSString).standardizingPath == standardized
        }
    }

    private static func defaultOpenApplication(_ bundlePath: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = [bundlePath]
        try? process.run()
        process.waitUntilExit()
    }

    private static func defaultRelaunch(_ destinationPath: String, diskImageDevice: String?) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let quotedDestination = shellQuoted(destinationPath)
        var script = "(while /bin/kill -0 \(pid) >/dev/null 2>&1; do /bin/sleep 0.1; done; /usr/bin/xattr -d -r com.apple.quarantine \(quotedDestination); /usr/bin/open \(quotedDestination)) &"
        if let diskImageDevice {
            script += " (/bin/sleep 5 && /usr/bin/hdiutil detach \(shellQuoted(diskImageDevice))) &"
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        try? process.run()
    }

    private static func defaultShowConfirmAlert(isUserDirectory: Bool, isInDownloads: Bool) -> AlertResponse {
        let alert = NSAlert()
        alert.messageText = isUserDirectory
            ? NSLocalizedString("Move to Applications folder in your Home folder?", comment: "Application mover")
            : NSLocalizedString("Move to Applications folder?", comment: "Application mover")
        var info = NSLocalizedString("I can move myself to the Applications folder if you’d like.", comment: "Application mover")
        if isInDownloads {
            info += " " + NSLocalizedString("This will allow auto-update to function.", comment: "Application mover")
        }
        alert.informativeText = info
        alert.addButton(withTitle: NSLocalizedString("Move to Applications Folder", comment: "Application mover"))
        let cancelButton = alert.addButton(withTitle: NSLocalizedString("Do Not Move", comment: "Application mover"))
        cancelButton.keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        if let cell = alert.suppressionButton?.cell {
            cell.controlSize = .small
            cell.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        }
        if !NSApp.isActive {
            NSApp.activate()
        }
        if alert.runModal() == .alertFirstButtonReturn {
            return .move
        }
        return .doNotMove(suppress: alert.suppressionButton?.state == .on)
    }

    private static func defaultShowFailureAlert() {
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Could not move to Applications folder", comment: "Application mover")
        alert.runModal()
    }
}
