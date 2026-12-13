import AppKit

/// The profile picker owns its controls. The controller handles launching and editing profiles.
@objc(iTermProfilesPanel)
final class ProfilesPanel: NSPanel {
    private typealias Controller = iTermProfilesWindowController
    private static let tagsKey = "Tags Open"
    private static let closeKey = "Close After Opening"

    @objc let profiles: ProfileListView
    private let tags = NSButton()
    private let closeAfter = NSButton(checkboxWithTitle: NSLocalizedString("Close this window after opening a profile.",
                                                                         comment: "Profiles window"),
                                      target: nil, action: nil)
    private let edit = NSButton()
    private let group = NSButton()
    private let horizontal = NSButton()
    private let vertical = NSButton()
    private let newTab = NSButton()
    private let newWindow = NSButton()
    private let newWindowIcon = NSImage(systemSymbolName: SFSymbol.rectangleBadgePlus.rawValue,
                                        accessibilityDescription: NSLocalizedString("Open in new window",
                                                                                    comment: "Split profiles"))

    @objc var closeAfterOpening: Bool {
        get { closeAfter.state == .on }
        set { closeAfter.state = newValue ? .on : .off }
    }

    @objc init?(controller: iTermProfilesWindowController) {
        let size = NSSize(width: 810, height: 360)
        guard let model = ProfileModel.sharedInstance(),
              let list = ProfileListView(frame: NSRect(x: 20, y: 86, width: size.width - 40, height: size.height - 106),
                                         model: model, font: nil) else { return nil }
        profiles = list
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
                   backing: .buffered, defer: false)
        guard let contentView else { return nil }
        title = NSLocalizedString("Profiles", comment: "Profiles window")
        isReleasedWhenClosed = false
        autorecalculatesKeyViewLoop = false
        contentMinSize = size
        list.autoresizingMask = [.width, .height]
        list.allowMultipleSelections()
        list.multiColumns()
        contentView.addSubview(list)

        func button(_ button: NSButton, _ title: String, _ action: Selector, _ frame: NSRect, left: Bool = false) {
            button.title = title
            button.bezelStyle = .rounded
            button.target = controller
            button.action = action
            button.frame = frame
            button.autoresizingMask = [left ? .maxXMargin : .minXMargin, .maxYMargin]
            contentView.addSubview(button)
        }

        button(tags, NSLocalizedString("Tags ›", comment: "Show profile tags"), #selector(Controller.toggleTags(_:)),
               NSRect(x: 16, y: 50, width: 72, height: 32), left: true)
        closeAfter.target = controller
        closeAfter.action = #selector(Controller.closeAfterOpeningChanged(_:))
        closeAfter.sizeToFit()
        closeAfter.setFrameOrigin(NSPoint(x: 96, y: 66 - closeAfter.frame.height / 2))
        closeAfter.autoresizingMask = [.maxXMargin, .maxYMargin]
        contentView.addSubview(closeAfter)
        button(edit, NSLocalizedString("Edit Profiles…", comment: "Profiles window"), #selector(Controller.editBookmarks(_:)),
               NSRect(x: 629, y: 50, width: 167, height: 32))

        button(group, NSLocalizedString("New Tabs in New Window", comment: "Profiles window"),
               #selector(Controller.newTabsInNewWindow(_:)), NSRect(x: 14, y: 12, width: 200, height: 32), left: true)
        button(horizontal, NSLocalizedString("Split Horizontally", comment: "Profiles window"),
               #selector(Controller.openBookmarkInHorizontalPane(_:)), NSRect(x: 220, y: 12, width: 173, height: 32))
        button(vertical, NSLocalizedString("Split Vertically", comment: "Profiles window"),
               #selector(Controller.openBookmarkInVerticalPane(_:)), NSRect(x: 399, y: 12, width: 157, height: 32))
        button(newTab, NSLocalizedString("New Tab", comment: "Profiles window"), #selector(Controller.openBookmarkInTab(_:)),
               NSRect(x: 568, y: 12, width: 96, height: 32))
        button(newWindow, NSLocalizedString("New Window", comment: "Profiles window"),
               #selector(Controller.openBookmarkInWindow(_:)), NSRect(x: 670, y: 12, width: 126, height: 32))

        horizontal.imagePosition = .imageLeft
        vertical.imagePosition = .imageLeft
        horizontal.keyEquivalent = "D"
        vertical.keyEquivalent = "d"
        horizontal.keyEquivalentModifierMask = .command
        vertical.keyEquivalentModifierMask = .command
        newTab.keyEquivalent = "\r"
        newTab.keyEquivalentModifierMask = []
        newWindow.keyEquivalent = "\r"
        let order: [NSView] = [list, closeAfter, edit, group, horizontal, vertical, newTab, newWindow, list]
        for (view, next) in zip(order, order.dropFirst()) { view.nextKeyView = next }
        initialFirstResponder = list
        updateSelection(count: 0, allowsTabs: false, hasTerminal: false)
        center()
        setFrameAutosaveName("ProfilesPanel")
    }

    required init?(coder: NSCoder) { nil }

    @objc func updateSelection(count: Int, allowsTabs: Bool, hasTerminal: Bool) {
        let canSplit = count > 1 || (count == 1 && hasTerminal)
        horizontal.isEnabled = canSplit
        vertical.isEnabled = canSplit
        newTab.isEnabled = count > 0 && allowsTabs
        group.isEnabled = count > 1 && allowsTabs
        newWindow.isEnabled = count > 0
        newWindow.title = count > 1 ? NSLocalizedString("New Windows", comment: "Profiles window")
                                    : NSLocalizedString("New Window", comment: "Profiles window")
        newWindow.keyEquivalentModifierMask = newWindow.isEnabled && !newTab.isEnabled ? [] : .shift
    }

    @objc func updateSplitIcons(_ modifiers: NSEvent.ModifierFlags) {
        let image = modifiers.contains(.option) ? newWindowIcon : nil
        horizontal.image = image
        vertical.image = image
    }

    @objc func updateTagsTitle() {
        tags.title = profiles.tagsVisible ? NSLocalizedString("‹ Tags", comment: "Hide profile tags")
                                         : NSLocalizedString("Tags ›", comment: "Show profile tags")
    }

    // Both double-click and Return dispatch a single action for the whole selection.
    @objc @discardableResult func openSelection(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        let button = modifiers.contains(.shift) || !newTab.isEnabled ? newWindow : newTab
        return button.isEnabled && button.sendAction(button.action, to: button.target)
    }

    // The table can consume Return before it reaches the window's default button.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.characters == "\r", openSelection(event.it_modifierFlags) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        coder.encode(profiles.tagsVisible, forKey: Self.tagsKey)
        coder.encode(closeAfterOpening, forKey: Self.closeKey)
    }

    override func restoreState(with coder: NSCoder) {
        super.restoreState(with: coder)
        profiles.setTagsOpen(coder.decodeBool(forKey: Self.tagsKey), animated: false)
        closeAfterOpening = coder.decodeBool(forKey: Self.closeKey)
        updateTagsTitle()
    }
}
