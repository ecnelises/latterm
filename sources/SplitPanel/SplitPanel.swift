import AppKit

@MainActor
final class SplitPanel: NSWindowController, @MainActor ProfileListViewDelegate {
    private let profiles: ProfileListView
    private let split = NSButton(title: "Split", target: nil, action: nil)
    private(set) var selectedGUID: String?

    init?(vertical: Bool, model: ProfileModel) {
        guard let list = ProfileListView(frame: NSRect(x: 12, y: 57, width: 440, height: 282),
                                         model: model, font: nil) else { return nil }
        profiles = list
        let panel = iTermFocusablePanel(contentRect: NSRect(x: 0, y: 0, width: 464, height: 378),
                                        styleMask: [.titled, .closable, .resizable, .utilityWindow, .docModalWindow],
                                        backing: .buffered, defer: false)
        super.init(window: panel)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.titlebarAppearsTransparent = true
        panel.autorecalculatesKeyViewLoop = false
        guard let content = panel.contentView else { return nil }

        let label = NSTextField(labelWithString: vertical
                                ? "Split current pane vertically with profile:"
                                : "Split current pane horizontally with profile:")
        label.frame = NSRect(x: 9, y: 347, width: 446, height: 17)
        label.autoresizingMask = [.width, .minYMargin]
        content.addSubview(label)
        profiles.autoresizingMask = [.width, .height]
        profiles.delegate = self
        content.addSubview(profiles)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelSplit))
        cancel.keyEquivalent = "\u{1b}"
        split.target = self
        split.action = #selector(acceptSplit)
        split.keyEquivalent = "\r"
        split.isEnabled = profiles.selectedGuid != nil
        for (index, button) in [cancel, split].enumerated() {
            button.frame = NSRect(x: 246 + 108 * index, y: 12, width: 96, height: 32)
            button.autoresizingMask = [.minXMargin, .maxYMargin]
            content.addSubview(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    func run(on parent: NSWindow) -> String? {
        guard let panel = window else { return nil }
        selectedGUID = nil
        parent.beginSheet(panel) { [weak panel] _ in
            // The parent may already have closed and a new modal may now be running.
            if let panel, NSApp.modalWindow === panel { NSApp.stopModal() }
        }
        let response = iTermRunModalForWindowAbortingIfParentCloses(panel, parent)
        if panel.sheetParent === parent { parent.endSheet(panel) }
        panel.orderOut(nil)
        close()
        return response == .abort ? nil : selectedGUID
    }

    @objc private func cancelSplit() {
        selectedGUID = nil
        if NSApp.modalWindow === window { NSApp.stopModal() }
    }

    @objc private func acceptSplit() {
        guard let guid = profiles.selectedGuid else { return }
        selectedGUID = guid
        if NSApp.modalWindow === window { NSApp.stopModal() }
    }

    func profileTableSelectionDidChange(_ profileTable: Any!) {
        split.isEnabled = profiles.selectedGuid != nil
    }

    func profileTableRowSelected(_ profileTable: Any!) {
        acceptSplit()
    }
}

extension PseudoTerminal {
    @IBAction func openSplitHorizontallySheet(_ sender: Any?) { chooseSplitProfile(vertical: false) }
    @IBAction func openSplitVerticallySheet(_ sender: Any?) { chooseSplitProfile(vertical: true) }
    @IBAction func splitHorizontally(_ sender: Any?) { splitCurrentPane(vertical: false) }
    @IBAction func splitVertically(_ sender: Any?) { splitCurrentPane(vertical: true) }

    private func chooseSplitProfile(vertical: Bool) {
        guard let window, let model = ProfileModel.sharedInstance(),
              let guid = SplitPanel(vertical: vertical, model: model)?.run(on: window),
              let profile = model.bookmark(withGuid: guid), let target = currentSession() else { return }
        asyncSplitVertically(vertical, before: false, profile: profile,
                             targetSession: target, completion: nil, ready: nil)
    }

    private func splitCurrentPane(vertical: Bool) {
        guard let target = currentTab()?.activeSession,
              let profile = currentSession()?.profileForSplit() ?? ProfileModel.sharedInstance()?.defaultBookmark() else { return }
        asyncSplitVertically(vertical, before: false, profile: profile,
                             targetSession: target, completion: nil, ready: nil)
    }
}
