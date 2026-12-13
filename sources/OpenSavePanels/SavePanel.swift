import AppKit
import UniformTypeIdentifiers

@MainActor
@objc(iTermSavePanel)
final class SavePanel: NSObject, iTermModernSavePanelDelegate {
    enum Purpose {
        case export(String)
        case contents
        case log
    }

    private static let loggingKey = "NoSyncLoggingStyle"
    static let timestampsKey = "NoSyncSaveWithTimestamps"
    private let settingsKey: String
    private let purpose: Purpose
    private let defaults: UserDefaults
    private let popup = NSPopUpButton()
    private let timestamps = NSButton(checkboxWithTitle: "Include timestamps", target: nil, action: nil)
    private var logFilename: String?

    init(_ purpose: Purpose, identifier: String, defaults: UserDefaults = iTermUserDefaults.userDefaults()) {
        self.purpose = purpose
        settingsKey = "NoSyncSavePanelSavedSettings_" + identifier
        self.defaults = defaults
        super.init()
    }

    @objc(showExportWithIdentifier:filename:extension:window:completion:)
    static func showExport(identifier: String, filename: String, extension ext: String, window: NSWindow?,
                           completion: @escaping (iTermModernSavePanel?) -> Void) {
        SavePanel(.export(ext), identifier: identifier).present(filename: filename, window: window) { panel, _ in
            completion(panel)
        }
    }

    @objc(showLogInWindow:completion:)
    static func showLog(window: NSWindow?, completion: @escaping (String, Bool, iTermLoggingStyle) -> Void) {
        let delegate = SavePanel(.log, identifier: "StartSessionLog")
        delegate.present(filename: "", window: window) { panel, append in
            if let item = panel?.item {
                completion(item.filename, append, delegate.loggingStyle)
            }
        }
    }

    static func showContents(filename: String, window: NSWindow?, completion: @escaping (iTermSavePanelItem, Bool) -> Void) {
        let delegate = SavePanel(.contents, identifier: "SaveContents")
        delegate.present(filename: filename, window: window) { panel, _ in
            if let item = panel?.item {
                completion(item, delegate.timestamps.state == .on)
            }
        }
    }

    private func present(filename: String, window: NSWindow?, directory: String? = nil,
                         completion: @escaping (iTermModernSavePanel?, Bool) -> Void) {
        let panel = makePanel(filename: filename)
        if let directory { panel.setDirectoryURL(URL(fileURLWithPath: directory)) }
        panel.beginWithFallback(window: window) { [self, weak panel, weak window] response, item in
            guard response == .OK, let panel, let item else {
                completion(nil, false)
                return
            }
            Task { @MainActor in
                switch await self.resolve(item, confirm: Self.confirmExistingLog) {
                case .cancel:
                    completion(nil, false)
                case .retry:
                    // A new picker avoids reusing the temporary UUID or a stale result.
                    self.present(filename: item.filename.lastPathComponent, window: window,
                                 directory: item.directory, completion: completion)
                case .accept(let append):
                    self.defaults.set(["Initial Directory": item.directory], forKey: self.settingsKey)
                    if case .log = self.purpose {
                        self.defaults.set(self.popup.selectedTag(), forKey: Self.loggingKey)
                    }
                    completion(panel, append)
                }
            }
        }
    }

    func makePanel(filename: String) -> iTermModernSavePanel {
        let panel = iTermModernSavePanel()
        let directory = defaults.dictionary(forKey: settingsKey)?["Initial Directory"] as? String ?? NSHomeDirectory()
        panel.setDirectoryURL(URL(fileURLWithPath: directory))
        panel.nameFieldStringValue = filename
        panel.preferredSSHIdentity = .localhost
        panel.delegate = self
        switch purpose {
        case .export(let ext):
            if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        case .contents:
            panel.allowedContentTypes = [.plainText, .rtf]
            panel.accessoryView = contentOptions()
        case .log:
            logFilename = nil
            panel.requireLocalhost = true
            panel.accessoryView = loggingOptions()
        }
        return panel
    }

