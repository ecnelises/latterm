//
//  PTYSessionFocusAndGraphicCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 6) to isolate focus-reporting state,
//  focus-disable reference counting, and session tab graphic / custom icon
//  resolution and reload policies.
//

import Cocoa

@objc final class PTYSessionFocusAndGraphicCoordinator: NSObject {
    private weak var session: PTYSession?

    // Does the terminal think this session is focused?
    @objc private(set) var focused: Bool = false

    // If positive, focus reports will not be sent.
    private var disableFocusReportingCount: Int = 0

    // Are we currently enqueuing the bytes to write a focus report?
    @objc private(set) var reportingFocus: Bool = false

    private let graphicSource = iTermGraphicSource()
    private var customIcon: iTermCacheableImage?

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - Pure Policies

    static func shouldApplyFocusChange(
        currentFocused: Bool,
        newFocused: Bool,
        disableCount: Int,
        passwordManagerOpen: Bool,
        isTmuxGateway: Bool
    ) -> Bool {
        if disableCount != 0 || passwordManagerOpen || newFocused == currentFocused || isTmuxGateway {
            return false
        }
        return true
    }

    static func shouldReloadAutomaticGraphic(
        icon: iTermProfileIcon,
        exited: Bool,
        isTmuxClient: Bool,
        tmuxJobName: String?,
        effectiveRootPid: Int32?,
        enabled: Bool,
        hasDeepestForegroundJob: Bool
    ) -> Bool {
        guard icon == .automatic, !exited else {
            return false
        }
        if isTmuxClient {
            return !(tmuxJobName?.isEmpty ?? true)
        }
        guard let rootPid = effectiveRootPid, rootPid > 0 else {
            return false
        }
        if enabled && !hasDeepestForegroundJob {
            return false
        }
        return true
    }

    // MARK: - Focus Reporting

    @objc(performBlockWithoutFocusReporting:)
    func performBlockWithoutFocusReporting(_ block: () -> Void) {
        incrementDisableFocusReporting(1)
        block()
        incrementDisableFocusReporting(-1)
    }

    @objc(incrementDisableFocusReporting:)
    func incrementDisableFocusReporting(_ delta: Int) {
        disableFocusReportingCount += delta
        if disableFocusReportingCount == 0, let session {
            setFocused(session.textViewOrComposerIsFirstResponder())
        }
    }

    @objc(updateFocused:)
    func setFocused(_ newFocused: Bool) {
        guard let session else {
            return
        }
        let passwordManagerOpen = session.delegate?.sessionPasswordManagerWindowIsOpen() ?? false
        guard Self.shouldApplyFocusChange(
            currentFocused: focused,
            newFocused: newFocused,
            disableCount: disableFocusReportingCount,
            passwordManagerOpen: passwordManagerOpen,
            isTmuxGateway: session.isTmuxGateway
        ) else {
            return
        }
        if session.alertOnMarksinOffscreenSessions && (session.delegate?.hasMaximizedPane() ?? false) {
            session.sync()
        }
        focused = newFocused
        if session.terminalReportsFocus {
            reportingFocus = true
            session.recordFocusReport(Date())
            session.sendFocusReportGained(newFocused)
            reportingFocus = false
        }
        if newFocused && session.isTmuxClient {
            session.tmuxController?.selectPane(session.tmuxPane)
            session.delegate?.sessionDidReportSelectedTmuxPane(session)
        }
        session.textview?.requestDelegateRedraw()
    }

    // MARK: - Tab Graphic & Custom Icon

    @objc func shouldShowTabGraphic() -> Bool {
        shouldShowTabGraphic(forProfile: session?.profile)
    }

    @objc(shouldShowTabGraphicForProfile:)
    func shouldShowTabGraphic(forProfile profile: [AnyHashable: Any]?) -> Bool {
        guard let profile else {
            return false
        }
        let rawIcon = iTermProfilePreferences.unsignedInteger(forKey: KEY_ICON, inProfile: profile)
        let icon = iTermProfileIcon(rawValue: rawIcon) ?? .none
        return icon != .none
    }

    @objc func tabGraphic() -> NSImage? {
        tabGraphic(forProfile: session?.profile)
    }

    @objc(tabGraphicForProfile:)
    func tabGraphic(forProfile profile: [AnyHashable: Any]?) -> NSImage? {
        guard let session, let profile else {
            return nil
        }
        let rawIcon = iTermProfilePreferences.unsignedInteger(forKey: KEY_ICON, inProfile: profile)
        let icon = iTermProfileIcon(rawValue: rawIcon) ?? .none
        let enabled = shouldShowTabGraphic(forProfile: profile)
        switch icon {
        case .none:
            return nil
        case .automatic:
            if session.isTmuxClient {
                if let jobName = session.swiftState.tmuxMonitorCoordinator.tmuxForegroundJobMonitor()?.lastValue {
                    graphicSource.updateImage(forJobName: jobName, enabled: enabled)
                }
            } else if let provider = session.processInfoProvider {
                let rootPid = (session.genericScope.value(forVariableName: iTermVariableKeySessionEffectiveSessionRootPid) as? NSNumber)?.int32Value ?? 0
                graphicSource.updateImage(forProcessID: rootPid, enabled: enabled, processInfoProvider: provider)
            }
            return graphicSource.image
        case .custom:
            return customIconImage(forProfile: profile)
        @unknown default:
            return nil
        }
    }

