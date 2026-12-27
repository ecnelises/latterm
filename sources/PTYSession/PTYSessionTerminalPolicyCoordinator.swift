//
//  PTYSessionTerminalPolicyCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 7) to isolate unicode version validation,
//  output suppression, bell activation, shell/uname resolution, key-reporting
//  mode transitions, and alternate-screen variable syncing.
//

import Cocoa
import Darwin

@objc final class PTYSessionTerminalPolicyCoordinator: NSObject {
    private static let minimumUnicodeVersion = 8
    private static let maximumUnicodeVersion = 9

    private weak var session: PTYSession?

    @objc var unicodeVersion: Int = 0
    @objc private(set) var suppressAllOutput: Bool = false

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - Pure Policy Helpers

    static func validatedUnicodeVersion(
        _ requested: Int,
        defaultVersion: Int,
        currentProfileVersion: Int
    ) -> Int? {
        let candidate = (requested == 0) ? defaultVersion : requested
        guard candidate >= minimumUnicodeVersion && candidate <= maximumUnicodeVersion else {
            return nil
        }
        guard candidate != currentProfileVersion else {
            return nil
        }
        return candidate
    }

    static func bestGuessUserShell(
        withPath: Bool,
        customShell: String?,
        variableShell: String?,
        openDirectoryShell: String?
    ) -> String {
        if withPath {
            return customShell ?? openDirectoryShell ?? "/bin/zsh"
        }
        let full = (variableShell as NSString?)?.lastPathComponent
            ?? customShell
            ?? (openDirectoryShell as NSString?)?.lastPathComponent
            ?? "zsh"
        return (full as NSString).lastPathComponent
    }

