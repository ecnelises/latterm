import Foundation

/// Coordinates changes reported by the screen. A conductor restore already
/// reinstated the prior terminal state and must not also run the OSC heuristics.
@objc final class PTYSessionHostCoordinator: NSObject {
    private weak var session: PTYSession?
    private let triggers: EventTriggerEvaluator
    private let directoryTracker: iTermSessionDirectoryTracker
    private let recovery: PTYSessionReportRecovery
    private var lastHost: VT100RemoteHostReading?

    @objc(initWithSession:triggers:directoryTracker:recovery:)
    init(session: PTYSession, triggers: EventTriggerEvaluator, directoryTracker: iTermSessionDirectoryTracker,
         recovery: PTYSessionReportRecovery) {
        self.session = session
        self.triggers = triggers
        self.directoryTracker = directoryTracker
        self.recovery = recovery
    }

    @objc var currentHost: VT100RemoteHostReading? {
        get {
            // Older arrangements only store the host on the restored screen.
            if lastHost == nil, let screen = session?.screen,
               let restored = screen.remoteHost(onLine: screen.numberOfLines()) {
                store(restored)
            }
            return lastHost
        }
        set {
            store(newValue)
            if let session { session.delegate?.sessionCurrentHostDidChange(session) }
        }
    }

    private func store(_ host: VT100RemoteHostReading?) {
        lastHost = host
        session?.genericScope.setValue(host?.hostname, forVariableNamed: iTermVariableKeySessionHostname)
        session?.genericScope.setValue(host?.username, forVariableNamed: iTermVariableKeySessionUsername)
    }

    private static func shouldReset(from previous: VT100RemoteHostReading?, to host: VT100RemoteHostReading,
                                    viaSSHIntegration: Bool) -> Bool {
        guard !viaSSHIntegration, let oldName = previous?.hostname, oldName != host.hostname else { return false }
        // Ignore local mDNS renames. Use the locality frozen at the time of
        // each report, not today's hostname or a change of username.
        return previous?.localityState != .localhost || host.localityState != .localhost
    }

    private static func localityValue(_ locality: VT100RemoteHostLocality) -> Any {
        switch locality {
        case .localhost: return true
        case .remote: return false
        case .unknown: return NSNull()
        @unknown default: return NSNull()
        }
    }

    @objc(hostDidChange:directory:viaSSHIntegration:)
    func hostDidChange(_ host: VT100RemoteHostReading, directory: String?, viaSSHIntegration: Bool) {
        guard let session else { return }
        let previous = lastHost
        DLog("Host changed to \(host), via SSH integration: \(viaSSHIntegration)")
        if triggers.hasHostChangedTrigger, let name = host.hostname, name != previous?.hostname {
            triggers.hostChanged(to: name)
        }
        if triggers.hasUserChangedTrigger, let user = host.username, user != previous?.username {
            triggers.userChanged(to: user)
        }
        session.genericScope.setValuesFrom([
            iTermVariableKeySessionHostname: host.hostname as Any? ?? NSNull(),
            iTermVariableKeySessionUsername: host.username as Any? ?? NSNull(),
            iTermVariableKeySessionIsLocalhost: Self.localityValue(host.localityState)
        ])
        session.textview?.setBadgeLabel(session.badgeLabel)
        session.delegate?.realParentWindow()?.sessionHostDidChange(session, to: host)
        session.tryAutoProfileSwitch(host: host, path: directory)

        if Self.shouldReset(from: previous, to: host, viaSSHIntegration: viaSSHIntegration) {
            resetModes(in: session, destination: host)
            if iTermAdvancedSettingsModel.restoreKeyModeAutomaticallyOnHostChange() {
                session.restoreHostState(from: previous, to: host)
            }
        }
        session.currentHost = host
        session.swiftState.sshCoordinator.updateVariablesFromConductor()
    }

