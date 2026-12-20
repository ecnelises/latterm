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
}
