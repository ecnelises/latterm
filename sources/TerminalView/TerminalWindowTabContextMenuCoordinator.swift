//
//  TerminalWindowTabContextMenuCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 5) to isolate tab context menu
//  construction and layout/appearance/pin-eligibility policies.
//

import Cocoa

@objc final class TerminalWindowTabContextMenuCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    // MARK: - Pure Policy Helpers

    static func newTabMenuTitle(for tabPosition: PSMTabPosition) -> String {
        if tabPosition == .leftTab || tabPosition == .rightTab {
            return NSLocalizedString("New Tab Below", comment: "Menu item title")
        }
        return NSLocalizedString("New Tab to the Right", comment: "Menu item title")
    }

    static func closeTabsToRightMenuTitle(for tabPosition: PSMTabPosition) -> String {
        if tabPosition == .leftTab || tabPosition == .rightTab {
            return NSLocalizedString("Close Tabs Below", comment: "Menu item title")
        }
        return NSLocalizedString("Close Tabs to the Right", comment: "Menu item title")
    }

    static func pinTabMenuTitle(isPinned: Bool) -> String {
        if isPinned {
            return NSLocalizedString("Unpin Tab", comment: "Menu item title")
        }
        return NSLocalizedString("Pin Tab", comment: "Menu item title")
    }

    static func closeMenuEligibility(
        tabsPinned: [Bool],
        targetIndex: Int
    ) -> (hasUnpinnedOther: Bool, hasUnpinnedToRight: Bool) {
        var hasUnpinnedOther = false
        var hasUnpinnedToRight = false
        var pastTarget = false
        for (index, isPinned) in tabsPinned.enumerated() {
            if index == targetIndex {
                pastTarget = true
                continue
            }
            if !isPinned {
                hasUnpinnedOther = true
                if pastTarget {
                    hasUnpinnedToRight = true
                }
            }
        }
        return (hasUnpinnedOther, hasUnpinnedToRight)
    }

    @objc(minimalMenuAppearanceNameForPerceivedBrightness:)
    static func minimalMenuAppearanceName(perceivedBrightness: CGFloat) -> NSAppearance.Name {
        return perceivedBrightness < 0.5 ? .darkAqua : .aqua
    }

    private static func currentTabPosition() -> PSMTabPosition {
        let raw = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        return PSMTabPosition(rawValue: raw) ?? .topTab
    }

    // MARK: - Context Menu Builder

    @MainActor
    @objc(menuForTabViewItem:)
    func menu(for tabViewItem: NSTabViewItem) -> NSMenu {
        guard let terminal else {
            return NSMenu()
        }
        return buildMenuOnMainActor(for: tabViewItem, terminal: terminal)
    }

    @MainActor
    private func buildMenuOnMainActor(for tabViewItem: NSTabViewItem, terminal: PseudoTerminal) -> NSMenu {
        let rootMenu = NSMenu()
        rootMenu.appearance = terminal.preferredTabContextMenuAppearance()

        let tabView = terminal.contentView?.tabView
        let tabCount = tabView?.numberOfTabViewItems ?? 0
        if tabCount > 1, let items = tabView?.tabViewItems {
            let tabMenu = NSMenu(title: "")
            for (index, item) in items.enumerated() {
                let title = "\(item.label) #\(index + 1)"
                let selectItem = NSMenuItem(
                    title: title,
                    action: NSSelectorFromString("selectTab:"),
                    keyEquivalent: ""
                )
                selectItem.representedObject = item.identifier
                selectItem.target = tabView
                tabMenu.addItem(selectItem)
            }
            let submenuItem = rootMenu.addItem(
                withTitle: NSLocalizedString("Select", comment: "Menu item title"),
                action: nil,
                keyEquivalent: ""
            )
            rootMenu.setSubmenu(tabMenu, for: submenuItem)
            rootMenu.addItem(.separator())
        }

        let tabPosition = Self.currentTabPosition()
        func addItem(title: String, actionName: String) {
            let item = NSMenuItem(
                title: title,
                action: NSSelectorFromString(actionName),
                keyEquivalent: ""
            )
            item.representedObject = tabViewItem
            rootMenu.addItem(item)
        }

        addItem(title: Self.newTabMenuTitle(for: tabPosition), actionName: "newTabToTheRight:")
        addItem(title: NSLocalizedString("Edit Session…", comment: "Menu item title"), actionName: "editSession:")
        addItem(title: NSLocalizedString("Close Tab", comment: "Menu item title"), actionName: "closeTabContextualMenuAction:")

        let targetTab = tabViewItem.identifier as? PTYTab
        let isTmux = targetTab?.isTmuxTab ?? false
        let isPinned = targetTab?.isPinned ?? false

        if !isTmux {
            addItem(title: NSLocalizedString("Duplicate Tab", comment: "Menu item title"), actionName: "duplicateTab:")
        }
        addItem(
            title: NSLocalizedString("Save Tab as Window Arrangement", comment: "Menu item title"),
            actionName: "saveTabAsWindowArrangement:"
        )
        if tabCount > 1 && !isPinned {
            addItem(
                title: NSLocalizedString("Move to New Window", comment: "Menu item title"),
                actionName: "moveTabToNewWindowContextualMenuAction:"
            )
        }

        let tabs = terminal.tabs() ?? []
        let tabsPinned = tabs.map { $0.isPinned }
        let targetIndex = tabs.firstIndex { $0 === targetTab } ?? -1
        let eligibility = Self.closeMenuEligibility(tabsPinned: tabsPinned, targetIndex: targetIndex)
        if eligibility.hasUnpinnedOther {
            addItem(title: NSLocalizedString("Close Other Tabs", comment: "Menu item title"), actionName: "closeOtherTabs:")
        }
        if eligibility.hasUnpinnedToRight {
            addItem(title: Self.closeTabsToRightMenuTitle(for: tabPosition), actionName: "closeTabsToTheRight:")
        }

        if !isTmux {
            rootMenu.addItem(.separator())
            addItem(title: Self.pinTabMenuTitle(isPinned: isPinned), actionName: "togglePinTab:")
        }

        rootMenu.addItem(.separator())
        let tabColorViewSize = ColorsMenuItemView.preferredSize()
        let labelTrackView = ColorsMenuItemView(frame: NSRect(origin: .zero, size: tabColorViewSize))
        labelTrackView.currentColor = targetTab?.activeSession?.tabColor
        labelTrackView.delegate = terminal
        let colorItem = NSMenuItem(
            title: NSLocalizedString("Tab Color", comment: "Menu item title"),
            action: NSSelectorFromString("changeTabColorToMenuAction:"),
            keyEquivalent: ""
        )
        colorItem.view = labelTrackView
        colorItem.representedObject = tabViewItem
        terminal.tabViewItemForColorPicker = tabViewItem
        rootMenu.addItem(colorItem)
        rootMenu.minimumWidth = tabColorViewSize.width

        for item in rootMenu.items {
            item.target = terminal
        }
        return rootMenu
    }
}