    private func resetModes(in session: PTYSession, destination: VT100RemoteHostReading) {
        session.resetMode()
        session.screen.performBlock(joinedThreads: { [recovery] terminal, _, _ in
            guard let terminal else { return }
            if recovery.mouseReportingAllowed && terminal.mouseMode != .MOUSE_REPORTING_NONE {
                recovery.disableOrOffer(.mouse, in: terminal)
            }
            if terminal.reportFocus {
                recovery.disableOrOffer(.focus, in: terminal)
            }
            if terminal.bracketedPasteMode,
               session.hostnameToShell?[destination.usernameAndHostname()] as? String != "fish" {
                session.maybeTurnOffPasteBracketing(in: terminal)
            }
            if terminal.sendResizeNotifications {
                terminal.sendResizeNotifications = false
            }
        })
    }

    @MainActor @objc(directoryDidChange:remoteHost:)
    func directoryDidChange(_ path: String?, remoteHost: VT100RemoteHostReading?) {
        guard let session else { return }
        if triggers.hasDirectoryChangedTrigger, let path { triggers.directoryChanged(to: path) }
        directoryTracker.screenWillChangeCurrentDirectory(to: path, remoteHost: remoteHost)
        session.genericScope.setValue(path, forVariableNamed: iTermVariableKeySessionPath)
        session.tryAutoProfileSwitch(host: remoteHost, path: path)
        // The switched profile can replace the directory variable.
        session.genericScope.setValue(path, forVariableNamed: iTermVariableKeySessionPath)
        directoryTracker.screenDidChangeCurrentDirectory()
    }
}

extension PTYSession {
    fileprivate func tryAutoProfileSwitch(host: VT100RemoteHostReading?, path: String?) {
        tryAutoProfileSwitch(hostname: host?.hostname, username: host?.username, path: path,
                             job: genericScope.value(forVariableName: iTermVariableKeySessionJob) as? String,
                             commandLine: genericScope.value(forVariableName: iTermVariableKeySessionCommandLine) as? String)
    }

    @objc(tryAutoProfileSwitchWithHostname:username:path:job:commandLine:)
    func tryAutoProfileSwitch(hostname: String?, username: String?, path: String?, job: String?, commandLine: String?) {
        guard !iTermProfilePreferences.bool(forKey: KEY_PREVENT_APS, inProfile: justProfile) else { return }
        automaticProfileSwitcher.setHostname(hostname, username: username, path: path, job: job,
                                             commandLine: commandLine, expressionValueProvider: apsContext)
    }

    func maybeTurnOffPasteBracketing(in terminal: VT100Terminal? = nil) {
        let defaults = iTermUserDefaults.userDefaults()
        guard let value = defaults.object(forKey: kTurnOffBracketedPasteOnHostChangeUserDefaultsKey) else {
            naggingController.offerToTurnOffBracketedPasteOnHostChange()
            return
        }
        guard (value as? NSNumber)?.boolValue == true else { return }
        if let terminal {
            terminal.bracketedPasteMode = false
        } else {
            swiftState.naggingCoordinator.naggingControllerDisableBracketedPasteMode()
        }
    }

    fileprivate func restoreHostState(from previous: VT100RemoteHostReading?, to host: VT100RemoteHostReading) {
        let icon = genericScope.value(forVariableName: iTermVariableKeySessionIconName) as? String
        let window = genericScope.value(forVariableName: iTermVariableKeySessionWindowName) as? String
        guard let saved = swiftState.hostHistory.transition(to: host, leaving: previous,
                                                            keyMappingMode: sessionKeyMappingMode,
                                                            iconName: icon, windowName: window) else { return }
        if sessionKeyMappingMode != saved.keyMappingMode { sessionKeyMappingMode = saved.keyMappingMode }
        guard saved.titlesDiffer(iconName: icon, windowName: window),
              iTermProfilePreferences.bool(forKey: KEY_ALLOW_TITLE_SETTING, inProfile: justProfile) else { return }
        let defaults = iTermUserDefaults.userDefaults()
        let iconName = saved.iconName ?? ""
        let windowName = saved.windowName ?? ""
        if let value = defaults.object(forKey: kRestoreIconAndWindowNameOnHostChangeUserDefaultsKey) {
            if (value as? NSNumber)?.boolValue == true {
                swiftState.naggingCoordinator.naggingControllerRestoreIconName(to: iconName, windowName: windowName)
            }
        } else {
            naggingController.offer(toRestoreIconName: iconName, windowName: windowName)
        }
    }
}
