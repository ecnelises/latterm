import AppKit

/// Pure presentation helpers for PTYTab: titles, subtitles, icons,
/// tmux per-tab settings, blur aggregation, and flexible background colors.
@MainActor
@objc final class TerminalTabPresentation: NSObject {
    @objc(resolvedTitleWithOverride:sessionName:fallbackSessionName:tmuxTab:tmuxWindowName:tmuxPrefix:)
    static func resolvedTitle(override: String?,
                              sessionName: String?,
                              fallbackSessionName: String?,
                              tmuxTab: Bool,
                              tmuxWindowName: String?,
                              tmuxPrefix: String) -> String {
        if let override, !override.isEmpty {
            if tmuxTab && !override.hasPrefix(tmuxPrefix) {
                return tmuxPrefix + override
            }
            return override
        }
        if tmuxTab {
            if let sessionName, !sessionName.isEmpty {
                return sessionName
            }
            if let tmuxWindowName, !tmuxWindowName.isEmpty {
                return tmuxPrefix + tmuxWindowName
            }
            return tmuxPrefix + (fallbackSessionName ?? "")
        }
        if let sessionName, !sessionName.isEmpty {
            return sessionName
        }
        return fallbackSessionName ?? ""
    }

    @objc(tabBarLabelWithTitle:subtitle:statusText:showStatusInSubtitle:)
    static func tabBarLabel(title: String,
                            subtitle: String?,
                            statusText: String?,
                            showStatusInSubtitle: Bool) -> String {
        var combined = subtitle ?? ""
        if let statusText, !statusText.isEmpty, showStatusInSubtitle {
            if !combined.isEmpty {
                combined = "\(statusText) \u{2013} \(combined)"
            } else {
                combined = statusText
            }
        }
        return "\(title)\n\(combined)"
    }

    @objc(iconForStatus:prominent:state:showNewOutputIndicator:appearance:preferredTabStyle:)
    static func icon(status: iTermSessionTabStatus?,
                     prominent: Bool,
                     state: PTYTabState,
                     showNewOutputIndicator: Bool,
                     appearance: NSAppearance?,
                     preferredTabStyle: iTermPreferencesTabStyle) -> NSImage? {
        if let status, status.hasActiveStatus, status.hasIndicator {
            let srgb = status.indicatorColor
            let dotColor = NSColor(srgbRed: srgb.r, green: srgb.g, blue: srgb.b, alpha: 1)
            let isDark = appearance?.bestMatch(from: [.darkAqua]) != nil
            return iTermSessionTabStatus.dotImage(color: dotColor,
                                                  size: 16,
                                                  dotDiameter: 8,
                                                  prominent: prominent,
                                                  isDark: isDark)
        }
        if state.contains(.deadState) {
            return stateImage(lightName: "dead",
                              darkName: "DeadForDarkTheme",
                              appearance: appearance,
                              preferredTabStyle: preferredTabStyle)
        }
        if state.contains(.bellState) {
            return NSImage.it_imageNamed("important", for: PTYTab.self)
        }
        if showNewOutputIndicator && (state.contains(.newOutputState) || state.contains(.idleState)) {
            return stateImage(lightName: "NewOutput",
                              darkName: "NewOutputForDarkTheme",
                              appearance: appearance,
                              preferredTabStyle: preferredTabStyle)
        }
        return nil
    }

    private static func stateImage(lightName: String,
                                   darkName: String,
                                   appearance: NSAppearance?,
                                   preferredTabStyle: iTermPreferencesTabStyle) -> NSImage? {
        let resolvedAppearance = appearance ?? NSAppearance.currentDrawing()
        switch resolvedAppearance.it_tabStyle(preferredTabStyle) {
        case .TAB_STYLE_DARK, .TAB_STYLE_DARK_HIGH_CONTRAST:
            return NSImage.it_imageNamed(darkName, for: PTYTab.self)
        case .TAB_STYLE_LIGHT, .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return NSImage.it_imageNamed(lightName, for: PTYTab.self)
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL:
            it_assert(false, "Expected concrete resolved tab style")
            return NSImage.it_imageNamed(lightName, for: PTYTab.self)
        @unknown default:
            return NSImage.it_imageNamed(lightName, for: PTYTab.self)
        }
    }

