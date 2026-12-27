//
//  TerminalWindowAppearanceCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 2) to isolate deferred appearance updates,
//  transparency/shadow policy, and shared background image management.
//

import AppKit
import QuartzCore

@MainActor
@objc final class TerminalWindowAppearanceCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    // Work around a macOS bug where setting appearance while creating a Lion
    // fullscreen window produces a bogus black window on the primary display.
    @objc var deferSetAppearance: Bool = false
    private var haveDesiredAppearance: Bool = false
    private var desiredAppearance: NSAppearance?
    private var anyPaneIsTransparentState: Bool = false

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    // MARK: - Pure Helpers

    static func preferredWindowAppearance(forTabStyle tabStyle: iTermPreferencesTabStyle) -> NSAppearance? {
        switch tabStyle {
        case .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_COMPACT,
             .TAB_STYLE_MINIMAL:
            return nil
        case .TAB_STYLE_LIGHT,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return NSAppearance(named: .aqua)
        case .TAB_STYLE_DARK,
             .TAB_STYLE_DARK_HIGH_CONTRAST:
            return NSAppearance(named: .darkAqua)
        @unknown default:
            return nil
        }
    }

    @objc(titleBarShouldAppearTransparentForWindowType:)
    static func titleBarShouldAppearTransparent(forWindowType windowType: iTermWindowType) -> Bool {
        switch iTermThemedWindowType(windowType) {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return false
        case .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return true
        @unknown default:
            return false
        }
    }

    static func shouldEnableWindowShadow(forWindowType windowType: iTermWindowType) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return false
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY:
            return true
        @unknown default:
            return true
        }
    }

    static func anyPaneIsTransparent(
        perPaneBackgroundImage: Bool,
        hasSharedBackgroundImage: Bool,
        currentSessionAlpha: CGFloat,
        paneAlphas: [CGFloat]
    ) -> Bool {
        if perPaneBackgroundImage || !hasSharedBackgroundImage {
            return paneAlphas.contains { $0 < 1 }
        }
        return currentSessionAlpha < 1
    }

    // MARK: - Appearance & Background Color

    @objc func disableDeferSetAppearance() {
        deferSetAppearance = false
        if haveDesiredAppearance {
            safeSetAppearance(desiredAppearance)
        }
    }

    @objc(safeSetAppearance:)
    func safeSetAppearance(_ appearance: NSAppearance?) {
        if deferSetAppearance {
            haveDesiredAppearance = true
            desiredAppearance = appearance
            return
        }
        terminal?.window?.appearance = appearance
    }

    @objc(setBackgroundColor:)
    func setBackgroundColor(_ backgroundColor: NSColor?) {
        setMojaveBackgroundColor(backgroundColor)
        if let window = terminal?.window {
            NotificationCenter.default.post(name: NSNotification.Name(iTermWindowAppearanceDidChange), object: window)
        }
    }

    @objc(setMojaveBackgroundColor:)
    func setMojaveBackgroundColor(_ backgroundColor: NSColor?) {
        guard let terminal else {
            return
        }
        let rawStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        let style = iTermPreferencesTabStyle(rawValue: rawStyle) ?? .TAB_STYLE_AUTOMATIC
        safeSetAppearance(Self.preferredWindowAppearance(forTabStyle: style))
        guard let window = terminal.window else {
            return
        }
        if anyPaneIsTransparent() {
            window.backgroundColor = NSColor.clear.withAlphaComponent(0.01)
        } else {
            window.backgroundColor = NSColor.windowBackgroundColor
        }
        window.titlebarAppearsTransparent = titleBarShouldAppearTransparent()
    }

    @objc func anyPaneIsTransparent() -> Bool {
        guard let terminal else {
            return false
        }
        let sessions = terminal.currentTab()?.sessions() ?? []
        let paneAlphas = sessions.map { CGFloat($0.textview?.transparencyAlpha ?? 1) }
        return Self.anyPaneIsTransparent(
            perPaneBackgroundImage: iTermPreferences.perPaneBackgroundImage(),
            hasSharedBackgroundImage: terminal.currentSession()?.backgroundImage != nil,
            currentSessionAlpha: CGFloat(terminal.currentSession()?.textview?.transparencyAlpha ?? 1),
            paneAlphas: paneAlphas
        )
    }

    @objc func titleBarShouldAppearTransparent() -> Bool {
        guard let terminal else {
            return false
        }
        let windowType = terminal.windowType()
        let effectiveType: iTermWindowType = (windowType == .WINDOW_TYPE_LION_FULL_SCREEN)
            ? terminal.savedWindowType()
            : windowType
        return Self.titleBarShouldAppearTransparent(forWindowType: effectiveType)
    }

    // MARK: - Transparency

    @objc(updateForTransparency:)
    func updateForTransparency(_ window: NSWindow?) {
        guard let terminal else {
            return
        }
        let shouldEnableShadow = Self.shouldEnableWindowShadow(forWindowType: terminal.windowType())
        if !shouldEnableShadow {
            if !terminal.isExitingLionFullscreen {
                window?.hasShadow = false
            }
            return
        }
        let transparentNow = anyPaneIsTransparent()
        if transparentNow != anyPaneIsTransparentState {
            anyPaneIsTransparentState = transparentNow
            terminal.repositionWidgets()
        }
        if let backgroundImage = terminal.contentView?.backgroundImage {
            if iTermPreferences.perPaneBackgroundImage() {
                backgroundImage.isHidden = true
            } else {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                backgroundImage.isHidden = ((backgroundImage.image as iTermImageWrapper?) == nil)
                let alpha = CGFloat(terminal.currentSession()?.textview?.transparencyAlpha ?? 1)
                backgroundImage.transparency = 1 - alpha
                backgroundImage.blend = terminal.currentSession()?.desiredBlend ?? 0
                CATransaction.commit()
            }
        }
        if shouldEnableShadow {
            window?.hasShadow = true
        }
    }

    @objc func updateUseTransparency() {
        guard let terminal else {
            return
        }
        if let delegate = NSApp.delegate as? iTermApplicationDelegate {
            delegate.updateUseTransparencyMenuItem()
        }
        for session in terminal.allSessions() ?? [] {
            session.useTransparencyDidChange()
            session.view?.needsDisplay = true
            session.textview?.requestDelegateRedraw()
        }
        haveTransparentPaneDidChange()
    }

    @objc func haveTransparentPaneDidChange() {
        guard let terminal else {
            return
        }
        terminal.currentTab()?.recheckBlur()
        terminal.updateTabColors()
        if let ptyWindow = terminal.ptyWindow() {
            updateForTransparency(ptyWindow)
        }
        terminal.contentView?.invalidateAutomaticTabBarBackingHiding()
        let alpha = CGFloat(terminal.currentSession()?.textview?.transparencyAlpha ?? 1)
        terminal.contentView?.setCurrentSessionAlpha(alpha)
    }

    @objc func toggleUseTransparency() {
        guard let terminal else {
            return
        }
        terminal.rawUseTransparency = !terminal.rawUseTransparency
        updateUseTransparency()
        terminal.contentView?.needsDisplay = true
        for session in terminal.currentTab()?.sessions() ?? [] {
            session.setNeedsDisplay(true)
        }
        terminal.clearRestoreUseTransparency()
    }

    @objc func useTransparency() -> Bool {
        guard let terminal else {
            return false
        }
        if terminal.lionFullScreen() {
            return false
        }
        return terminal.rawUseTransparency
    }

    // MARK: - Shared Background Image

    @objc func updateBackgroundImage() {
        guard let terminal, !iTermPreferences.perPaneBackgroundImage() else {
            return
        }
        let session = terminal.currentSession()
        setSharedBackgroundImage(
            session?.backgroundImage,
            mode: session?.backgroundImageMode ?? .stretch,
            backgroundColor: session?.processedBackgroundColor
        )
    }

    @objc(tab:setBackgroundImage:mode:backgroundColor:)
    func tab(
        _ tab: PTYTab,
        setBackgroundImage image: iTermImageWrapper?,
        mode imageMode: iTermBackgroundImageMode,
        backgroundColor: NSColor?
    ) {
        guard let terminal,
              tab === terminal.currentTab(),
              !iTermPreferences.perPaneBackgroundImage() else {
            return
        }
        setSharedBackgroundImage(image, mode: imageMode, backgroundColor: backgroundColor)
    }

    @objc(setSharedBackgroundImage:mode:backgroundColor:)
    func setSharedBackgroundImage(
        _ image: iTermImageWrapper?,
        mode imageMode: iTermBackgroundImageMode,
        backgroundColor: NSColor?
    ) {
        guard let terminal,
              let backgroundImage = terminal.contentView?.backgroundImage else {
            return
        }
        if let image {
            backgroundImage.image = image
        }
        backgroundImage.contentMode = imageMode
        if let backgroundColor {
            backgroundImage.backgroundColor = backgroundColor
        }
        backgroundImage.isHidden = (image == nil)
        for session in terminal.allSessions() ?? [] {
            session.view?.needsDisplay = true
        }
    }

    @objc func tabBackgroundImage() -> iTermImageWrapper? {
        terminal?.currentSession()?.backgroundImage
    }

    @objc func tabBackgroundImageMode() -> iTermBackgroundImageMode {
        terminal?.currentSession()?.backgroundImageMode ?? .stretch
    }

    @objc func tabBlend() -> CGFloat {
        terminal?.currentSession()?.desiredBlend ?? 0
    }

    @objc(tabActiveSessionDidUpdatePreferencesFromProfile:)
    func tabActiveSessionDidUpdatePreferencesFromProfile(_ tab: PTYTab) {
        guard let terminal,
              !iTermPreferences.perPaneBackgroundImage(),
              tab.activeSession?.backgroundImage != nil,
              tab === terminal.currentTab() else {
            return
        }
        for session in tab.sessions() ?? [] {
            session.invalidateBlend()
        }
        if let ptyWindow = terminal.ptyWindow() {
            updateForTransparency(ptyWindow)
        }
    }

    // MARK: - Decoration Colors & Split-Pane Dimming

    static func decorationBackgroundColor(
        isMinimal: Bool,
        minimalBackgroundColor: NSColor?,
        resolvedTabStyle: iTermPreferencesTabStyle
    ) -> NSColor? {
        if isMinimal {
            return minimalBackgroundColor
        }
        let whiteLevel: CGFloat
        switch resolvedTabStyle {
        case .TAB_STYLE_LIGHT:
            whiteLevel = 0.70
        case .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            whiteLevel = 0.80
        case .TAB_STYLE_DARK:
            whiteLevel = 0.27
        case .TAB_STYLE_DARK_HIGH_CONTRAST:
            whiteLevel = 0.17
        case .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_COMPACT,
             .TAB_STYLE_MINIMAL:
            it_assert(false, "Unexpected resolved tab style \(resolvedTabStyle.rawValue)")
            whiteLevel = 0
        @unknown default:
            it_assert(false, "Unexpected resolved tab style \(resolvedTabStyle.rawValue)")
            whiteLevel = 0
        }
        return NSColor(calibratedWhite: whiteLevel, alpha: 1)
    }

    static func decorationControlColor(
        isMinimal: Bool,
        minimalDividerProminence: Double,
        dimOnlyText: Bool,
        dimInactiveSplitPanes: Bool,
        otherSessionBackgroundColors: [NSColor],
        decorationBackgroundColor: NSColor?,
        resolvedTabStyle: iTermPreferencesTabStyle
    ) -> NSColor? {
        if isMinimal {
            if minimalDividerProminence == 0 && !dimOnlyText && dimInactiveSplitPanes {
                // Use the dimmed background color to keep the divider invisible. Issue 9327.
                let unique = Set(otherSessionBackgroundColors)
                if unique.count == 1, let single = unique.first {
                    return single
                }
            }
            guard let color = decorationBackgroundColor else {
                return nil
            }
            let target: Double = color.perceivedBrightness < 0.5 ? 1 : 0
            return color.colorDimmed(by: minimalDividerProminence, towardsGrayLevel: target)
        }
        switch resolvedTabStyle {
        case .TAB_STYLE_LIGHT,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return .lightGray
        case .TAB_STYLE_DARK,
             .TAB_STYLE_DARK_HIGH_CONTRAST:
            return .darkGray
        case .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_COMPACT,
             .TAB_STYLE_MINIMAL:
            it_assert(false, "Unexpected resolved tab style \(resolvedTabStyle.rawValue)")
            return .darkGray
        @unknown default:
            it_assert(false, "Unexpected resolved tab style \(resolvedTabStyle.rawValue)")
            return .darkGray
        }
    }

    @objc(shouldDimSessionForDimInactive:isActive:broadcastsToSession:broadcastsToCurrentSession:)
    static func shouldDimSession(
        dimInactiveSplitPanes: Bool,
        isActiveSession: Bool,
        broadcastsToSession: Bool,
        broadcastsToCurrentSession: Bool
    ) -> Bool {
        if !dimInactiveSplitPanes || isActiveSession {
            return false
        }
        if !broadcastsToSession {
            return true
        }
        return !broadcastsToCurrentSession
    }

    @objc func decorationBackgroundColor() -> NSColor? {
        guard let terminal else { return nil }
        let preferredStyle = iTermPreferencesTabStyle(
            rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        ) ?? .TAB_STYLE_AUTOMATIC
        let isMinimal = (preferredStyle == .TAB_STYLE_MINIMAL)
        let resolvedStyle = terminal.window?.effectiveAppearance.it_tabStyle(preferredStyle) ?? .TAB_STYLE_LIGHT
        return Self.decorationBackgroundColor(
            isMinimal: isMinimal,
            minimalBackgroundColor: isMinimal ? terminal.minimalTabStyleBackgroundColor() : nil,
            resolvedTabStyle: resolvedStyle
        )
    }

    @objc func decorationControlColor() -> NSColor? {
        guard let terminal else { return nil }
        let preferredStyle = iTermPreferencesTabStyle(
            rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        ) ?? .TAB_STYLE_AUTOMATIC
        let isMinimal = (preferredStyle == .TAB_STYLE_MINIMAL)
        let prominence = Double(iTermAdvancedSettingsModel.minimalSplitPaneDividerProminence())
        let dimOnlyText = iTermPreferences.dimOnlyText()
        let dimInactive = iTermPreferences.bool(forKey: kPreferenceKeyDimInactiveSplitPanes)
        let otherColors: [NSColor]
        if isMinimal && prominence == 0 && !dimOnlyText && dimInactive {
            let current = terminal.currentSession()
            otherColors = (terminal.allSessions() ?? []).compactMap { session in
                if session === current {
                    return nil
                }
                return session.effectiveProcessedBackgroundColor
            }
        } else {
            otherColors = []
        }
        let resolvedStyle = terminal.window?.effectiveAppearance.it_tabStyle(preferredStyle) ?? .TAB_STYLE_LIGHT
        return Self.decorationControlColor(
            isMinimal: isMinimal,
            minimalDividerProminence: prominence,
            dimOnlyText: dimOnlyText,
            dimInactiveSplitPanes: dimInactive,
            otherSessionBackgroundColors: otherColors,
            decorationBackgroundColor: isMinimal ? decorationBackgroundColor() : nil,
            resolvedTabStyle: resolvedStyle
        )
    }
}
