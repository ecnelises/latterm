//
//  TerminalWindowTitleCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 1) to isolate window title formatting,
//  transient resize title state, coalescing timer, edit title sheets, and
//  the iterm2.set_title built-in method registry.
//

import AppKit

@MainActor
@objc final class TerminalWindowTitleCoordinator: NSObject, @preconcurrency iTermObject {
    private weak var terminal: PseudoTerminal?

    // Size of the last grid size shown in the transient window title, or 0,0 for never shown before.
    private var previousGridSize = VT100GridSize(width: 0, height: 0)
    // Have we started showing a transient title? If so, don't stop until time runs out.
    private var lockTransientTitle = false

    // Used for delaying and coalescing title changes.
    private var desiredTitle: String?

    private var currentTabTitleTextFieldDelegate: iTermFunctionCallTextFieldDelegate?
    private var methods: iTermBuiltInFunctions?

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    @objc func invalidate() {
        desiredTitle = nil
        currentTabTitleTextFieldDelegate = nil
        methods = nil
    }

    // MARK: - Pure Helpers

    static func canShowSubtitleInTitlebar(tabStyle: iTermPreferencesTabStyle) -> Bool {
        switch tabStyle {
        case .TAB_STYLE_MINIMAL:
            return true
        case .TAB_STYLE_COMPACT,
             .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_LIGHT,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST,
             .TAB_STYLE_DARK,
             .TAB_STYLE_DARK_HIGH_CONTRAST:
            return false
        @unknown default:
            return false
        }
    }

    static func formatTransientTitle(
        undecoratedTitle: String,
        columns: Int32,
        rows: Int32,
        windowWidth: CGFloat,
        detail: String?
    ) -> String {
        if windowWidth < 250 {
            return "\(columns)✕\(rows)"
        }
        let sizeString = iTermColumnsByRowsString(columns, rows)
        let suffix = detail.map { " \u{2014}\u{00a0}\($0)" } ?? ""
        if undecoratedTitle.contains(sizeString) {
            return "\(undecoratedTitle)\(suffix)"
        }
        return "\(undecoratedTitle) \u{2014} \(sizeString)\(suffix)"
    }

    static func decorateTitle(
        _ rawTitle: String?,
        showWindowNumber: Bool,
        windowNumber: Int,
        includeInlineWindowNumber: Bool,
        tmuxClientName: String?,
        showBell: Bool
    ) -> (windowTitle: String, titleExcludingWindowNumber: String) {
        var title = rawTitle ?? ""
        let nsTitle = title as NSString
        if nsTitle.length > 256 {
            let range = nsTitle.makeRangeSafe(NSRange(location: 0, length: 256))
            title = nsTitle.substring(with: range) + "…"
        }

        var titleExWindowNumber = title
        if showWindowNumber {
            let tmuxId: String
            if let tmuxClientName {
                tmuxId = " [\(tmuxClientName)]"
            } else {
                tmuxId = ""
            }
            let prefix = includeInlineWindowNumber ? "\(windowNumber). " : ""
            title = "\(prefix)\(title)\(tmuxId)"
            titleExWindowNumber = "\(titleExWindowNumber)\(tmuxId)"
        }
        if showBell {
            title += " 🔔"
            titleExWindowNumber += " 🔔"
        }
        return (windowTitle: title, titleExcludingWindowNumber: titleExWindowNumber)
    }

    static func formatWindowMenuTitle(
        windowTitle: String,
        contentViewTitle: String?,
        includeShortcut: Bool,
        modifiers: String?,
        windowNumber: Int
    ) -> String {
        guard includeShortcut, let modifiers else {
            return windowTitle
        }
        if windowNumber >= 10 {
            return "\(windowTitle) —\u{00a0}\(windowNumber)"
        }
        let formattedShortcut = "\(modifiers)\(windowNumber)"
        return "\(contentViewTitle ?? "") —\u{00a0}\(formattedShortcut)"
    }

    // MARK: - Title Updates

    @objc func canShowSubtitleInTitlebar() -> Bool {
        let raw = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        let style = iTermPreferencesTabStyle(rawValue: raw) ?? .TAB_STYLE_AUTOMATIC
        return Self.canShowSubtitleInTitlebar(tabStyle: style)
    }

    @objc func titleForWindowMenu() -> String {
        guard let terminal else {
            return ""
        }
        return Self.formatWindowMenuTitle(
            windowTitle: terminal.window?.title ?? "",
            contentViewTitle: terminal.contentView?.windowTitle,
            includeShortcut: iTermAdvancedSettingsModel.includeShortcutInWindowsMenu(),
            modifiers: iTermWindowShortcutLabelTitlebarAccessoryViewController.modifiersString(),
            windowNumber: Int(terminal.windowNumberIndex) + 1
        )
    }

    @objc func clearTransientTitle() {
        terminal?.timeOfLastResize = 0
    }

