import AppKit

/// Finder's New Latterm Tab Here and New Latterm Window Here services.
@MainActor
@objc(iTermServiceProvider)
final class ServiceProvider: NSObject {
    typealias Launch = (String, PseudoTerminal?) -> PseudoTerminal?
    private let currentTerminal: () -> PseudoTerminal?
    private let launch: Launch

    override convenience init() {
        self.init(currentTerminal: { iTermController.sharedInstance()?.currentTerminal }, launch: Self.launchTab)
    }

    init(currentTerminal: @escaping () -> PseudoTerminal?, launch: @escaping Launch) {
        self.currentTerminal = currentTerminal
        self.launch = launch
        super.init()
    }

    @objc(openTab:userData:error:)
    func openTab(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        var target = currentTerminal()
        if target?.layoutLocked == true { target = nil }
        for directory in Self.directories(from: pasteboard) {
            let opened = launch(directory, target)
            // When there was no usable window, group the rest of the selection in the first new one.
            if target == nil { target = opened }
        }
    }

    @objc(openWindow:userData:error:)
    func openWindow(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        for directory in Self.directories(from: pasteboard) {
            _ = launch(directory, nil)
        }
    }

    static func directories(from pasteboard: NSPasteboard) -> [String] {
        // Prefer Finder's URL representation. Do not reinterpret a web URL's path as a local file.
        let paths: [String]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [:]) as? [URL], !urls.isEmpty {
            paths = urls.compactMap { url in
                guard url.isFileURL else { return nil }
                if let host = url.host, !host.isEmpty, host.lowercased() != "localhost" { return nil }
                return url.path
            }
        } else if let names = pasteboard.propertyList(forType: .init("NSFilenamesPboardType")) as? [String] {
            paths = names
        } else if let path = pasteboard.string(forType: .string) {
            // NSServices also advertises plain text with a FilePath context.
            paths = [(path as NSString).expandingTildeInPath]
        } else {
            return []
        }
        return paths.compactMap { path in
            var isDirectory: ObjCBool = false
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
                return nil
            }
            return isDirectory.boolValue ? path : (path as NSString).deletingLastPathComponent
        }
    }

    static func profile(_ profile: [AnyHashable: Any], in directory: String) -> [AnyHashable: Any] {
        var copy = profile
        copy[KEY_CUSTOM_DIRECTORY] = kProfilePreferenceInitialDirectoryCustomValue
        copy[KEY_WORKING_DIRECTORY] = directory
        return copy
    }

    private static func launchTab(in directory: String, terminal: PseudoTerminal?) -> PseudoTerminal? {
        let launcher = iTermSessionLauncher(profile: nil, windowController: terminal)
        launcher.style = .tab
        // The launcher chooses the host synchronously, before the session itself is ready.
        var host: PseudoTerminal?
        launcher.makeSession = { profile, window, complete in
            host = window
            let bookmark = Self.profile(profile, in: directory)
            window.asyncCreateTab(withProfile: bookmark, withCommand: nil, environment: nil,
                                  tabIndex: nil, didMakeSession: { complete($0) }, completion: nil)
        }
        launcher.launch(completion: nil)
        return host
    }
}
