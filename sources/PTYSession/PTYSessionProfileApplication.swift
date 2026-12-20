import AppKit

// Imported NS_ENUM initializers accept unknown raw values from old or
// externally edited profiles. Only apply options supported by this build.
private func profileChoice<T: RawRepresentable>(_ raw: T.RawValue, among choices: [T], fallback: T) -> T
    where T.RawValue: Equatable {
    choices.first { $0.rawValue == raw } ?? fallback
}

/// Live profile settings that outlast an individual shared or session profile.
@objc final class PTYSessionProfileApplication: NSObject {
    typealias Profile = PTYSessionProfileOverrides.Profile
    @objc private(set) var badge: iTermSwiftyString?
    private var subtitleExpression: iTermSwiftyString?
    @objc var subtitle: String? {
        subtitleExpression?.evaluatedString?.replacingOccurrences(of: "\n", with: " ")
    }

    private var appliedPaneDefaults = false

    @objc(applyBehavior:toSession:)
    func applyBehavior(_ profile: Profile, to session: PTYSession) {
        func flag(_ key: String) -> Bool { iTermProfilePreferences.bool(forKey: key, inProfile: profile) }
        session.antiIdleCode = CChar(truncatingIfNeeded: iTermProfilePreferences.int(forKey: KEY_IDLE_CODE, inProfile: profile))
        session.antiIdlePeriod = iTermProfilePreferences.double(forKey: KEY_IDLE_PERIOD, inProfile: profile)
        session.antiIdle = flag(KEY_SEND_CODE_WHEN_IDLE)
        // Lock and buffering are runtime choices after the first profile load.
        if !appliedPaneDefaults {
            appliedPaneDefaults = true
            session.locked = flag(KEY_DEFAULT_PANE_LOCKED)
            session.swiftState.inputQueueCoordinator.buffering = flag(KEY_BUFFER_BY_DEFAULT)
        }
        let action = iTermProfilePreferences.unsignedInteger(forKey: KEY_SESSION_END_ACTION, inProfile: profile)
        session.endAction = profileChoice(action, among: [.close, .restart], fallback: .default)
        session.treatAmbiguousWidthAsDoubleWidth = flag(KEY_AMBIGUOUS_DOUBLE_WIDTH)
        session.setMouseReportingEnabled(flag(KEY_XTERM_MOUSE_REPORTING))
        session.xtermMouseReportingAllowMouseWheel = flag(KEY_XTERM_MOUSE_REPORTING_ALLOW_MOUSE_WHEEL)
        session.xtermMouseReportingAllowClicksAndDrags = flag(KEY_XTERM_MOUSE_REPORTING_ALLOW_CLICKS_AND_DRAGS)
    }

    @objc(applyLabels:toSession:)
    func applyLabels(_ profile: Profile, to session: PTYSession) {
        let format = iTermProfilePreferences.string(forKey: KEY_BADGE_FORMAT, inProfile: profile) ?? ""
        setBadgeFormat(format, in: session)
        let subtitle = iTermProfilePreferences.string(forKey: KEY_SUBTITLE, inProfile: profile) ?? ""
        guard subtitleExpression?.swiftyString != subtitle else { return }
        if subtitleExpression == nil {
            // Publish the expression before the delegate first reads its value.
            subtitleExpression = iTermSwiftyString(string: "", scope: session.genericScope,
                                                   sideEffectsAllowed: false) { [weak session] value, error in
                if let error { return "🐞 \(error.localizedDescription)" }
                if let session { session.delegate?.sessionSubtitleDidChange(session) }
                return value
            }
        }
        subtitleExpression?.swiftyString = subtitle
    }

    private func setBadgeFormat(_ format: String, in session: PTYSession) {
        guard badge?.swiftyString != format else { return }
        badge?.invalidate()
        badge = iTermSwiftyString(string: format, scope: session.genericScope,
                                  sideEffectsAllowed: false) { [weak session] value, error in
            if let error { return "🐞 \(error.localizedDescription)" }
            if let session { Self.publishBadge(value as? String, in: session) }
            return value
        }
    }

    private static func publishBadge(_ value: String?, in session: PTYSession) {
        session.textview?.setBadgeLabel(value)
        session.genericScope.setValue(value, forVariableNamed: iTermVariableKeySessionBadge)
    }

    @objc(refreshBadgeInSession:)
    func refreshBadge(in session: PTYSession) {
        session.textview?.setBadgeLabel("")
        if session.checkForCyclesInSwiftyStrings() {
            setBadgeFormat("[Cycle detected]", in: session)
        } else {
            Self.publishBadge(badge?.evaluatedString, in: session)
        }
    }
}

extension PTYSession {
    @objc(applyProfileTypography:)
    func applyProfileTypography(_ profile: [AnyHashable: Any]) {
        func flag(_ key: String) -> Bool { iTermProfilePreferences.bool(forKey: key, inProfile: profile) }
        func integer(_ key: String) -> Int { iTermProfilePreferences.integer(forKey: key, inProfile: profile) }

        useBoldFont = flag(KEY_USE_BOLD_FONT)
        thinStrokes = profileChoice(integer(KEY_THIN_STROKES),
                                    among: [.never, .retinaDarkBackgroundsOnly, .darkBackgroundsOnly, .always],
                                    fallback: .retinaOnly)
        asciiLigatures = flag(KEY_ASCII_LIGATURES)
        nonAsciiLigatures = flag(KEY_NON_ASCII_LIGATURES)
        let dark = screen.colorMap.darkMode
        textview?.setUseBoldColor(iTermProfilePreferences.bool(forColorKey: KEY_USE_BOLD_COLOR,
                                                                dark: dark, profile: profile),
                                  brighten: iTermProfilePreferences.bool(forColorKey: KEY_BRIGHTEN_BOLD_TEXT,
                                                                         dark: dark, profile: profile))
        useItalicFont = flag(KEY_USE_ITALIC_FONT)
        let rawType = cursorTypeOverride?.intValue ?? integer(KEY_CURSOR_TYPE)
        let type: ITermCursorType = profileChoice(rawType, among: [.CURSOR_UNDERLINE, .CURSOR_VERTICAL, .CURSOR_DEFAULT],
                                                   fallback: .CURSOR_BOX)
        textview?.applyCursorProfile(profile, type: type)
    }

