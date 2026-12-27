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

    // MARK: - Wave 18: Profile Name, Presets, Tab Color & Full Profile Application

    struct ProfileNameResolution: Equatable {
        let autoNameFormat: String?
        let profileName: String?
    }

    static func resolveProfileNameChange(
        newName: String?,
        existingAutoNameFormat: String?,
        existingProfileName: String?,
        hasIconOrTriggerNameOverride: Bool,
        isDivorced: Bool,
        overridesName: Bool,
        originalProfileName: String?,
        sharedProfileName: String?
    ) -> ProfileNameResolution {
        let isChangeToLocalName = isDivorced && overridesName
        let autoNameFormat: String?
        if isChangeToLocalName || !hasIconOrTriggerNameOverride {
            autoNameFormat = newName
        } else {
            autoNameFormat = existingAutoNameFormat ?? newName
        }
        let profileName: String?
        if !overridesName {
            profileName = originalProfileName
        } else {
            profileName = sharedProfileName ?? existingProfileName
        }
        return ProfileNameResolution(autoNameFormat: autoNameFormat, profileName: profileName)
    }

    static func shouldMarkTmuxTitleOutOfSync(
        isTmuxClient: Bool,
        currentProfileName: String?,
        newProfileName: String?
    ) -> Bool {
        guard isTmuxClient else {
            return false
        }
        guard let currentProfileName else {
            return true
        }
        return currentProfileName != newProfileName
    }

    static func shouldEnableCSIuForLibtickit(
        modifyOtherKeysSetting: Int32,
        profileWantsTickit: Bool
    ) -> Bool {
        return modifyOtherKeysSetting == -1 && profileWantsTickit
    }

    static func tmuxTabColorString(useTabColor: Bool, color: NSColor?) -> String {
        guard useTabColor, let color else {
            return iTermTmuxTabColorNone
        }
        return color.hexString()
    }

    static func presetUsesModes(_ preset: NSDictionary) -> Bool {
        return preset[KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX] != nil
    }

    @objc(tabColorInProfile:dark:)
    static func tabColor(inProfile profile: [AnyHashable: Any], dark: Bool) -> NSColor? {
        guard iTermProfilePreferences.bool(forTabColorKey: KEY_USE_TAB_COLOR, dark: dark, profile: profile) else {
            return nil
        }
        return iTermProfilePreferences.color(forTabColorKey: KEY_TAB_COLOR, dark: dark, profile: profile)
    }

    @objc(applyColorsFromPresetNamed:toSession:)
    static func applyColors(fromPresetNamed presetName: String, to session: PTYSession) {
        guard let settings = iTermColorPresets.preset(withName: presetName) else {
            return
        }
        let usesModes = presetUsesModes(settings as NSDictionary)
        for colorName in ProfileModel.colorKeys(withModes: usesModes) {
            if let colorDict = (settings as NSDictionary).iterm_presetColor(withName: colorName) {
                session.setSessionSpecificProfileValues([colorName: colorDict])
            }
        }
        session.setSessionSpecificProfileValues([
            KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: usesModes
        ])
    }

    @objc(handleProfileNameChangeTo:inSession:)
    func handleProfileNameChange(to name: String?, in session: PTYSession) {
        let scope = session.genericScope
        let overridesName = session.profileOverridesContainsKey(KEY_NAME)
        let hasIconOrTriggerOverride =
            scope.value(forVariableName: iTermVariableKeySessionIconName) != nil ||
            scope.value(forVariableName: iTermVariableKeySessionTriggerName) != nil
        let sharedProfileName: String? = (session.profile?[KEY_ORIGINAL_GUID] as? String).flatMap {
            ProfileModel.sharedInstance()?.bookmark(withGuid: $0)?[KEY_NAME] as? String
        }
        let resolved = Self.resolveProfileNameChange(
            newName: name,
            existingAutoNameFormat: scope.value(forVariableName: iTermVariableKeySessionAutoNameFormat) as? String,
            existingProfileName: scope.value(forVariableName: iTermVariableKeySessionProfileName) as? String,
            hasIconOrTriggerNameOverride: hasIconOrTriggerOverride,
            isDivorced: session.isDivorced,
            overridesName: overridesName,
            originalProfileName: session.originalProfile?[KEY_NAME] as? String,
            sharedProfileName: sharedProfileName
        )
        scope.setValuesFrom([
            iTermVariableKeySessionAutoNameFormat: resolved.autoNameFormat as Any? ?? NSNull(),
            iTermVariableKeySessionProfileName: resolved.profileName as Any? ?? NSNull()
        ])
    }

    @MainActor
    @objc(applyPreferencesFromAddressBookEntry:terminal:toSession:)
    func applyPreferences(
        _ aePrefs: [AnyHashable: Any]?,
        terminal: VT100Terminal?,
        to session: PTYSession
    ) {
        guard let aDict = aePrefs ?? ProfileModel.sharedInstance()?.defaultBookmark() else {
            DLog("uh oh! no default dict!")
            return
        }
        if aePrefs == nil {
            DLog("nil dict, use default")
        }
        DLog("\(session): set prefs to address book entry:\n\(aDict)")

        if Self.shouldMarkTmuxTitleOutOfSync(
            isTmuxClient: session.isTmuxClient,
            currentProfileName: session.profile?[KEY_NAME] as? String,
            newProfileName: aePrefs?[KEY_NAME] as? String
        ) {
            session.swiftState.tmuxMonitorCoordinator.tmuxTitleOutOfSync = true
        }

        session.loadColors(fromProfile: aDict)
        session.applyBackgroundImageProfile(aDict)
        session.backgroundImageMode = iTermBackgroundImageMode(
            rawValue: iTermProfilePreferences.unsignedInteger(forKey: KEY_BACKGROUND_IMAGE_MODE, inProfile: aDict)
        ) ?? .stretch

        let dark = NSApp.effectiveAppearance.it_isDark
        session.colorFgBgVariable = PTYSessionProfilePalette.colorFgBg(
            profile: aDict,
            keyProfile: session.profile,
            dark: dark
        )

        session.transparency = Float(iTermProfilePreferences.float(forKey: KEY_TRANSPARENCY, inProfile: aDict))
        session.setTransparencyAffectsOnlyDefaultBackgroundColorFlag(
            iTermProfilePreferences.bool(
                forKey: KEY_TRANSPARENCY_AFFECTS_ONLY_DEFAULT_BACKGROUND_COLOR,
                inProfile: aDict
            )
        )

        session.applyProfileTypography(aDict)

        let currentTab = session.delegate?.parentWindow()?.currentTab()
        if currentTab == nil || session.delegate?.sessionBelongsToVisibleTab() == true {
            session.delegate?.recheckBlur()
        }

        session.textview?.applySelectionAndGlyphProfile(aDict)
        let encoding = iTermProfilePreferences.unsignedInteger(forKey: KEY_CHARACTER_ENCODING, inProfile: aDict)
        let termVariable = iTermProfilePreferences.string(forKey: KEY_TERMINAL_TYPE, inProfile: aDict)
        let unicodeVersion = iTermProfilePreferences.integer(forKey: KEY_UNICODE_VERSION, inProfile: aDict)
        session.applyProfileEncoding(
            encoding,
            termVariable: termVariable,
            unicodeVersion: unicodeVersion,
            terminal: terminal
        )
        terminal?.answerBackString = iTermProfilePreferences.string(forKey: KEY_ANSWERBACK_STRING, inProfile: aDict) ?? ""
        applyBehavior(aDict, to: session)
        session.applyTerminalModes(from: aDict, terminal: terminal)
        session.applyProfileDecorations(aDict)
        applyLabels(aDict, to: session)
        session.ensureAutomaticProfileSwitchingContext()
        refreshBadge(in: session)

        session.setFontTable(
            FontTable.fontTable(forProfile: aDict),
            horizontalSpacing: CGFloat(iTermProfilePreferences.float(forKey: KEY_HORIZONTAL_SPACING, inProfile: aDict)),
            verticalSpacing: CGFloat(iTermProfilePreferences.float(forKey: KEY_VERTICAL_SPACING, inProfile: aDict))
        )

        session.updateSessionHotkey(forProfile: aDict)
        session.delegate?.realParentWindow()?.invalidateRestorableState()

        let modifyOtherKeys = session.screen.terminalSendModifiers?[4].int32Value ?? 0
        if Self.shouldEnableCSIuForLibtickit(
            modifyOtherKeysSetting: modifyOtherKeys,
            profileWantsTickit: iTermProfilePreferences.bool(forKey: KEY_USE_LIBTICKIT_PROTOCOL, inProfile: aDict)
        ) {
            session.sessionKeyMappingMode = .csIu
        }

        if session.isTmuxClient {
            let screenDark = session.screen.colorMap.darkMode
            let useTabColor = iTermProfilePreferences.bool(forTabColorKey: KEY_USE_TAB_COLOR, dark: screenDark, profile: aDict)
            let tabColorDict = useTabColor
                ? iTermProfilePreferences.object(forTabColorKey: KEY_TAB_COLOR, dark: screenDark, profile: aDict)
                : nil
            let tabColor = tabColorDict.flatMap { ITAddressBookMgr.decodeColor($0) }
            session.tmuxController?.setTabColorString(
                Self.tmuxTabColorString(useTabColor: useTabColor, color: tabColor),
                forWindowPane: session.tmuxPane
            )
        }

        session.swiftState.geometryAndBindingsCoordinator.updateBindings(fromProfile: aDict)
        let graphics = session.swiftState.focusAndGraphicCoordinator
        session.delegate?.sessionDidChangeGraphic(
            session,
            shouldShow: graphics.shouldShowTabGraphic(forProfile: aDict),
            image: graphics.tabGraphic(forProfile: aDict)
        )
        session.delegate?.sessionUpdateMetalAllowed()
        session.profileNameDidChange(to: session.profile?[KEY_NAME] as? String ?? "")
        session.view?.title?.updateLockButton()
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
        SessionEditorCoordinator.refresh(self)
    }
}