    static func stringValue(from value: Any?) -> String? {
        guard let value else {
            return nil
        }
        if let str = value as? String {
            return str
        }
        if let obj = value as? NSObject, obj.responds(to: #selector(getter: NSNumber.stringValue)) {
            return (obj.perform(#selector(getter: NSNumber.stringValue))?.takeUnretainedValue() as? String)
        }
        return nil
    }

    static func keyMappingModeForModifyOtherKeys(
        allowed: Bool,
        terminalKeyReportingFlags: VT100TerminalKeyReportingFlags,
        modifyOtherKeysMode: Int32
    ) -> iTermKeyMappingMode? {
        guard terminalKeyReportingFlags.rawValue == 0, allowed else {
            return nil
        }
        if modifyOtherKeysMode == 1 {
            return .modifyOtherKeys1
        }
        if modifyOtherKeysMode == 2 {
            return .modifyOtherKeys2
        }
        return .standard
    }

    static func keyMappingModeForKeyReportingFlags(
        allowed: Bool,
        flags: VT100TerminalKeyReportingFlags,
        profileWantsTickit: Bool
    ) -> iTermKeyMappingMode? {
        guard allowed, flags.rawValue != 0 else {
            return nil
        }
        if flags.contains(.disambiguateEscape) || profileWantsTickit {
            return .csIu
        }
        return .standard
    }

    // MARK: - Output Suppression & Bell

    @objc(updateSuppressAllOutput:)
    func updateSuppressAllOutput(_ suppress: Bool) {
        suppressAllOutput = suppress
        session?.setScreenSuppressAllOutput(suppress)
    }

    @objc func resumeOutputIfNeeded() {
        guard suppressAllOutput else {
            return
        }
        updateSuppressAllOutput(false)
        session?.notifyBellMonitorDidResumeOutput()
    }

    @objc(screenActivateBellAudibly:visibly:showIndicator:quell:)
    func screenActivateBellAudibly(
        _ audibleBell: Bool,
        visibly flashBell: Bool,
        showIndicator showBellIndicator: Bool,
        quell: Bool
    ) {
        guard let session else {
            return
        }
        let currentCount = (session.genericScope.value(forVariableName: iTermVariableKeySessionBellCount) as? NSNumber)?.intValue ?? 0
        session.genericScope.setValue(NSNumber(value: currentCount + 1), forVariableNamed: iTermVariableKeySessionBellCount)
        if session.bellMonitorShouldIgnoreAudible(audibleBell, visible: flashBell) {
            return
        }
        if session.hasBellReceivedTrigger {
            session.fireBellReceivedTrigger()
        }
        var notified = false
        if !quell {
            if audibleBell {
                notified = true
                MainActor.assumeIsolated {
                    NSSound.beep()
                }
            }
            if showBellIndicator {
                notified = true
                session.bell = true
            }
            if flashBell {
                notified = true
                session.flashBellIndicator()
            }
        }
        if let parentWindow = session.delegate?.realParentWindow(),
           parentWindow.incrementBadge() {
            notified = true
        }
        if notified && iTermAdvancedSettingsModel.bounceOnInactiveBell() {
            MainActor.assumeIsolated {
                if !NSApp.isActive {
                    NSApp.requestUserAttention(.criticalRequest)
                }
            }
        }
    }

    // MARK: - Profile & Screen Policies

    @objc func profileName() -> String? {
        guard let profile = session?.profile else {
            return nil
        }
        let guid = (profile[KEY_ORIGINAL_GUID] as? String) ?? (profile[KEY_GUID] as? String)
        if let guid, let bookmark = ProfileModel.sharedInstance()?.bookmark(withGuid: guid) {
            return bookmark[KEY_NAME] as? String
        }
        return profile[KEY_NAME] as? String
    }

    @objc func screenAllowTitleSetting() -> Bool {
        guard let value = session?.profile?[KEY_ALLOW_TITLE_SETTING] as? NSNumber else {
            return true
        }
        return value.boolValue
    }

    @objc func screenShouldReduceFlicker() -> Bool {
        guard let profile = session?.profile else {
            return false
        }
        return iTermProfilePreferences.bool(forKey: KEY_REDUCE_FLICKER, inProfile: profile)
    }

    @objc(screenSetUnicodeVersion:)
    func screenSetUnicodeVersion(_ requestedVersion: Int) {
        guard let session, let profile = session.profile else {
            return
        }
        let defaultVersion = (iTermProfilePreferences.defaultObject(forKey: KEY_UNICODE_VERSION) as? NSNumber)?.intValue ?? Self.minimumUnicodeVersion
        let currentVersion = iTermProfilePreferences.integer(forKey: KEY_UNICODE_VERSION, inProfile: profile)
        if let validated = Self.validatedUnicodeVersion(
            requestedVersion,
            defaultVersion: defaultVersion,
            currentProfileVersion: currentVersion
        ) {
            session.setSessionSpecificProfileValues([KEY_UNICODE_VERSION: NSNumber(value: validated)])
        }
    }

    // MARK: - Shell & Host Metadata

    @objc(screenDidDetectShell:)
    func screenDidDetectShell(_ shell: String?) {
        guard let session else {
            return
        }
        if let name = session.currentHost?.usernameAndHostname, let shell {
            session.hostnameToShell?[name] = shell
        }
        if let shell {
            session.genericScope.setValue(shell, forVariableNamed: iTermVariableKeyShell)
        }
    }

    @objc(bestGuessAtUserShellWithPath:)
    func bestGuessAtUserShell(withPath: Bool) -> String {
        let customShell = session?.profile.flatMap { ITAddressBookMgr.customShell(forProfile: $0) }
        let variableShell = session?.genericScope.value(forVariableName: iTermVariableKeyShell) as? String
        let openDirShell = iTermOpenDirectory.userShell()
        return Self.bestGuessUserShell(
            withPath: withPath,
            customShell: customShell,
            variableShell: variableShell,
            openDirectoryShell: openDirShell
        )
    }

    @objc func bestGuessAtUName() -> String {
        if session?.currentHost?.usernameAndHostname != nil,
           let conductorName = session?.conductorUName {
            return conductorName
        }
        var info = utsname()
        guard uname(&info) == 0 else {
            return "Darwin"
        }
        let capacity = MemoryLayout.size(ofValue: info.sysname)
        return withUnsafePointer(to: &info.sysname) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }

    // MARK: - Key Reporting Mode & Variables

    @objc func screenSendModifiersDidChange() {
        guard let session, let profile = session.profile else {
            return
        }
        let allowed = iTermProfilePreferences.bool(forKey: KEY_ALLOW_MODIFY_OTHER_KEYS, inProfile: profile)
        if let mode = Self.keyMappingModeForModifyOtherKeys(
            allowed: allowed,
            terminalKeyReportingFlags: session.screenTerminalKeyReportingFlags,
            modifyOtherKeysMode: session.screenModifyOtherKeysMode
        ) {
            session.sessionKeyMappingMode = mode
        }
    }

    @objc(screenKeyReportingFlagsDidChange:)
    func screenKeyReportingFlagsDidChange(_ wholeValueReplaced: Bool) {
        guard let session else {
            return
        }
        session.recordKeyReportingFlagsDidChange(withWholeValueReplaced: wholeValueReplaced)
        guard let profile = session.profile else {
            return
        }
        let allowed = iTermProfilePreferences.bool(forKey: KEY_ALLOW_MODIFY_OTHER_KEYS, inProfile: profile)
        guard allowed else {
            return
        }
        let flags = session.screenTerminalKeyReportingFlags
        if flags.rawValue == 0 {
            screenSendModifiersDidChange()
            return
        }
        session.naggingController.dismissKeyReportingModeOffer()
        let wantsTickit = iTermProfilePreferences.bool(forKey: KEY_USE_LIBTICKIT_PROTOCOL, inProfile: profile)
        if let mode = Self.keyMappingModeForKeyReportingFlags(
            allowed: allowed,
            flags: flags,
            profileWantsTickit: wantsTickit
        ) {
            session.sessionKeyMappingMode = mode
        }
    }

    @objc(screenReportKeyUpDidChange:)
    func screenReportKeyUpDidChange(_ reportKeyUp: Bool) {
        session?.sessionKeyMappingMode = reportKeyUp ? .raw : .standard
    }

    @objc(stringValueOfVariable:)
    func stringValue(ofVariable name: String?) -> String? {
        guard let name, let session else {
            return nil
        }
        return Self.stringValue(from: session.genericScope.value(forVariableName: name))
    }

    @objc(screenSoftAlternateScreenModeDidChangeTo:showingAltScreen:)
    func screenSoftAlternateScreenModeDidChange(to enabled: Bool, showingAltScreen showing: Bool) {
        guard let session else {
            return
        }
        session.textview?.marginColorAllowed = showing
        MainActor.assumeIsolated {
            session.processInfoProvider?.setNeedsUpdate(true)
        }
        session.swiftState.tmuxMonitorCoordinator.tmuxForegroundJobMonitor()?.updateOnce()
        session.genericScope.setValue(NSNumber(value: showing), forVariableNamed: iTermVariableKeySessionShowingAlternateScreen)
    }

    // MARK: - Shell Command Formatting & Foreground Job Sanitization

    @objc(formattedShellCommand:inDirectory:onHost:asUser:)
    static func formattedShellCommand(
        _ command: String,
        inDirectory directory: String?,
        onHost hostname: String?,
        asUser username: String?
    ) -> String {
        let escapedDirectory = (directory as NSString?)?.withEscapedShellCharacters(includingNewlines: true) ?? ""
        if let hostname {
            let hostSpec = username.map { "\($0)@\(hostname)" } ?? hostname
            let remoteCommand = !escapedDirectory.isEmpty ? "cd \(escapedDirectory) && \(command)" : command
            let escapedHost = (hostSpec as NSString).withEscapedShellCharacters(includingNewlines: true)
            let escapedRemote = (remoteCommand as NSString).withEscapedShellCharacters(includingNewlines: true)
            return "ssh \(escapedHost) \(escapedRemote)\n"
        }
        if !escapedDirectory.isEmpty {
            return "cd \(escapedDirectory) && \(command)\n"
        }
        return "\(command)\n"
    }

    @objc(sanitizedForegroundJobForDisplayName:displayArgv0:deepestName:launchCommand:)
    static func sanitizedForegroundJob(
        displayName: String?,
        displayArgv0: String?,
        deepestName: String?,
        launchCommand: String?
    ) -> PTYSessionSanitizedForegroundJob {
        let launchBasename = (launchCommand as NSString?)?.lastPathComponent
        var name = displayName
        var processTitle = displayArgv0 ?? name
        if name == "iTermServer" && launchBasename != "iTermServer" {
            name = launchBasename
            processTitle = name
        }
        var deepest = deepestName
        if deepest == "iTermServer" && launchBasename != "iTermServer" {
            deepest = launchBasename
        }
        return PTYSessionSanitizedForegroundJob(
            jobName: name,
            processTitle: processTitle,
            deepestJobName: deepest
        )
    }

    // MARK: - Validation, File URL & Capabilities

    @objc(allProfilePropertiesLegal:)
    static func allProfilePropertiesLegal(_ dict: [AnyHashable: Any]) -> Bool {
        for (key, value) in dict {
            guard let stringKey = key as? String,
                  iTermProfilePreferences.valueIsLegal(value, forKey: stringKey) else {
                return false
            }
        }
        return true
    }

    @objc(validatedBadgeFormatForBase64:encoding:scope:)
    static func validatedBadgeFormat(
        base64: String,
        encoding: UInt,
        scope: iTermVariableScope
    ) -> PTYSessionBadgeFormatValidation {
        guard let decoded = (base64 as NSString).byBase64DecodingString(withEncoding: encoding) else {
            return PTYSessionBadgeFormatValidation(decodedFormat: nil, rejectedForFunctionCall: false)
        }
        let parsed = iTermExpressionParser.parsedExpression(withInterpolatedString: decoded, scope: scope)
        if parsed?.containsAnyFunctionCall() == true {
            return PTYSessionBadgeFormatValidation(decodedFormat: decoded, rejectedForFunctionCall: true)
        }
        return PTYSessionBadgeFormatValidation(decodedFormat: decoded, rejectedForFunctionCall: false)
    }

    @objc(fileURLForHostname:username:path:)
    static func fileURL(hostname: String?, username: String?, path: String?) -> URL? {
        var components = URLComponents()
        components.scheme = "file"
        components.host = hostname
        components.user = username
        if let path {
            components.path = path
        }
        return components.url
    }

    @objc(capabilitiesWithClipboardAccessAllowed:treatAmbiguousWidthAsDoubleWidth:unicodeVersion:)
    static func capabilities(
        clipboardAccessAllowed: Bool,
        treatAmbiguousWidthAsDoubleWidth: Bool,
        unicodeVersion: Int
    ) -> VT100Capabilities {
        VT100OutputMakeCapabilities(
            true, true, clipboardAccessAllowed, true, true, true, true, true, true,
            treatAmbiguousWidthAsDoubleWidth, UInt32(max(0, unicodeVersion)),
            true, true, true, true, true, false, true, true, true, true, true, true
        )
    }

    // MARK: - Wave 13 Pure Policies

    @objc(supportsOSC52WithAllowClipboardAccess:hasExplicitPreference:suppressDeniedWarning:)
    static func supportsOSC52(
        allowClipboardAccess: Bool,
        hasExplicitPreference: Bool,
        suppressDeniedWarning: Bool
    ) -> Bool {
        if allowClipboardAccess {
            DLog("Clipboard access allowed")
            return true
        }
        if hasExplicitPreference {
            DLog("Clipboard access explicitly denied")
            return false
        }
        if suppressDeniedWarning {
            DLog("Clipboard access implicitly denied and prompt disabled")
            return false
        }
        DLog("Claim to support osc52 but will actually prompt")
        return true
    }

    @objc static func supportsOSC52FromDefaults() -> Bool {
        supportsOSC52(
            allowClipboardAccess: iTermPreferences.bool(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal),
            hasExplicitPreference: iTermUserDefaults.userDefaults().object(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal) != nil,
            suppressDeniedWarning: iTermAdvancedSettingsModel.noSyncSuppressClipboardAccessDeniedWarning()
        )
    }

    @objc(clearScrollbackAllowedWithShouldAsk:preventEscapeSequenceFromClearingHistory:)
    static func clearScrollbackAllowed(
        shouldAsk: Bool,
        preventEscapeSequenceFromClearingHistory: NSNumber?
    ) -> Bool {
        if shouldAsk {
            return false
        }
        guard let prevent = preventEscapeSequenceFromClearingHistory else {
            return false
        }
        return !prevent.boolValue
    }

    @objc(xtermMouseReportingAllowedWithMouseReportingAllowed:softAlternateScreenMode:restrictToAlternateScreen:)
    static func xtermMouseReportingAllowed(
        mouseReportingAllowed: Bool,
        softAlternateScreenMode: Bool,
        restrictToAlternateScreen: Bool
    ) -> Bool {
        guard mouseReportingAllowed else {
            return false
        }
        if !softAlternateScreenMode {
            return !restrictToAlternateScreen
        }
        return true
    }

    @objc(shouldSendEscPrefixForModifierFlags:leftOptionKey:rightOptionKey:)
    static func shouldSendEscPrefix(
        modifierFlags: UInt32,
        leftOptionKey: iTermOptionKeyBehavior,
        rightOptionKey: iTermOptionKeyBehavior
    ) -> Bool {
        let optionMask = UInt32(NSEvent.ModifierFlags.option.rawValue)
        let leftAltMask: UInt32 = 0x000020 | optionMask
        let rightAltMask: UInt32 = 0x000040 | optionMask
        if leftOptionKey == .OPT_ESC &&
            (modifierFlags == optionMask || (modifierFlags & leftAltMask) == leftAltMask) {
            return true
        }
        if rightOptionKey == .OPT_ESC && (modifierFlags & rightAltMask) == rightAltMask {
            return true
        }
        return false
    }

    @objc(sessionsAreCompatibleWithLHSTmuxMode:lhsTmuxController:rhsTmuxMode:rhsTmuxController:)
    static func sessionsAreCompatible(
        lhsTmuxMode: PTYSessionTmuxMode,
        lhsTmuxController: AnyObject?,
        rhsTmuxMode: PTYSessionTmuxMode,
        rhsTmuxController: AnyObject?
    ) -> Bool {
        if lhsTmuxMode != TMUX_CLIENT && rhsTmuxMode != TMUX_CLIENT {
            return true
        }
        if lhsTmuxMode == TMUX_CLIENT && rhsTmuxMode == TMUX_CLIENT {
            return lhsTmuxController === rhsTmuxController
        }
        return false
    }

    @objc(canMoveToBackgroundWithSynthetic:locked:exited:isTmuxClient:hasDelegate:layoutLocked:)
    static func canMoveToBackground(
        synthetic: Bool,
        locked: Bool,
        exited: Bool,
        isTmuxClient: Bool,
        hasDelegate: Bool,
        layoutLocked: Bool
    ) -> Bool {
        !synthetic && !locked && !exited && !isTmuxClient && hasDelegate && !layoutLocked
    }

    @objc(formattedSessionIDWithWindowNumber:tabNumber:paneNumber:guid:)
    static func formattedSessionID(
        windowNumber: Int32,
        tabNumber: Int32,
        paneNumber: UInt,
        guid: String
    ) -> String {
        "w\(windowNumber)t\(tabNumber)p\(paneNumber):\(guid)"
    }

    // MARK: - Wave 16 Pure Policies

    static func decodedBackgroundImagePath(
        fromBase64 originalFilename: String,
        fileExists: (String) -> Bool
    ) -> String? {
        guard let decoded = (originalFilename as NSString)
            .byBase64DecodingString(withEncoding: String.Encoding.utf8.rawValue)?
            .trimmingTrailingCharacters(from: .whitespacesAndNewlines) else {
            return nil
        }
        if !decoded.isEmpty && !fileExists(decoded) {
            DLog("file \(decoded) does not exist")
            return nil
        }
        return decoded
    }

    @objc(decodedBackgroundImagePathFromBase64:)
    static func decodedBackgroundImagePath(fromBase64 originalFilename: String) -> String? {
        decodedBackgroundImagePath(fromBase64: originalFilename) { path in
            FileManager.default.fileExists(atPath: path)
        }
    }

    @objc(effectivePIDUpdateWithExited:effectiveShellPID:conductorFraming:conductorFramedPID:currentEffectiveRootPID:)
    static func effectivePIDUpdate(
        exited: Bool,
        effectiveShellPID: Int32,
        conductorFraming: Bool,
        conductorFramedPID: NSNumber?,
        currentEffectiveRootPID: Any?
    ) -> PTYSessionEffectivePIDUpdate {
        guard !exited else {
            return PTYSessionEffectivePIDUpdate(childPID: nil, effectiveRootPID: nil, rootPIDChanged: false)
        }
        let childPID = effectiveShellPID > 0 ? NSNumber(value: effectiveShellPID) : nil
        let effectiveRootPID: NSNumber?
        if conductorFraming {
            effectiveRootPID = conductorFramedPID
        } else if effectiveShellPID > 0 {
            effectiveRootPID = NSNumber(value: effectiveShellPID)
        } else {
            effectiveRootPID = currentEffectiveRootPID as? NSNumber
        }
        let changed = !NSObject.object(currentEffectiveRootPID as? NSObject, isEqualTo: effectiveRootPID)
        return PTYSessionEffectivePIDUpdate(
            childPID: childPID,
            effectiveRootPID: effectiveRootPID,
            rootPIDChanged: changed
        )
    }

    static func resolvedProfile(
        named name: String?,
        bookmarkWithName: (String) -> [AnyHashable: Any]?,
        defaultBookmark: () -> [AnyHashable: Any]?
    ) -> [AnyHashable: Any]? {
        if let name, !name.isEmpty {
            return bookmarkWithName(name)
        }
        return defaultBookmark()
    }

    @objc(resolvedProfileForName:)
    static func resolvedProfile(forName name: String?) -> [AnyHashable: Any]? {
        let model = ProfileModel.sharedInstance()
        return resolvedProfile(
            named: name,
            bookmarkWithName: { model?.bookmark(withName: $0) },
            defaultBookmark: { model?.defaultBookmark() }
        )
    }

    @objc(shouldConfirmBase64DownloadWithSameDownload:preconfirmed:status:)
    static func shouldConfirmBase64Download(
        isSameDownload: Bool,
        preconfirmed: Bool,
        status: TransferrableFileStatus
    ) -> Bool {
        isSameDownload && !preconfirmed && status == .transferring
    }

    // MARK: - Wave 18: Process Tree, Foreground Job & Ancestors

    static let builtInIgnoredJobs: [String] = ["login", "iTerm2", "ShellLauncher"]

    static func jobsToIgnore(profileJobs: [String]?) -> Set<String> {
        var result = Set(builtInIgnoredJobs)
        if let profileJobs {
            result.formUnion(profileJobs)
        }
        return result
    }

    static func isProcessTrivial(
        name: String?,
        commandLine: String?,
        pid: pid_t,
        parentPID: pid_t,
        shellPID: pid_t,
        launchCommand: String?,
        customShell: String?,
        ignoredJobs: Set<String>
    ) -> Bool {
        if let name, ignoredJobs.contains(name) {
            return true
        }
        if commandLine?.hasPrefix("-") == true {
            return true
        }
        guard let launchCommand else {
            return false
        }
        if PTYSessionArrangementProgram.usesShellLauncher(launchCommand, customShell: customShell) {
            return parentPID == shellPID
        }
        return pid == shellPID
    }

    static func levelsToSkipForShellProcess(named name: String?) -> Int {
        return name == "login" ? 1 : 0
    }

    static func childJobNameTuples(from processes: [iTermProcessInfo]) -> [iTermTuple<NSString, NSString>] {
        return processes.compactMap { info -> iTermTuple<NSString, NSString>? in
            guard let name = info.name else {
                return nil
            }
            return iTermTuple<NSString, NSString>(object: name as NSString, andObject: (info.argv0 ?? name) as NSString)
        }
    }

    static func formattedForegroundJobAncestors(_ ancestors: [String]?) -> String {
        return (ancestors ?? []).joined(separator: "\n")
    }

    static func shouldRemoveTouchIDOffer(forJobName name: String?) -> Bool {
        return name != "sudo"
    }

    static func shouldApplyForegroundJobAncestorsNotification(
        notificationPID: pid_t,
        titleRootPID: pid_t
    ) -> Bool {
        return notificationPID == titleRootPID
    }

    @MainActor
    @objc func processInfoForShellAndDescendants() -> [iTermProcessInfo] {
        guard let session else {
            return []
        }
        var result = [iTermProcessInfo]()
        if let conductor = session.conductor {
            result.append(contentsOf: conductor.transitiveProcesses)
        }
        let pid = session.shell.pid
        LocalProcessCache.shared.updateSynchronously()
        guard let info = LocalProcessCache.shared.processInfo(for: pid) else {
            return result
        }
        let levelsToSkip = Self.levelsToSkipForShellProcess(named: info.name)
        result.append(contentsOf: info.descendants(skipping: levelsToSkip))
        return result
    }

    @MainActor
    @objc func childJobNameTuples() -> [iTermTuple<NSString, NSString>] {
        return Self.childJobNameTuples(from: processInfoForShellAndDescendants())
    }

    @MainActor
    @objc func hasNontrivialJob() -> Bool {
        guard let session else {
            return false
        }
        DLog("Checking for a nontrivial job...")
        let pid = session.shell.pid
        guard let rootInfo = session.processInfoProvider?.processInfo(for: pid) else {
            return false
        }
        let ignoredJobs = Self.jobsToIgnore(profileJobs: session.profile?[KEY_JOBS] as? [String])
        let launchCommand = session.swiftState.launchProgram?.command
        let customShell = session.swiftState.launchProgram?.customShell
        DLog("Ignoring \(ignoredJobs)")
        var foundNontrivial = false
        _ = rootInfo.enumerateTree { info, stop in
            if Self.isProcessTrivial(
                name: info.name,
                commandLine: info.commandLine,
                pid: info.processID,
                parentPID: info.parentProcessID,
                shellPID: pid,
                launchCommand: launchCommand,
                customShell: customShell,
                ignoredJobs: ignoredJobs
            ) {
                return
            }
            if let name = info.name, ignoredJobs.contains(name) {
                return
            }
            DLog("Process with name \(info.name ?? "") and command line \(info.commandLine ?? "") is nontrivial")
            foundNontrivial = true
            stop = true
        }
        DLog("Result is \(foundNontrivial)")
        return foundNontrivial
    }

    @objc func checkForSudoPasswordPromptToOfferTouchID() {
        guard let session else {
            return
        }
        let commandLine = session.genericScope.value(forVariableName: iTermVariableKeySessionCommandLine) as? String
        let lastCommand = session.genericScope.value(forVariableName: iTermVariableKeySessionLastCommand) as? String
        let host = session.currentHost
        let isRemoteHost = (host != nil && !host!.isLocalhost)
        let shouldOffer = PTYSessionNaggingCoordinator.shouldOfferTouchIDForSudo(
            isPasswordInput: session.passwordInput,
            jobName: session.jobName,
            isSingleUseSession: session.isSingleUseSession,
            commandLine: commandLine,
            lastCommand: lastCommand,
            tmuxMode: session.tmuxMode,
            hasConductor: session.conductor != nil,
            isRemoteHost: isRemoteHost,
            biometricAvailable: iTermTouchIDHelper.isBiometricAuthenticationAvailable
        )
        if shouldOffer {
            session.naggingController.offerToEnableTouchIDForSudo()
        }
    }

    @MainActor
    @objc(updateTitleWithProcessInfo:)
    func updateTitle(with processInfo: iTermProcessInfo?) {
        guard let session else {
            return
        }
        DLog("\(session) Job for pid \(session.shell.pid) is \(processInfo?.name ?? ""), pid=\(processInfo?.processID ?? 0)")
        setCurrentForegroundJobProcessInfo(processInfo)
        if session.delegate?.sessionBelongsToVisibleTab() == true {
            DLog("Session asking to set window title. Parent window is \(String(describing: session.delegate?.parentWindow()))")
            session.delegate?.parentWindow()?.setWindowTitle()
        }
    }

    @MainActor
    @objc(setCurrentForegroundJobProcessInfo:)
    func setCurrentForegroundJobProcessInfo(_ processInfo: iTermProcessInfo?) {
        guard let session else {
            return
        }
        let effectivePid = session.titleRootPID
        let displayInfo = session.processInfoProvider?.displayForegroundJob(for: effectivePid) ?? processInfo
        DLog("\(session) set jobName to \(displayInfo?.name ?? "") (pid \(displayInfo?.processID ?? 0)); raw deepest/deepestJob is \(processInfo?.name ?? "") (pid \(processInfo?.processID ?? 0)); root pid \(effectivePid)")
        let sanitized = Self.sanitizedForegroundJob(
            displayName: displayInfo?.name,
            displayArgv0: displayInfo?.argv0,
            deepestName: processInfo?.name,
            launchCommand: session.swiftState.launchProgram?.command
        )
        let name = sanitized.jobName
        let processTitle = sanitized.processTitle
        let scope = session.genericScope
        _ = scope.setValue(name, forVariableNamed: iTermVariableKeySessionJob)
        _ = scope.setValue(processTitle, forVariableNamed: iTermVariableKeySessionProcessTitle)
        _ = scope.setValue(displayInfo?.commandLine, forVariableNamed: iTermVariableKeySessionCommandLine)
        _ = scope.setValue(displayInfo.map { NSNumber(value: $0.processID) }, forVariableNamed: iTermVariableKeySessionJobPid)
        _ = scope.setValue(sanitized.deepestJobName, forVariableNamed: iTermVariableKeySessionDeepestJob)

        let ancestorNames = processInfo?.foregroundJobAncestorNames
        DLog("setCurrentForegroundJobProcessInfo: setting foreground job ancestors to \(String(describing: ancestorNames)) for trigger filtering")
        applyForegroundJobAncestors(ancestorNames)

        if Self.shouldRemoveTouchIDOffer(forJobName: name) {
            session.naggingController.removeTouchIDForSudoOffer()
        } else {
            checkForSudoPasswordPromptToOfferTouchID()
        }

        let oldRootPID = scope.value(forVariableName: iTermVariableKeySessionEffectiveSessionRootPid)
        let conductorFraming = session.conductor?.framing ?? false
        let conductorFramedPID = conductorFraming ? session.conductor?.objcFramedPID : nil
        let pidUpdate = Self.effectivePIDUpdate(
            exited: session.exited,
            effectiveShellPID: effectivePid,
            conductorFraming: conductorFraming,
            conductorFramedPID: conductorFramedPID,
            currentEffectiveRootPID: oldRootPID
        )
        if let childPID = pidUpdate.childPID {
            _ = scope.setValue(childPID, forVariableNamed: iTermVariableKeySessionChildPid)
        }
        if let effectiveRootPID = pidUpdate.effectiveRootPID {
            _ = scope.setValue(effectiveRootPID, forVariableNamed: iTermVariableKeySessionEffectiveSessionRootPid)
        }
        if pidUpdate.rootPIDChanged {
            session.delegate?.sessionProcessInfoProviderDidChange(session)
        }
        let displayJobName = name
        let displayCommandLine = displayInfo?.commandLine
        DispatchQueue.main.async { [weak session] in
            guard let session else {
                return
            }
            session.tryAutoProfileSwitch(
                hostname: session.genericScope.value(forVariableName: iTermVariableKeySessionHostname) as? String,
                username: session.genericScope.value(forVariableName: iTermVariableKeySessionUsername) as? String,
                path: session.genericScope.value(forVariableName: iTermVariableKeySessionPath) as? String,
                job: displayJobName,
                commandLine: displayCommandLine
            )
        }
    }

    @objc(applyForegroundJobAncestors:)
    func applyForegroundJobAncestors(_ ancestorNames: [String]?) {
        guard let session else {
            return
        }
        iTermGCD.assertMainQueueSafe()
        _ = session.genericScope.setValue(
            Self.formattedForegroundJobAncestors(ancestorNames),
            forVariableNamed: iTermVariableKeySessionForegroundJobAncestors
        )
        session.screen.setForegroundJobAncestorsForTriggerFiltering(ancestorNames)
        session.setEventTriggerForegroundJobAncestors(ancestorNames)
    }

    @objc(foregroundJobAncestorsDidChange:)
    func foregroundJobAncestorsDidChange(_ notification: Notification) {
        guard let session else {
            return
        }
        let pid = (notification.userInfo?[LocalProcessCache.ancestorPIDKey] as? NSNumber)?.int32Value ?? 0
        guard Self.shouldApplyForegroundJobAncestorsNotification(
            notificationPID: pid,
            titleRootPID: session.titleRootPID
        ) else {
            return
        }
        applyForegroundJobAncestors(notification.userInfo?[LocalProcessCache.ancestorsKey] as? [String])
    }

    // MARK: - Wave 21: Badge Format & Base64 File Download

    @objc(handleScreenSetBadgeFormat:)
    func handleScreenSetBadgeFormat(_ base64Format: String) {
        guard let session else {
            return
        }
        let validation = Self.validatedBadgeFormat(
            base64: base64Format,
            encoding: session.encoding,
            scope: session.genericScope
        )
        if validation.rejectedForFunctionCall {
            XLog("Rejected control-sequence provided badge format containing function calls: \(validation.decodedFormat ?? "")")
            session.showSimpleWarningAnnouncement(
                "The application attempted to set the badge to a value that would invoke a function call. For security reasons, this is not allowed and the badge was not updated.",
                identifier: "UnsaveBadgeFormatRejected"
            )
            return
        }
        if let decoded = validation.decodedFormat {
            session.setSessionSpecificProfileValues([KEY_BADGE_FORMAT: decoded])
            session.textview?.setBadgeLabel(session.badgeLabel ?? "")
        } else {
            XLog("Badge is not properly base64 encoded: \(base64Format)")
        }
    }

    @objc(handleScreenDidReceiveBase64FileData:confirm:)
    func handleScreenDidReceiveBase64FileData(
        _ data: String,
        confirm: (String, Int, Int) -> Void
    ) {
        guard let session, let download = session.activeFileDownload else {
            return
        }
        let lengthBefore = download.length
        if !download.appendData(data) {
            let announcement = iTermAnnouncementViewController.announcement(
                withTitle: "A file transfer was aborted for exceeding its declared size.",
                style: .warning,
                withActions: [],
                completion: { _ in }
            )
            session.queueAnnouncement(announcement, identifier: "FileTransferAbortedOversize")
            session.handleFileReceiptEndedUnexpectedly()
            return
        }
        if Self.shouldConfirmBase64Download(
            isSameDownload: download === session.activeFileDownload,
            preconfirmed: download.preconfirmed,
            status: download.status
        ) {
            confirm(download.shortName() ?? "", lengthBefore, download.length)
        }
    }
}

@objc final class PTYSessionEffectivePIDUpdate: NSObject {
    @objc let childPID: NSNumber?
    @objc let effectiveRootPID: NSNumber?
    @objc let rootPIDChanged: Bool

    init(childPID: NSNumber?, effectiveRootPID: NSNumber?, rootPIDChanged: Bool) {
        self.childPID = childPID
        self.effectiveRootPID = effectiveRootPID
        self.rootPIDChanged = rootPIDChanged
        super.init()
    }
}

@objc final class PTYSessionBadgeFormatValidation: NSObject {
    @objc let decodedFormat: String?
    @objc let rejectedForFunctionCall: Bool

    init(decodedFormat: String?, rejectedForFunctionCall: Bool) {
        self.decodedFormat = decodedFormat
        self.rejectedForFunctionCall = rejectedForFunctionCall
        super.init()
    }
}

@objc final class PTYSessionSanitizedForegroundJob: NSObject {
    @objc let jobName: String?
    @objc let processTitle: String?
    @objc let deepestJobName: String?

    init(jobName: String?, processTitle: String?, deepestJobName: String?) {
        self.jobName = jobName
        self.processTitle = processTitle
        self.deepestJobName = deepestJobName
        super.init()
    }
}

// MARK: - Wave 29 Pure Policies & Swift Implementations

extension PTYSessionTerminalPolicyCoordinator {
    static func haveResizedRecently(
        now: TimeInterval,
        lastResize: TimeInterval,
        gracePeriod: TimeInterval = 0.25
    ) -> Bool {
        now < lastResize + gracePeriod
    }

    static func parseMenuItemSelection(_ value: String) -> (title: String, identifier: String?) {
        let parts = value.components(separatedBy: "\n")
        let title = parts.first ?? ""
        let identifier = parts.count > 1 ? parts[1] : nil
        return (title, identifier)
    }
}

extension PTYSession {
    @objc func processInfoForShellAndDescendants() -> [iTermProcessInfo] {
        swiftState.terminalPolicyCoordinator.processInfoForShellAndDescendants()
    }

    @objc func shouldSetCtype() -> Bool {
        !iTermAdvancedSettingsModel.doNotSetCtype()
    }

    @objc func shouldShowPasswordManagerAutomatically() -> Bool {
        iTermProfilePreferences.bool(forKey: KEY_OPEN_PASSWORD_MANAGER_AUTOMATICALLY, inProfile: profile ?? [:])
    }

    @objc func didBeginPasswordInput() {
        if shouldShowPasswordManagerAutomatically() {
            let itad = iTermApplication.shared().delegate as? iTermApplicationDelegate
            itad?.openPasswordManager(toAccountName: nil, in: self)
        }
        checkForSudoPasswordPromptToOfferTouchID()
    }

    @objc func checkForSudoPasswordPromptToOfferTouchID() {
        swiftState.terminalPolicyCoordinator.checkForSudoPasswordPromptToOfferTouchID()
    }

    @objc func updateTitles() {
        if let target = self as? SessionTitleTarget {
            swiftState.titleRefresh.refresh(target)
        }
    }

    @objc(setCurrentForegroundJobProcessInfo:)
    func setCurrentForegroundJobProcessInfo(_ processInfo: iTermProcessInfo?) {
        swiftState.terminalPolicyCoordinator.setCurrentForegroundJobProcessInfo(processInfo)
    }

    @objc(applyForegroundJobAncestors:)
    func applyForegroundJobAncestors(_ ancestorNames: [String]) {
        swiftState.terminalPolicyCoordinator.applyForegroundJobAncestors(ancestorNames)
    }

    @objc(foregroundJobAncestorsDidChange:)
    func foregroundJobAncestorsDidChange(_ notification: Notification) {
        swiftState.terminalPolicyCoordinator.foregroundJobAncestorsDidChange(notification)
    }

    @objc func clearScrollbackAllowed() -> Bool {
        let boolPtr = iTermAdvancedSettingsModel.preventEscapeSequenceFromClearingHistory()
        let prevent: NSNumber? = boolPtr.map { NSNumber(value: $0.pointee.boolValue) }
        return PTYSessionTerminalPolicyCoordinator.clearScrollbackAllowed(
            shouldAsk: naggingController.shouldAskAboutClearingScrollbackHistory(),
            preventEscapeSequenceFromClearingHistory: prevent
        )
    }

    @objc(asyncGetCurrentLocationWithCompletion:)
    func asyncGetCurrentLocation(completion: @escaping (URL?) -> Void) {
        asyncCurrentLocalWorkingDirectory { [weak self] pwd in
            DLog("Finished with \(pwd ?? "(nil)") for \(String(describing: self))")
            completion(self?.url(for: self?.currentHost, path: pwd))
        }
    }

    @objc(urlForHost:path:)
    func url(for host: VT100RemoteHostReading?, path: String?) -> URL? {
        PTYSessionTerminalPolicyCoordinator.fileURL(
            hostname: host?.hostname,
            username: host?.username,
            path: path
        )
    }

    @objc func haveResizedRecently() -> Bool {
        PTYSessionTerminalPolicyCoordinator.haveResizedRecently(
            now: Date.timeIntervalSinceReferenceDate,
            lastResize: lastResizeTimestamp
        )
    }

    @objc(enterPassword:)
    func enterPassword(_ password: String) {
        incrementDisableFocusReporting(1)
        screen.beginEchoProbe(
            withBackspace: backspaceData,
            password: password,
            delegate: swiftState.echoProbeCoordinator
        )
    }

    @objc func stopCoprocess() {
        shell.stopCoprocess()
    }

    @objc(launchSilentCoprocessWithCommand:)
    func launchSilentCoprocess(withCommand command: String) {
        launchCoprocess(withCommand: command, mute: true)
    }

    @objc func resetIconName() {
        DLog("Reset icon name")
        genericScope.setValue(nil, forVariableNamed: iTermVariableKeySessionIconName)
        profileNameDidChange(to: (profile?[KEY_NAME] as? String) ?? "")
        resetSessionNameTitleComponentsBridge()
    }
}

// MARK: - Wave 32 Terminal Policy Helpers & Implementations

extension PTYSessionTerminalPolicyCoordinator {
    static func mouseInfoModifierCodes(for flags: NSEvent.ModifierFlags) -> [Int] {
        var mods: [Int] = []
        if flags.contains(.control) { mods.append(1) }
        if flags.contains(.option) { mods.append(2) }
        if flags.contains(.command) { mods.append(3) }
        if flags.contains(.shift) { mods.append(4) }
        if flags.contains(.numericPad) { mods.append(6) }
        if flags.contains(.function) { mods.append(5) }
        return mods
    }

    static func shouldSendTmuxOSC4Report(
        shouldHandleOSC4Queries: Bool,
        isResponsibleForOSCQueries: Bool
    ) -> Bool {
        shouldHandleOSC4Queries && isResponsibleForOSCQueries
    }

    static func shouldSendScreenReportData(
        hasShell: Bool,
        tmuxMode: PTYSessionTmuxMode
    ) -> Bool {
        hasShell && tmuxMode != TMUX_GATEWAY
    }

    @objc(textViewSetClickCoord:button:count:modifiers:sideEffects:state:)
    func textViewSetClickCoord(
        _ coord: VT100GridAbsCoord,
        button: Int,
        count: Int,
        modifiers: NSEvent.ModifierFlags,
        sideEffects: iTermClickSideEffects,
        state: iTermMouseState
    ) {
        guard let session else { return }
        let mods = Self.mouseInfoModifierCodes(for: modifiers).map { NSNumber(value: $0) }
        session.genericScope.setValue([
            NSNumber(value: coord.x),
            NSNumber(value: coord.y),
            NSNumber(value: button),
            NSNumber(value: count),
            mods,
            NSNumber(value: sideEffects.rawValue),
            NSNumber(value: state.rawValue)
        ], forVariableNamed: iTermVariableKeySessionMouseInfo)
    }

    @objc func textViewToggleEnableTriggersInInteractiveApps() {
        guard let session, let profile = session.profile else { return }
        let value = iTermProfilePreferences.bool(forKey: KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS, inProfile: profile)
        session.setSessionSpecificProfileValues([KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS: !value])
    }

    @objc func textViewToggleTimestampsMode() {
        guard let session else { return }
        let shouldBeVisible = PTYSessionGeometryAndBindingsCoordinator.desiredTimestampsMode(forProfile: session.profile) == .off
        session.setSessionSpecificProfileValues([KEY_TIMESTAMPS_VISIBLE: shouldBeVisible])
    }

    @objc(textViewAlternateMouseScroll:)
    func textViewAlternateMouseScroll(_ verticalOnly: UnsafeMutablePointer<ObjCBool>) -> Bool {
        guard let session, let profile = session.profile else {
            verticalOnly.pointee = false
            return false
        }
        verticalOnly.pointee = ObjCBool(
            iTermProfilePreferences.bool(forKey: KEY_RESTRICT_ALTERNATE_MOUSE_SCROLL_TO_VERTICAL, inProfile: profile)
        )
        return session.screen.terminalSoftAlternateScreenMode &&
            iTermProfilePreferences.bool(forKey: KEY_AUTOMATICALLY_ENABLE_ALTERNATE_MOUSE_SCROLL, inProfile: profile)
    }

    @objc(textViewOpen:workingDirectory:remoteHost:)
    func textViewOpen(
        _ string: String,
        workingDirectory folder: String?,
        remoteHost: VT100RemoteHostReading?
    ) {
        guard let session else { return }
        if remoteHost?.isLocalhost == true {
            session.swiftState.interactionCoordinator.open(
                string,
                workingDirectory: folder,
                urlFallback: { [weak session] urlString in session?.tryOpenString(asURL: urlString) }
            )
        } else {
            session.tryOpenString(asURL: string)
        }
    }

    @objc(screenSendReportData:)
    func screenSendReportData(_ data: Data) {
        guard let session else { return }
        guard Self.shouldSendScreenReportData(hasShell: true, tmuxMode: session.tmuxMode) else {
            return
        }
        session.writeLatin1EncodedDataBridge(data, broadcastAllowed: false, reporting: true)
    }

    @objc(screenSendTmuxOSC4Report:)
    func screenSendTmuxOSC4Report(_ report: Data) {
        guard let session else { return }
        let shouldHandle = session.tmuxController?.shouldHandleOSC4Queries ?? false
        let responsible = session.tmuxController?.isResponsibleForOSCQueries ?? false
        guard Self.shouldSendTmuxOSC4Report(
            shouldHandleOSC4Queries: shouldHandle,
            isResponsibleForOSCQueries: responsible
        ) else {
            if !shouldHandle {
                DLog("Not handling osc 4 queries")
            } else {
                DLog("Not responsible for OSC queries")
            }
            return
        }
        DLog("Sending OSC 4 report")
        session.writeLatin1EncodedDataBridge(report, broadcastAllowed: false, reporting: true)
    }

    @objc(screenReportVariableNamed:)
    func screenReportVariableNamed(_ name: String) {
        guard let session else { return }
        let value = session.permission(toReportVariableNamed: name) ? stringValue(ofVariable: name) : nil
        if let data = session.screen.terminalOutput?.reportVariableNamed(name, value: value) {
            screenSendReportData(data)
        }
    }

    @objc func screenReportCapabilities() {
        guard let session, !session.isTmuxClient else { return }
        let clipboardAccessAllowed = iTermPreferences.bool(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal)
        let caps = Self.capabilities(
            clipboardAccessAllowed: clipboardAccessAllowed,
            treatAmbiguousWidthAsDoubleWidth: session.treatAmbiguousWidthAsDoubleWidthFlag,
            unicodeVersion: unicodeVersion
        )
        if let data = session.screen.terminalOutput?.report(caps) {
            screenSendReportData(data)
        }
    }

    @objc(screenSetProfileToProfileNamed:)
    func screenSetProfile(toProfileNamed value: String) {
        guard let session, session.naggingController.terminalCanChangeProfile() else { return }
        if let newProfile = Self.resolvedProfile(forName: value) {
            session.setProfile(newProfile, preservingName: true)
        }
    }

    @objc(screenSetBackgroundImageFile:)
    func screenSetBackgroundImageFile(_ originalFilename: String) {
        guard let session,
              let filename = Self.decodedBackgroundImagePath(fromBase64: originalFilename) else {
            return
        }
        session.naggingController.setBackgroundImageToFileWithName(filename)
    }

    @objc(screenSetProfileProperties:)
    func screenSetProfileProperties(_ dict: [AnyHashable: Any]) {
        DLog("begin with dict \(dict)")
        guard let session, Self.allProfilePropertiesLegal(dict) else { return }
        session.naggingController.offer(toSetProfileProperties: dict)
    }

    @objc(screenSetUserVar:)
    func screenSetUserVar(_ kvpString: String) {
        guard let session,
              let assignment = UserVariableAssignment(payload: kvpString) else {
            return
        }
        session.genericScope.setValue(assignment.value, forVariableNamed: assignment.name)
        if session.isTmuxClient {
            session.tmuxController?.setUserVariableWithKey(
                assignment.name,
                value: assignment.value,
                pane: session.tmuxPane
            )
        }
    }

    @objc(screenSelectColorPresetNamed:)
    func screenSelectColorPresetNamed(_ name: String) {
        guard let session, iTermColorPresets.preset(withName: name) != nil else { return }
        session.applyColorPresetNamed(name)
    }

    @objc(screenResetColorWithColorMapKey:profileKey:dark:)
    func screenResetColor(withColorMapKey key: Int32, profileKey: String, dark: Bool) -> [NSNumber: Any] {
        guard let session else { return [:] }
        return session.resetColor(withProfileKey: profileKey, colorMapKey: key, dark: dark) ?? [:]
    }

    @objc(screenSetCurrentTabColor:)
    func screenSetCurrentTabColor(_ color: NSColor?) {
        guard let session else { return }
        session.setColorOverridesTabColor(color, fromEscapeSequence: true)
        session.delegate?.parentWindow()?.updateTabColors()
    }

    @objc(screenDidReceiveCustomEscapeSequenceWithParameters:payload:)
    func screenDidReceiveCustomEscapeSequence(
        withParameters parameters: [String: String],
        payload: String?
    ) {
        session?.fireCustomEscapeSequenceTrigger(
            withIdentifier: parameters["id"] ?? "",
            payload: payload ?? ""
        )
    }

    @objc(screenFoldRange:)
    func screenFoldRange(_ range: NSRange) {
        guard let session else { return }
        if session.screen.terminalSoftAlternateScreenMode {
            DLog("Declining to fold in alternate screen mode")
            return
        }
        session.screen.foldAbsLineRange(range)
    }

    @objc(screenPromptDidStartAtLine:)
    func screenPromptDidStart(atLine line: Int32) {
        guard let session else { return }
        session.notifyShellCommandsPromptStarted()
        DispatchQueue.main.async { [weak session] in
            session?.clearTabStatusBridge()
        }
        session.unblockPasteHelper()
    }

    @objc(screenPromptDidEndWithMark:)
    func screenPromptDidEnd(withMark mark: VT100ScreenMarkReading) {
        guard let session else { return }
        session.notifyShellCommandsPromptEnded()
        session.firePromptDetectedTriggerIfNeeded()
        session.setComposerHaveShellProvidedText(false)
        session.swiftState.logging.logPrompt(mark)
        DispatchQueue.main.async { [weak session] in
            session?.updateAutoComposerFrame()
        }
    }

    @objc(screenWillReceiveFileNamed:ofSize:preconfirmed:)
    func screenWillReceiveFileNamed(_ filename: String, ofSize size: Int, preconfirmed: Bool) -> Bool {
        guard let session else { return false }
        let generation = session.currentInputQueueGeneration()
        session.handleFileReceiptEndedUnexpectedly()
        let download = TerminalFileDownload(name: filename, size: size, window: session.view?.window)
        if !session.shouldAcceptFileDownloadGeneration(generation) || session.activeFileDownload != nil {
            return false
        }
        session.setDownloadObject(download)
        download?.preconfirmed = preconfirmed
        download?.download()
        return session.shouldAcceptFileDownloadGeneration(generation)
    }

    @objc func screenDidFinishReceivingFile() {
        guard let session else { return }
        let download = session.activeFileDownload
        session.setDownloadObject(nil)
        session.notifyNaggingControllerDidFinishDownload()
        download?.endOfData()
    }

    @objc func screenFileReceiptEndedUnexpectedly() {
        guard let session else { return }
        let download = session.activeFileDownload
        session.setDownloadObject(nil)
        session.notifyNaggingControllerDidFinishDownload()
        download?.stop()
        download?.endOfData()
    }

    // MARK: - Wave 37 Pure Policies

    static func resolvedCursorType(override: NSNumber?, profileCursorType: Int) -> ITermCursorType {
        if let override, let cursorType = ITermCursorType(rawValue: override.intValue) {
            return cursorType
        }
        return ITermCursorType(rawValue: profileCursorType) ?? .CURSOR_BOX
    }

    static func resolvedSessionName(sessionName: String?, profileName: String?) -> String {
        return sessionName ?? profileName ?? "Untitled"
    }

    static func resolvedUserShell(customShell: String?, openDirectoryShell: String?) -> String {
        return customShell ?? openDirectoryShell ?? "/bin/bash"
    }

    static func keyLabelCursorLine(
        cursorY: Int32,
        numberOfScrollbackLines: Int32,
        totalScrollbackOverflow: Int64
    ) -> Int64 {
        return Int64(cursorY) - 1 + Int64(numberOfScrollbackLines) + totalScrollbackOverflow
    }

    static func parsedMenuItemTitleAndIdentifier(_ raw: String) -> (title: String, identifier: String?) {
        let parts = raw.components(separatedBy: "\n")
        let title = parts.first ?? ""
        let identifier = parts.count > 1 ? parts[1] : nil
        return (title, identifier)
    }

    static func sanitizedURLStringForOpen(_ selection: String) -> String {
        return selection.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func shouldResetKeyReportingOnCommandEnd(
        libtickitEnabled: Bool,
        detectorTriggered: Bool,
        naggingAllowsReset: Bool
    ) -> Bool {
        return !libtickitEnabled && detectorTriggered && naggingAllowsReset
    }
}

// MARK: - Wave 37 PTYSession Terminal Policy Extensions

extension PTYSession {
    @objc func cursorType() -> ITermCursorType {
        let profileType = Int(iTermProfilePreferences.int(forKey: KEY_CURSOR_TYPE, inProfile: profile ?? [:]))
        return PTYSessionTerminalPolicyCoordinator.resolvedCursorType(
            override: cursorTypeOverride,
            profileCursorType: profileType
        )
    }

    @objc func timestampsMode() -> iTermTimestampsMode {
        desiredTimestampMode()
    }

    @objc func namedMarks() -> [iTermGenericNamedMarkReading] {
        screen.namedMarks()
    }

    @objc(setVariableNamed:toValue:)
    func setVariableNamed(_ name: String, toValue newValue: Any?) {
        genericScope.setValue(newValue, forVariableNamed: name)
    }

    @objc(injectData:)
    func inject(_ data: Data) {
        screen.inject(data)
    }

    @objc func contentSnapshot() -> iTermTextDataSource {
        screen.snapshotDataSource()
    }

    @objc func shouldAlert() -> Bool {
        shouldAlertForMark(
            offscreenEnabled: swiftState.alertCoordinator.alertOnMarksInOffscreenSessions,
            suspended: swiftState.alertCoordinator.temporarilySuspendOffscreenMarkAlerts
        )
    }

    @objc func resumeOutputIfNeeded() {
        swiftState.terminalPolicyCoordinator.resumeOutputIfNeeded()
    }

    @objc func profileName() -> String {
        swiftState.terminalPolicyCoordinator.profileName() ?? ""
    }

    @objc(bestGuessAtUserShellWithPath:)
    func bestGuessAtUserShell(withPath: Bool) -> String {
        swiftState.terminalPolicyCoordinator.bestGuessAtUserShell(withPath: withPath)
    }

    @objc func bestGuessAtUName() -> String {
        swiftState.terminalPolicyCoordinator.bestGuessAtUName()
    }

    @objc func keyLabelCursorLine() -> Int64 {
        PTYSessionTerminalPolicyCoordinator.keyLabelCursorLine(
            cursorY: screen.cursorY(),
            numberOfScrollbackLines: screen.numberOfScrollbackLines(),
            totalScrollbackOverflow: screen.totalScrollbackOverflow()
        )
    }

    @objc(stringValueOfVariable:)
    func stringValueOfVariable(_ name: String) -> String? {
        swiftState.terminalPolicyCoordinator.stringValue(ofVariable: name)
    }

    @objc func supportsOSC52() -> Bool {
        PTYSessionTerminalPolicyCoordinator.supportsOSC52FromDefaults()
    }

    @objc(rangeOfCommandAndOutputForMark:includeSucessorDivider:)
    func rangeOfCommandAndOutput(
        forMark mark: VT100ScreenMarkReading,
        includeSucessorDivider: Bool
    ) -> VT100GridAbsCoordRange {
        screen.rangeOfCommandAndOutput(forMark: mark, includeSucessorDivider: includeSucessorDivider)
    }

    @objc(maybeOfferToResetKeyReportingModeWithFlags:)
    func maybeOfferToResetKeyReportingMode(withFlags keyReportingFlags: VT100TerminalKeyReportingFlags) {
        let libtickitEnabled = iTermProfilePreferences.bool(forKey: KEY_USE_LIBTICKIT_PROTOCOL, inProfile: profile ?? [:])
        if libtickitEnabled {
            return
        }
        let detectorTriggered = keyReportingDetectorCommandDidEnd(with: keyReportingFlags)
        if !detectorTriggered {
            return
        }
        if PTYSessionTerminalPolicyCoordinator.shouldResetKeyReportingOnCommandEnd(
            libtickitEnabled: libtickitEnabled,
            detectorTriggered: detectorTriggered,
            naggingAllowsReset: naggingController.shouldResetKeyReportingMode()
        ) {
            swiftState.naggingCoordinator.naggingControllerResetKeyReportingMode()
        }
    }

    @objc(tmuxFormat:reference:error:)
    func tmuxFormat(_ tmuxFormat: String, reference ref: iTermVariableReference<AnyObject>) throws -> String {
        let value = try swiftState.tmuxMonitorCoordinator.value(
            forTmuxFormat: tmuxFormat,
            vendor: ref.vendor,
            variableName: ref.path
        )
        DLog("Value for \(tmuxFormat) is \(value)")
        return value
    }

    // Wave 37 Batch 3 computed readonly properties
    @objc var name: String {
        PTYSessionTerminalPolicyCoordinator.resolvedSessionName(
            sessionName: genericScope.value(forVariableName: iTermVariableKeySessionName) as? String,
            profileName: genericScope.value(forVariableName: iTermVariableKeySessionProfileName) as? String
        )
    }

    @objc var userShell: String? {
        PTYSessionTerminalPolicyCoordinator.resolvedUserShell(
            customShell: ITAddressBookMgr.customShell(forProfile: profile),
            openDirectoryShell: iTermOpenDirectory.userShell()
        )
    }

    @objc var canOpenPasswordManager: Bool {
        sync()
        return !screen.echoProbeIsActive
    }
}