    @objc func isShowingTransientTitle() -> Bool {
        guard let terminal else {
            return false
        }
        let timeSinceLastResize = Date.timeIntervalSinceReferenceDate - terminal.timeOfLastResize
        let kTimeToPreserveTemporaryTitle: TimeInterval = 0.7
        return timeSinceLastResize < kTimeToPreserveTemporaryTitle && terminal.windowAge > 1
    }

    @objc func resetPreviousGridSize() {
        previousGridSize = VT100GridSize(width: -1, height: -1)
    }

    @objc func setWindowTitle() {
        guard let terminal else {
            return
        }
        let undecorated = terminal.undecoratedWindowTitle()
        terminal.windowGenericScope().setValue(undecorated, forVariableNamed: iTermVariableKeyWindowTitle)

        let subtitle: String
        if canShowSubtitleInTitlebar() {
            subtitle = terminal.currentSession()?.subtitle ?? ""
        } else {
            subtitle = ""
        }

        if isShowingTransientTitle() {
            guard let session = terminal.currentSession() else {
                setWindowTitle(undecorated, subtitle: subtitle)
                return
            }
            let size = VT100GridSize(width: session.columns, height: session.rows)
            if !lockTransientTitle {
                if previousGridSize.width == 0 && previousGridSize.height == 0 {
                    previousGridSize = size
                    setWindowTitle(undecorated, subtitle: subtitle)
                    return
                }
                if size.width == previousGridSize.width && size.height == previousGridSize.height {
                    setWindowTitle(undecorated, subtitle: subtitle)
                    return
                }
                lockTransientTitle = true
            }
            previousGridSize = size
            let detail = terminal.rootTerminalViewWindowSizeViewDetailString()
            let transientTitle = Self.formatTransientTitle(
                undecoratedTitle: undecorated ?? "",
                columns: session.columns,
                rows: session.rows,
                windowWidth: terminal.window?.frame.size.width ?? 0,
                detail: detail
            )
            setWindowTitle(transientTitle, subtitle: subtitle)
        } else {
            lockTransientTitle = false
            setWindowTitle(undecorated, subtitle: subtitle)
        }
    }

