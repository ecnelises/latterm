import AppKit

@MainActor
@objc(TerminalTextSaver)
final class TerminalTextSaver: NSObject {
    @objc(saveContentsOfTerminal:)
    static func saveContents(of terminal: PseudoTerminal) {
        let now = Date()
        let date = formatted(now, template: "yyyyMMMd")
        let time = formatted(now, template: "hh.mm.ss")
        let filename = "Latterm Session \(date) at \(time).txt"
        SavePanel.showContents(filename: filename, window: terminal.window) { [weak terminal] item, timestamps in
            guard let view = terminal?.currentSession()?.textview else { return }
            let rich = item.pathExtension == "rtf"
            let content = view.content(withAttributes: rich, timestamps: timestamps)
            Task {
                do {
                    guard let data = try encoded(content, rich: rich) else { return }
                    try await data.writeTo(saveItem: item)
                    if !rich { item.revealInFinderIfLocal() }
                } catch {
                    DLog("Could not save terminal contents: \(error)")
                    NSSound.beep()
                }
            }
        }
    }

    static func encoded(_ content: Any?, rich: Bool) throws -> Data? {
        if rich {
            guard let text = content as? NSAttributedString else { return nil }
            return try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        }
        return (content as? String)?.lossyData
    }

    @objc(saveDocumentInWindow:dataProvider:)
    static func saveDocument(window: NSWindow?, dataProvider: @escaping (Bool) -> Data?) {
        let panel = iTermModernSavePanel()
        panel.preferredSSHIdentity = .localhost
        let defaults = iTermUserDefaults.userDefaults()
        let button = NSButton(checkboxWithTitle: "Include timestamps", target: nil, action: nil)
        button.state = defaults.bool(forKey: SavePanel.timestampsKey) ? .on : .off
        button.sizeToFit()
        panel.accessoryView = button
        if let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            NSSavePanel.setDirectoryURL(directory, onceForID: "saveDocumentAs:", savePanel: panel)
        }
        let now = formatted(Date(), template: "yyyy-MM-dd hh-mm-ss").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "Log at \(now).txt"
        panel.beginWithFallback(window: window) { response, item in
            guard response == .OK, let item else { return }
            let timestamps = button.state == .on
            defaults.set(timestamps, forKey: SavePanel.timestampsKey)
            guard let data = dataProvider(timestamps) else { return }
            Task {
                do {
                    try await data.writeTo(saveItem: item)
                } catch {
                    DLog("Could not save terminal document: \(error)")
                    NSSound.beep()
                }
            }
        }
    }

    private static func formatted(_ date: Date, template: String) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