    @objc(encodeTmuxPerTabSettingWithTitleOverrideFormat:)
    static func encodeTmuxPerTabSetting(titleOverrideFormat: String?) -> String? {
        guard let titleOverrideFormat else { return nil }
        // Semicolon is reserved. Don't use it.
        return "t=\(Data(titleOverrideFormat.utf8).base64EncodedString())"
    }

    @objc(decodeTmuxPerTabTitleOverrideFromSetting:)
    static func decodeTmuxPerTabTitleOverride(from setting: String?) -> String? {
        guard let setting else { return nil }
        var result: String?
        for part in setting.components(separatedBy: "&") {
            guard let equals = part.range(of: "=") else { continue }
            let key = String(part[..<equals.lowerBound])
            guard key == "t" else { continue }
            let value = String(part[equals.upperBound...])
            guard let data = Data(base64Encoded: value),
                  let decoded = String(data: data, encoding: .utf8),
                  !decoded.isEmpty else { continue }
            result = decoded
        }
        return result
    }

    @objc(blurEnabledForSessions:)
    static func blurEnabled(for sessions: [PTYSession]) -> Bool {
        sessions.contains { session in
            session.transparency > 0 &&
            session.textview?.useTransparency == true &&
            (session.profile?[KEY_BLUR] as? NSNumber)?.boolValue == true
        }
    }

    @objc(blurRadiusForSessions:maxRadius:)
    static func blurRadius(for sessions: [PTYSession], maxRadius: Double) -> Double {
        var sum = 0.0
        var count = 0
        for session in sessions {
            guard let profile = session.profile,
                  (profile[KEY_BLUR] as? NSNumber)?.boolValue == true else { continue }
            let value = (profile[KEY_BLUR_RADIUS] as? NSNumber)?.doubleValue ?? 2.0
            sum += value
            count += 1
        }
        guard count > 0 else { return 2.0 }
        return min(maxRadius, sum / Double(count))
    }

    @objc(flexibleViewColorWithBackgroundColor:transparency:useTransparency:fullScreen:useBlackInFullScreen:)
    static func flexibleViewColor(backgroundColor: NSColor,
                                  transparency: CGFloat,
                                  useTransparency: Bool,
                                  fullScreen: Bool,
                                  useBlackInFullScreen: Bool) -> NSColor {
        if fullScreen && useBlackInFullScreen {
            return .black
        }
        let rgb = backgroundColor.usingColorSpace(.genericRGB) ?? backgroundColor
        let mix: CGFloat = rgb.brightnessComponent < 0.5 ? 1 : 0
        let a: CGFloat = 0.1
        let alpha: CGFloat = useTransparency ? (1.0 - transparency) : 1.0
        return NSColor(calibratedRed: a * mix + (1 - a) * rgb.redComponent,
                       green: a * mix + (1 - a) * rgb.greenComponent,
                       blue: a * mix + (1 - a) * rgb.blueComponent,
                       alpha: alpha)
    }

    @objc(flexibleViewEffectiveColorWithRootSize:flexibleSize:cellSize:fullScreen:profile:useTransparency:darkAppearance:fallbackColor:)
    static func flexibleViewEffectiveColor(rootSize: NSSize,
                                           flexibleSize: NSSize,
                                           cellSize: NSSize,
                                           fullScreen: Bool,
                                           profile: [AnyHashable: Any]?,
                                           useTransparency: Bool,
                                           darkAppearance: Bool,
                                           fallbackColor: () -> NSColor) -> NSColor {
        let deltaWidth = flexibleSize.width - rootSize.width
        let deltaHeight = flexibleSize.height - rootSize.height
        if !fullScreen &&
            deltaWidth >= 0 && deltaWidth < cellSize.width &&
            deltaHeight >= 0 && deltaHeight < cellSize.height,
           let profile,
           var bgColor = iTermProfilePreferences.color(forKey: KEY_BACKGROUND_COLOR,
                                                       dark: darkAppearance,
                                                       profile: profile) {
            if useTransparency {
                let alpha = 1.0 - iTermProfilePreferences.float(forKey: KEY_TRANSPARENCY, inProfile: profile)
                if alpha < 1 {
                    bgColor = bgColor.withAlphaComponent(alpha)
                }
            }
            return bgColor
        }
        return fallbackColor()
    }