    @objc(setWindowTitle:subtitle:)
    func setWindowTitle(_ rawTitle: String?, subtitle: String) {
        guard let terminal, !terminal.isDeallocing else {
            return
        }
        let showWindowNumber = iTermPreferences.bool(forKey: kPreferenceKeyShowWindowNumber)
        let windowNumber = Int(terminal.windowNumberIndex) + 1
        var tmuxClientName: String?
        if showWindowNumber,
           let session = terminal.currentSession(),
           session.isTmuxClient,
           iTermAdvancedSettingsModel.tmuxIncludeClientNameInWindowTitle() {
            tmuxClientName = session.tmuxController()?.clientName
        }
        let styleMask = terminal.window?.styleMask ?? []
        let includeInlineWindowNumber = !terminal.hasShortcutAccessoryViewController || !styleMask.contains(.titled)

        if showWindowNumber {
            terminal.contentView?.windowNumberDidChange(to: NSNumber(value: windowNumber))
        } else {
            terminal.contentView?.windowNumberDidChange(to: nil)
        }

        let tabs = terminal.tabs() ?? []
        let showBell = (tabs.count == 1) &&
            (tabs.first?.state.contains(.bellState) ?? false) &&
            !terminal.tabBarShouldBeVisible()

        let decorated = Self.decorateTitle(
            rawTitle,
            showWindowNumber: showWindowNumber,
            windowNumber: windowNumber,
            includeInlineWindowNumber: includeInlineWindowNumber,
            tmuxClientName: tmuxClientName,
            showBell: showBell
        )
        let title = decorated.windowTitle
        let titleExWindowNumber = decorated.titleExcludingWindowNumber

        let currentWindowTitle = terminal.window?.title ?? ""
        if (desiredTitle != nil && title == desiredTitle) || title == currentWindowTitle {
            terminal.contentView?.setSubtitle(subtitle)
            return
        }

        terminal.contentView?.windowTitleDidChange(to: titleExWindowNumber)

        if terminal.isLiveResizing {
            terminal.window?.title = title
            terminal.updateWindowMenu()
            return
        }

        let hadTimer = (desiredTitle != nil)
        desiredTitle = title
        if !hadTimer {
            if !terminal.windowWasJustCreated && !(terminal.ptyWindow()?.titleChangedRecently ?? false) {
                terminal.window?.title = title
                terminal.updateWindowMenu()
            }
            let delay = iTermWindowTitleChangeMinimumInterval
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak terminal] in
                guard let self, let terminal else {
                    return
                }
                if let pending = self.desiredTitle, terminal.window?.title != pending {
                    terminal.window?.title = pending
                    terminal.updateWindowMenu()
                }
                self.desiredTitle = nil
            }
        }
    }

    // MARK: - Edit Title Dialogs

    private func preferredAlertAppearance(for terminal: PseudoTerminal) -> NSAppearance? {
        let isDark: Bool
        let raw = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        if iTermPreferencesTabStyle(rawValue: raw) == .TAB_STYLE_MINIMAL {
            isDark = (terminal.minimalTabStyleBackgroundColor() as NSColor?)?.isDark ?? false
        } else {
            let best = terminal.window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            isDark = (best == .darkAqua)
        }
        return NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    @objc func editWindowTitle() {
        guard let terminal else {
            return
        }
        let alert = NSAlert()
        alert.messageText = "Set Window Title"
        alert.informativeText = "If this is empty, the window takes the active session’s title. Variables and function calls enclosed in \\(…) will be replaced with their evaluation. This interpolated string is evaluated in the window’s context."
        let titleTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 400, height: 24 * 3))
        let delegate = iTermFunctionCallTextFieldDelegate(
            pathSource: iTermVariableHistory.pathSource(for: .window),
            passthrough: nil,
            functionsOnly: false
        )
        delegate.canWarnAboutContextMistake = true
        delegate.contextMistakeText = "This interpolated string is evaluated in the window’s context, not the session’s context. To access variables in the current session, use currentTab.currentSession.sessionVariableNameHere"
        titleTextField.delegate = delegate
        titleTextField.isEditable = true
        titleTextField.isSelectable = true
        let currentOverride = terminal.windowGenericScope().value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat) as? String
        titleTextField.stringValue = currentOverride ?? ""
        alert.accessoryView = titleTextField
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.appearance = preferredAlertAppearance(for: terminal)
        DispatchQueue.main.async {
            titleTextField.window?.makeFirstResponder(titleTextField)
        }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let value: String? = titleTextField.stringValue.isEmpty ? nil : titleTextField.stringValue
            terminal.windowGenericScope().setValue(value, forVariableNamed: iTermVariableKeyWindowTitleOverrideFormat)
        }
    }

    @objc func editTabTitle() {
        openEditTabTitleWindow()
    }

    @objc func openEditTabTitleWindow() {
        guard let terminal, let window = terminal.window else {
            return
        }
        let alert = NSAlert()
        alert.messageText = "Set Tab Title"
        alert.informativeText = "If this is empty, the tab takes the active session’s title. Variables and function calls enclosed in \\(…) will be replaced with their evaluation. This interpolated string is evaluated in the tab’s context."
        let titleTextField = NSTextField(frame: NSRect(x: 0, y: 0, width: 400, height: 24 * 3))
        let delegate = iTermFunctionCallTextFieldDelegate(
            pathSource: iTermVariableHistory.pathSource(for: .tab),
            passthrough: nil,
            functionsOnly: false
        )
        currentTabTitleTextFieldDelegate = delegate
        titleTextField.delegate = delegate
        delegate.canWarnAboutContextMistake = true
        delegate.contextMistakeText = "This interpolated string is evaluated in the tab’s context, not the session’s context. To access variables in the current session, use currentSession.sessionVariableNameHere"
        titleTextField.isEditable = true
        titleTextField.isSelectable = true
        titleTextField.stringValue = terminal.currentTabTitleOverrideFormat() ?? ""
        alert.accessoryView = titleTextField
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.appearance = preferredAlertAppearance(for: terminal)
        NSApp.activate(ignoringOtherApps: true)
        alert.beginSheetModal(for: window) { [weak self] returnCode in
            self?.currentTabTitleTextFieldDelegate = nil
            if returnCode == .alertFirstButtonReturn {
                self?.setCurrentTabTitle(titleTextField.stringValue)
            }
        }
        titleTextField.window?.makeFirstResponder(titleTextField)
    }

    @objc(setCurrentTabTitle:)
    func setCurrentTabTitle(_ title: String) {
        terminal?.currentTab()?.titleOverride = title
    }

    // MARK: - iTermObject

    @objc func objectMethodRegistry() -> iTermBuiltInFunctions? {
        if methods == nil {
            let registry = iTermBuiltInFunctions()
            let method = iTermBuiltInMethod(
                name: "set_title",
                defaultValues: [:],
                types: ["title": NSString.self],
                optionalArguments: Set(),
                context: .session,
                sideEffectsPlaceholder: "[set_title]",
                target: self,
                action: #selector(setTitle(completion:title:))
            )
            registry.register(method, namespace: "iterm2")
            methods = registry
        }
        return methods
    }

    @objc func objectScope() -> iTermVariableScope? {
        terminal?.windowGenericScope()
    }

    @objc(setTitleWithCompletion:title:)
    func setTitle(completion: @escaping (Any?, Error?) -> Void, title: String) {
        let value: String? = title.isEmpty ? nil : title
        terminal?.windowGenericScope().setValue(value, forVariableNamed: iTermVariableKeyWindowTitleOverrideFormat)
        completion(nil, nil)
    }
}