    private func contentOptions() -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 306, height: 79))
        let label = NSTextField(labelWithString: "File Format:")
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: 12, y: 16))
        view.addSubview(label)
        popup.removeAllItems()
        for type in [UTType.plainText, .rtf] {
            popup.addItem(withTitle: type.localizedDescription ?? type.identifier)
        }
        let left = label.frame.maxX + 8
        popup.frame = NSRect(x: left, y: 12, width: view.bounds.width - left - 12, height: 25)
        view.addSubview(popup)
        timestamps.state = defaults.bool(forKey: Self.timestampsKey) ? .on : .off
        timestamps.target = self
        timestamps.action = #selector(toggleTimestamps)
        timestamps.sizeToFit()
        timestamps.setFrameOrigin(NSPoint(x: left, y: 49))
        view.addSubview(timestamps)
        return view
    }

    @objc private func toggleTimestamps() {
        defaults.set(timestamps.state == .on, forKey: Self.timestampsKey)
    }

    private var loggingStyle: iTermLoggingStyle {
        iTermLoggingStyle(rawValue: UInt(clamping: popup.selectedTag())) ?? .raw
    }

    private func loggingOptions() -> NSView {
        if popup.numberOfItems == 0 {
            let styles: [(String, iTermLoggingStyle)] = [
                ("Raw data", .raw), ("Plain text", .plainText), ("HTML", .HTML), ("ASCIInema", .asciicast)
            ]
            for (title, style) in styles {
                popup.addItem(withTitle: title)
                popup.lastItem?.tag = Int(style.rawValue)
            }
            popup.selectItem(withTag: defaults.integer(forKey: Self.loggingKey))
        }
        popup.sizeToFit()
        popup.setFrameOrigin(NSPoint(x: 0, y: 6))
        let view = NSView(frame: popup.frame.insetBy(dx: 0, dy: -6))
        view.addSubview(popup)
        return view
    }

    enum Decision: Equatable {
        case accept(append: Bool)
        case retry
        case cancel
    }

    func resolve(_ item: iTermSavePanelItem, confirm: (iTermSavePanelItem) -> Decision) async -> Decision {
        switch purpose {
        case .log:
            guard item.host.isLocalhost, let logFilename, !logFilename.isEmpty else { return .cancel }
            item.setLastPathComponent(logFilename)
            let path = item.filename
            let exists = await Task.detached {
                FileManager.default.fileExists(atPath: path)
            }.value
            if exists { return confirm(item) }
        case .contents:
            guard item.pathExtension == selectedExtension else { return .cancel }
        case .export(let ext):
            guard item.pathExtension == ext else { return .cancel }
        }
        return .accept(append: false)
    }

    private static func confirmExistingLog(_ item: iTermSavePanelItem) -> Decision {
        let location: String
        if item.directory == NSHomeDirectory() {
            location = " in your home directory"
        } else if item.directory == FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path {
            location = " on the Desktop"
        } else {
            location = ""
        }
        let title = "A file or folder with the same name already exists\(location). Replacing it will overwrite its current contents."
        let heading = "“\(item.filename.lastPathComponent)” already exists. Do you want to replace it or append to it?"
        switch iTermWarning.show(withTitle: title, actions: ["Cancel", "Replace", "Append"], accessory: nil,
                                 identifier: nil, silenceable: .kiTermWarningTypePersistent, heading: heading, window: nil) {
        case .kiTermWarningSelection1: return .accept(append: false)
        case .kiTermWarningSelection2: return .accept(append: true)
        default: return .retry
        }
    }

    private var selectedExtension: String { popup.indexOfSelectedItem == 1 ? "rtf" : "txt" }

    func panel(_ sender: iTermModernSavePanel, userEnteredFilename filename: String, confirmed: Bool) -> String? {
        guard confirmed else { return filename }
        switch purpose {
        case .log:
            // Suppress AppKit’s replace-only prompt in favor of the three-way choice.
            logFilename = filename.replacingOccurrences(of: "/", with: ":")
            return UUID().uuidString
        case .export(let ext):
            return filename.pathExtension == ext ? filename : filename + "." + ext
        case .contents:
            // Resolve the final name before the picker checks for a collision.
            let ext = selectedExtension
            let proposed = filename.pathExtension
            if proposed.isEmpty { return filename + "." + ext }
            if proposed == ext { return filename }
            let title = "You can choose to use both, so that your file name ends in “.\(proposed).\(ext)”."
            let heading = "You cannot save this document with extension “.\(proposed)” at the end of the name. The required extension is “.\(ext)”."
            switch iTermWarning.show(withTitle: title, actions: ["Use .\(ext)", "Cancel", "Use both"], accessory: nil,
                                     identifier: nil, silenceable: .kiTermWarningTypePersistent, heading: heading, window: nil) {
            case .kiTermWarningSelection0: return (filename as NSString).deletingPathExtension + "." + ext
            case .kiTermWarningSelection2: return filename + "." + ext
            default: return nil
            }
        }
    }

    func panel(_ sender: iTermModernSavePanel, shouldEnable item: iTermSavePanelItem) -> Bool { true }
    func panel(_ sender: iTermModernSavePanel, didChangeToDirectory: iTermSavePanelItem?) {}
    func panel(_ sender: iTermModernSavePanel, validate item: iTermSavePanelItem) throws {}
}