    @objc(paneOrdinalsForCount:)
    static func paneOrdinals(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count <= 8 {
            return Array(1...count)
        }
        var ordinals = Array(repeating: 0, count: count)
        for index in 0..<8 {
            ordinals[index] = index + 1
        }
        ordinals[count - 1] = 9
        return ordinals
    }

    @objc(applySessionOrdinalsToSessions:)
    static func applySessionOrdinals(to sessions: [PTYSession]) {
        let ordinals = paneOrdinals(count: sessions.count)
        for (session, ordinal) in zip(sessions, ordinals) {
            session.view?.ordinal = Int32(ordinal)
        }
    }

    @objc(aggregatedProgressWithActive:sessions:)
    static func aggregatedProgress(active: PTYSession?, sessions: [PTYSession]) -> VT100ScreenProgress {
        if let activeProgress = active?.screen.progress, VT100ScreenProgressIsVisible(activeProgress) {
            return activeProgress
        }
        for session in sessions where session !== active {
            let progress = session.screen.progress
            if VT100ScreenProgressIsVisible(progress) {
                return progress
            }
        }
        return .stopped
    }

    @objc(hasMultipleDistinctTabColorsInSessions:)
    static func hasMultipleDistinctTabColors(in sessions: [PTYSession]) -> Bool {
        var firstColor: String?
        for session in sessions {
            guard let tabColor = session.tabColor else { continue }
            let hex = tabColor.srgbHexString()
            if let firstColor {
                if firstColor != hex {
                    return true
                }
            } else {
                firstColor = hex
            }
        }
        return false
    }

    @objc(updatePaneChromeInTab:sessions:isTmuxTab:showTitlesPref:showTitlesSinglePane:separateStatusBarsPerPane:statusBarPosition:)
    static func updatePaneChrome(in tab: PTYTab,
                                 sessions: [PTYSession],
                                 isTmuxTab: Bool,
                                 showTitlesPref: Bool,
                                 showTitlesSinglePane: Bool,
                                 separateStatusBarsPerPane: Bool,
                                 statusBarPosition: iTermStatusBarPosition) -> Bool {
        var anyChange = false
        let forceTitles = showTitlesPref && showTitlesSinglePane
        let statusBarsOnTop = statusBarPosition == .top && separateStatusBarsPerPane
        let anyTopStatusBar = statusBarsOnTop && sessions.contains {
            iTermProfilePreferences.bool(forKey: KEY_SHOW_STATUS_BAR, inProfile: $0.profile ?? [:])
        }
        let shouldShowTitles = forceTitles || (showTitlesPref && sessions.count > 1) || anyTopStatusBar
        for session in sessions {
            guard let view = session.view else { continue }
            let shouldShowBottomStatusBar = separateStatusBarsPerPane &&
                !statusBarsOnTop &&
                iTermProfilePreferences.bool(forKey: KEY_SHOW_STATUS_BAR, inProfile: session.profile ?? [:])
            let changedTitle = view.setShowTitle(shouldShowTitles, adjustScrollView: !isTmuxTab)
            let changedBottom = view.setShowBottomStatusBar(shouldShowBottomStatusBar, adjustScrollView: !isTmuxTab)
            let changedToolbar = view.setToolbarItems(session.desiredToolbarItems)
            if changedTitle || changedBottom || changedToolbar {
                if !isTmuxTab {
                    if tab.fitSession(toCurrentViewSize: session) {
                        anyChange = true
                    }
                } else {
                    let size = tab.sessionSize(forViewSize: session)
                    if Int32(size.width) != session.columns || Int32(size.height) != session.rows {
                        anyChange = true
                    }
                }
            }
        }
        return anyChange
    }

    @objc(edgeForDirectionName:)
    static func edge(forDirectionName direction: String) -> NSNumber? {
        switch direction {
        case "left": return NSNumber(value: NSRectEdge.minX.rawValue)
        case "right": return NSNumber(value: NSRectEdge.maxX.rawValue)
        case "above": return NSNumber(value: NSRectEdge.minY.rawValue)
        case "below": return NSNumber(value: NSRectEdge.maxY.rawValue)
        default: return nil
        }
    }
}
