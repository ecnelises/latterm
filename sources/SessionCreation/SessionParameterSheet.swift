import AppKit

/// Return and Cancel must distinguish an explicitly empty argument from
/// a dismissed prompt, including when the parent closes mid-launch.
@MainActor
final class SessionParameterSheet: NSObject, NSWindowDelegate {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 347, height: 116),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let value = NSTextField(frame: NSRect(x: 20, y: 49, width: 307, height: 22))
    let name: NSTextField

    init(key: String) {
        let label = key.replacingOccurrences(of: "$$", with: "")
            .replacingOccurrences(of: "_", with: " ").lowercased()
        let title = label.prefix(1).uppercased() + label.dropFirst()
        name = NSTextField(labelWithString: "“\(title)”:")
        super.init()
        panel.title = "Session Parameter"
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 213, height: 107)
        panel.delegate = self
        let prompt = NSTextField(labelWithString: "Enter the value for ")
        prompt.frame = NSRect(x: 18, y: 79, width: 118, height: 17)
        name.frame = NSRect(x: 133, y: 79, width: 196, height: 17)
        name.lineBreakMode = .byTruncatingTail
        // AppKit can suspend the default button's key equivalent while
        // the field editor is active. Return still confirms the field.
        value.target = self
        value.action = #selector(accept)
        value.isEditable = true
        value.isSelectable = true
        value.isBezeled = true
        value.bezelStyle = .squareBezel
        value.drawsBackground = true
        value.focusRingType = .none
        value.lineBreakMode = .byClipping
        value.cell?.isScrollable = true
        for field in [prompt, name, value] {
            field.font = .systemFont(ofSize: NSFont.systemFontSize)
            panel.contentView?.addSubview(field)
        }
        func button(_ title: String, _ key: String, _ x: CGFloat, action: Selector) {
            let button = NSButton(title: title, target: self, action: action)
            button.frame = NSRect(x: x, y: 13, width: 83, height: 32)
            button.keyEquivalent = key
            panel.contentView?.addSubview(button)
        }
        button("Cancel", "\u{1b}", 149, action: #selector(cancel))
        button("OK", "\r", 244, action: #selector(accept))
        panel.initialFirstResponder = value
    }

    func run(in parent: NSWindow?) -> String? {
        parent?.beginSheet(panel)
        defer {
            if let parent, panel.sheetParent === parent { parent.endSheet(panel) }
            panel.orderOut(nil)
        }
        let response = iTermRunModalForWindowAbortingIfParentCloses(panel, parent)
        return response == .OK ? value.stringValue : nil
    }

    @objc private func accept() { NSApp.stopModal(withCode: .OK) }
    @objc private func cancel() { NSApp.stopModal(withCode: .cancel) }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancel()
        return false
    }
}