    @objc func customIconImage() -> NSImage? {
        customIconImage(forProfile: session?.profile)
    }

    @objc(customIconImageForProfile:)
    func customIconImage(forProfile profile: [AnyHashable: Any]?) -> NSImage? {
        guard let profile else {
            return nil
        }
        if customIcon == nil {
            customIcon = iTermCacheableImage()
        }
        guard let path = iTermProfilePreferences.string(forKey: KEY_ICON_PATH, inProfile: profile) else {
            return nil
        }
        return customIcon?.image(atPath: path, of: NSSize(width: 16, height: 16), flipped: false)
    }

    @objc(updateGraphicForTmuxForegroundJob:)
    func updateGraphicForTmuxForegroundJob(_ command: String) {
        guard let session else {
            return
        }
        let enabled = shouldShowTabGraphic()
        if graphicSource.updateImage(forJobName: command, enabled: enabled) {
            session.delegate?.sessionDidChangeGraphic(session, shouldShow: enabled, image: tabGraphic())
        }
        session.delegate?.sessionJobDidChange(session)
    }

    @MainActor @objc func jobPidDidChange() {
        guard let session else {
            return
        }
        let pid = session.shell.foregroundRootPID
        let jobName = session.genericScope.value(forVariableName: iTermVariableKeySessionJob) as? String
        if pid > 0 || !(jobName?.isEmpty ?? true) {
            session.processInfoProvider?.setNeedsUpdate(true)
        }
        let enabled = shouldShowTabGraphic()
        if let provider = session.processInfoProvider,
           graphicSource.updateImage(forProcessID: pid, enabled: enabled, processInfoProvider: provider) {
            session.delegate?.sessionDidChangeGraphic(session, shouldShow: enabled, image: tabGraphic())
        }
        session.delegate?.sessionJobDidChange(session)
    }

    @objc func graphicSourceDidReload() {
        guard let session, let profile = session.profile else {
            return
        }
        let rawIcon = iTermProfilePreferences.unsignedInteger(forKey: KEY_ICON, inProfile: profile)
        let icon = iTermProfileIcon(rawValue: rawIcon) ?? .none
        let enabled = shouldShowTabGraphic()
        let tmuxJobName = session.swiftState.tmuxMonitorCoordinator.tmuxForegroundJobMonitor()?.lastValue
        let rootPid = (session.genericScope.value(forVariableName: iTermVariableKeySessionEffectiveSessionRootPid) as? NSNumber)?.int32Value
        let hasDeepestJob: Bool
        if let pid = rootPid, pid > 0, let provider = session.processInfoProvider {
            hasDeepestJob = MainActor.assumeIsolated {
                provider.deepestForegroundJob(for: pid) != nil
            }
        } else {
            hasDeepestJob = false
        }
        guard Self.shouldReloadAutomaticGraphic(
            icon: icon,
            exited: session.sessionExited,
            isTmuxClient: session.isTmuxClient,
            tmuxJobName: tmuxJobName,
            effectiveRootPid: rootPid,
            enabled: enabled,
            hasDeepestForegroundJob: hasDeepestJob
        ) else {
            return
        }
        let changed: Bool
        if session.isTmuxClient, let jobName = tmuxJobName {
            changed = graphicSource.updateImage(forJobName: jobName, enabled: enabled)
        } else if let pid = rootPid, let provider = session.processInfoProvider {
            changed = graphicSource.updateImage(forProcessID: pid, enabled: enabled, processInfoProvider: provider)
        } else {
            changed = false
        }
        if changed {
            session.delegate?.sessionDidChangeGraphic(session, shouldShow: enabled, image: graphicSource.image)
        }
    }
}

extension PTYSession {
    @objc(performBlockWithoutFocusReporting:)
    func performBlockWithoutFocusReporting(_ block: () -> Void) {
        swiftState.focusAndGraphicCoordinator.performBlockWithoutFocusReporting(block)
    }

    @objc(incrementDisableFocusReporting:)
    func incrementDisableFocusReporting(_ delta: Int) {
        swiftState.focusAndGraphicCoordinator.incrementDisableFocusReporting(delta)
    }

    @objc(setFocused:)
    func setFocused(_ focused: Bool) {
        swiftState.focusAndGraphicCoordinator.setFocused(focused)
    }

    // MARK: - Wave 29 Swift Implementations

    @objc(shouldShowTabGraphicForProfile:)
    func shouldShowTabGraphic(forProfile profile: [AnyHashable: Any]) -> Bool {
        swiftState.focusAndGraphicCoordinator.shouldShowTabGraphic(forProfile: profile)
    }

    @objc(tabGraphicForProfile:)
    func tabGraphic(forProfile profile: [AnyHashable: Any]) -> NSImage? {
        swiftState.focusAndGraphicCoordinator.tabGraphic(forProfile: profile)
    }

    @objc func customIconImage() -> NSImage? {
        swiftState.focusAndGraphicCoordinator.customIconImage()
    }

    @objc(customIconImageForProfile:)
    func customIconImage(forProfile profile: [AnyHashable: Any]) -> NSImage? {
        swiftState.focusAndGraphicCoordinator.customIconImage(forProfile: profile)
    }
}