    @objc(applyTerminalModesFromProfile:terminal:)
    func applyTerminalModes(from profile: [AnyHashable: Any], terminal: VT100Terminal?) {
        guard let terminal else { return }
        func flag(_ key: String) -> Bool { iTermProfilePreferences.bool(forKey: key, inProfile: profile) }
        terminal.setDisableSmcupRmcup(flag(KEY_DISABLE_SMCUP_RMCUP))
        // The immutable screen snapshot may lag behind the joined terminal.
        let wasAllowed = terminal.allowPasteBracketing
        terminal.allowPasteBracketing = flag(KEY_ALLOW_PASTE_BRACKETING)
        if wasAllowed && !terminal.allowPasteBracketing {
            terminal.bracketedPasteMode = false
        }
        terminal.allowKeypadMode = flag(KEY_APPLICATION_KEYPAD_ALLOWED)
    }

    @objc(applyProfileDecorations:)
    func applyProfileDecorations(_ profile: [AnyHashable: Any]) {
        func flag(_ key: String) -> Bool { iTermProfilePreferences.bool(forKey: key, inProfile: profile) }
        func number(_ key: String) -> CGFloat { iTermProfilePreferences.float(forKey: key, inProfile: profile) }
        func string(_ key: String) -> String? { iTermProfilePreferences.string(forKey: key, inProfile: profile) }

        view?.enableProgressBars = flag(KEY_ENABLE_PROGRESS_BARS)
        view?.progressBarHeight = number(KEY_PROGRESS_BAR_HEIGHT)
        view?.progressBarColorScheme = string(KEY_PROGRESS_BAR_COLOR_SCHEME)
        let enabled = flag(KEY_SHOW_STATUS_BAR)
        swiftState.statusBarCoordinator.apply(profile: profile, enabled: enabled)
        swiftState.tmuxMonitorCoordinator.setStatusBarMonitorActive(enabled)
        let fraction = NSSize(width: number(KEY_BADGE_MAX_WIDTH), height: number(KEY_BADGE_MAX_HEIGHT))
        swiftState.interactionCoordinator.updateBadge(fontName: string(KEY_BADGE_FONT), sizeFraction: fraction)
    }

    @objc(applyFontTable:horizontalSpacing:verticalSpacing:)
    func applyFontTable(_ table: FontTable, horizontalSpacing: CGFloat, verticalSpacing: CGFloat) {
        // Re-fitting every pane on a global reload can repeatedly shrink a
        // window when tabs have different split layouts and rounding errors.
        if let textview,
           textview.fontTable.isEqual(table),
           textview.horizontalSpacing == horizontalSpacing,
           textview.verticalSpacing == verticalSpacing {
            return
        }
        DLog("Changing font table to \(table) spacing \(horizontalSpacing) x \(verticalSpacing)")
        textview?.setFontTable(table, horizontalSpacing: horizontalSpacing, verticalSpacing: verticalSpacing)
        delegate?.sessionDidChangeFontSize(self,
                                           adjustWindow: !swiftState.geometryAndBindingsCoordinator.windowAdjustmentDisabled)
        existingComposerManager?.updateFont()
        view?.title?.invalidateTitleFont()
        view?.updateTrackingAreas()
    }

    @objc(applyFontSizeDirection:)
    func applyFontSizeDirection(_ direction: Int32) {
        let table: FontTable
        let horizontal: CGFloat
        let vertical: CGFloat
        if direction == 0 {
            let original = originalProfile ?? justProfile
            table = FontTable.fontTable(forProfile: original)
            horizontal = iTermProfilePreferences.double(forKey: KEY_HORIZONTAL_SPACING, inProfile: original)
            vertical = iTermProfilePreferences.double(forKey: KEY_VERTICAL_SPACING, inProfile: original)
        } else {
            guard let textview else { return }
            table = textview.fontTable.fontTable(grownBy: CGFloat(direction))
            horizontal = textview.horizontalSpacing
            vertical = textview.verticalSpacing
        }
        setFontTable(table, horizontalSpacing: horizontal, verticalSpacing: vertical)
        guard direction != 0 || isDivorced else { return }

        // Use the same atomic session-model patch as any other local edit.
        setSessionSpecificProfileValues([
            KEY_NORMAL_FONT: table.asciiFont.font.stringValue,
            KEY_NON_ASCII_FONT: table.defaultNonASCIIFont?.font.stringValue as Any? ?? NSNull(),
            KEY_FONT_CONFIG: table.configString as Any? ?? NSNull()
        ])
        let panel = PreferencePanel.sessionsInstance()
        if panel.windowIfLoaded?.isVisible == true {
            panel.underlyingProfileDidChange()
        }
    }
}
