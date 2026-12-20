//
//  PTYSessionTmuxMonitorCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 9) to isolate tmux status bar, title,
//  foreground job, pane index, pane key mode, and user option monitors.
//

import Cocoa

@objc final class PTYSessionTmuxMonitorCoordinator: NSObject {
    private weak var session: PTYSession?

    @objc var tmuxTitleOutOfSync: Bool = false
    private var tmuxStatusBarMonitor: iTermTmuxStatusBarMonitor?
    private var tmuxTitleMonitor: iTermTmuxOptionMonitor?
    private var tmuxForegroundJobMonitorStorage: iTermTmuxOptionMonitor?
    private var paneIndexMonitor: iTermTmuxOptionMonitor?
    private var paneKeyModeMonitor: iTermTmuxOptionMonitor?
    @objc private(set) var tmuxPaneKeyMode: TmuxPaneKeyMode?
    private var userTmuxOptionMonitors: [iTermTmuxOptionMonitor] = []

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - Pure Helpers

    static func paneTargetString(for pane: Int32) -> String {
        return "%\(pane)"
    }

    static func supportsTmuxStatusBarMonitor(minimumServerVersion: Double?) -> Bool {
        return (minimumServerVersion ?? 0) >= 2.9
    }

    static func effectiveTmuxPaneKeyMode(
        isTmuxClient: Bool,
        serverEncodesAllKeys: Bool,
        paneKeyMode: TmuxPaneKeyMode?
    ) -> TmuxPaneKeyMode? {
        return (isTmuxClient && serverEncodesAllKeys) ? paneKeyMode : nil
    }

    // MARK: - Lifecycle

    @objc func invalidateAll() {
        tmuxStatusBarMonitor?.active = false
        tmuxStatusBarMonitor = nil
        tmuxForegroundJobMonitorStorage?.invalidate()
        tmuxForegroundJobMonitorStorage = nil
        paneIndexMonitor?.invalidate()
        paneIndexMonitor = nil
        paneKeyModeMonitor?.invalidate()
        paneKeyModeMonitor = nil
        tmuxTitleMonitor?.invalidate()
        tmuxTitleMonitor = nil
        for monitor in userTmuxOptionMonitors {
            monitor.invalidate()
        }
        userTmuxOptionMonitors.removeAll()
        tmuxTitleOutOfSync = false
        tmuxPaneKeyMode = nil
    }

    @objc(setStatusBarMonitorActive:)
    func setStatusBarMonitorActive(_ active: Bool) {
        tmuxStatusBarMonitor?.active = active
    }

    @objc func updateTitleMonitorOnce() {
        tmuxTitleMonitor?.updateOnce()
    }

    // MARK: - Monitor Installation

    func installTmuxStatusBarMonitor() {
        it_assert(tmuxStatusBarMonitor == nil, "tmuxStatusBarMonitor should not be installed twice")
        guard let session,
              let controller = session.tmuxController,
              let gateway = controller.gateway,
              Self.supportsTmuxStatusBarMonitor(minimumServerVersion: gateway.minimumServerVersion?.doubleValue) else {
            return
        }
        let monitor = iTermTmuxStatusBarMonitor(gateway: gateway, scope: session.genericScope)
        let profile = session.profile ?? [:]
        monitor.active = iTermProfilePreferences.bool(forKey: KEY_SHOW_STATUS_BAR, inProfile: profile)
        tmuxStatusBarMonitor = monitor

        if iTermPreferences.bool(forKey: kPreferenceKeyUseTmuxStatusBar) ||
            iTermStatusBarLayout.shouldOverrideLayout(profile[KEY_STATUS_BAR_LAYOUT] as? [AnyHashable: Any] ?? [:]) {
            let layout = iTermStatusBarLayout.tmuxLayout(
                with: controller,
                scope: nil,
                window: session.delegate?.tmuxWindow() ?? 0
            )
            session.setSessionSpecificProfileValues([KEY_STATUS_BAR_LAYOUT: layout.dictionaryValue()])
        }
    }

    func installTmuxForegroundJobMonitor() {
        guard tmuxForegroundJobMonitorStorage == nil,
              let session,
              session.shouldShowTabGraphic,
              let gateway = session.tmuxController?.gateway else {
            return
        }
        let monitor = iTermTmuxOptionMonitor(
            gateway: gateway,
            scope: session.genericScope,
            fallbackVariableName: nil,
            format: "#{pane_current_command}",
            target: Self.paneTargetString(for: session.tmuxPane),
            variableName: iTermVariableKeySessionJob
        ) { [weak session] command in
            session?.swiftState.focusAndGraphicCoordinator.updateGraphicForTmuxForegroundJob(command)
        }
        tmuxForegroundJobMonitorStorage = monitor
        if iTermAdvancedSettingsModel.pollForTmuxForegroundJob() {
            monitor.startTimerIfSubscriptionsUnsupported()
        }
        monitor.updateOnce()
    }

    @objc func tmuxForegroundJobMonitor() -> iTermTmuxOptionMonitor? {
        guard let session,
              session.isTmuxClient,
              session.tmuxController != nil else {
            return nil
        }
        if let existing = tmuxForegroundJobMonitorStorage {
            return existing
        }
        guard session.shouldShowTabGraphic else {
            return nil
        }
        installTmuxForegroundJobMonitor()
        return tmuxForegroundJobMonitorStorage
    }

    func installOtherTmuxMonitors() {
        guard let session,
              let gateway = session.tmuxController?.gateway,
              gateway.supportsSubscriptions(),
              paneIndexMonitor == nil else {
            return
        }
        let target = Self.paneTargetString(for: session.tmuxPane)
        let indexMonitor = iTermTmuxOptionMonitor(
            gateway: gateway,
            scope: session.genericScope,
            fallbackVariableName: nil,
            format: "#{pane_index}",
            target: target,
            variableName: iTermVariableKeySessionTmuxWindowPaneIndex,
            block: nil
        )
        paneIndexMonitor = indexMonitor
        indexMonitor.updateOnce()

        let keyModeMon = iTermTmuxOptionMonitor(
            gateway: gateway,
            scope: session.genericScope,
            fallbackVariableName: nil,
            format: "#{pane_key_mode}",
            target: target,
            variableName: nil
        ) { [weak self] paneKeyMode in
            self?.setTmuxPaneKeyModeString(paneKeyMode)
        }
        paneKeyModeMonitor = keyModeMon
        keyModeMon.updateOnce()
    }

    func setTmuxPaneKeyModeString(_ paneKeyMode: String?) {
        tmuxPaneKeyMode = TmuxPaneKeyMode.mode(for: paneKeyMode)
    }

    @objc func effectiveTmuxPaneKeyMode() -> TmuxPaneKeyMode? {
        guard let session else {
            return nil
        }
        let serverEncodesAllKeys = session.tmuxController?.gateway?.serverEncodesAllKeys() ?? false
        return Self.effectiveTmuxPaneKeyMode(
            isTmuxClient: session.isTmuxClient,
            serverEncodesAllKeys: serverEncodesAllKeys,
            paneKeyMode: tmuxPaneKeyMode
        )
    }

    func installTmuxTitleMonitor() {
        guard tmuxTitleMonitor == nil,
              let session,
              let gateway = session.tmuxController?.gateway else {
            return
        }
        let monitor = iTermTmuxOptionMonitor(
            gateway: gateway,
            scope: session.genericScope,
            fallbackVariableName: nil,
            format: "#{pane_title}",
            target: Self.paneTargetString(for: session.tmuxPane),
            variableName: iTermVariableKeySessionTmuxPaneTitle
        ) { [weak session] title in
            guard let session else { return }
            // The edit-session dialog reads this key lazily. The monitor already
            // published the live title, so avoid a profile reload and relayout.
            session.setSessionSpecificProfileValues([KEY_TMUX_PANE_TITLE: title], reload: false)
            session.delegate?.sessionDidUpdatePaneTitle(session)
        }
        tmuxTitleMonitor = monitor
        monitor.updateOnce()
    }

    // MARK: - Title Sync & User Option Monitors

    @objc(profileSessionNameDidEndEditingWithGuid:)
    func profileSessionNameDidEndEditing(guid: String) {
        guard tmuxTitleOutOfSync,
              let session,
              session.isTmuxClient,
              let profileGuid = session.profile?[KEY_GUID] as? String,
              guid == profileGuid,
              let controller = session.tmuxController else {
            return
        }
        let bookmark = ProfileModel.sessionsInstance()?.bookmark(withGuid: guid)
        let name = bookmark?[KEY_NAME] as? String
        if controller.canRenamePane() {
            controller.renamePane(session.tmuxPane, toTitle: name)
            tmuxTitleMonitor?.updateOnce()
        } else {
            controller.renameWindow(withId: session.delegate?.tmuxWindow() ?? 0, inSessionNumber: nil, toName: name)
        }
        tmuxTitleOutOfSync = false
    }

    @objc(valueForTmuxFormat:vendor:variableName:error:)
    func value(forTmuxFormat tmuxFormat: String, vendor: iTermVariableVendor?, variableName: String?) throws -> String {
        guard let session, let gateway = session.tmuxController?.gateway else {
            throw NSError(
                domain: "com.iterm2.bind-tmux-format",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "Session is not a tmux client"]
            )
        }
        let existing = userTmuxOptionMonitors.first { $0.format == tmuxFormat }
        let monitor: iTermTmuxOptionMonitor
        if let existing {
            monitor = existing
        } else {
            let created = iTermTmuxOptionMonitor(
                gateway: gateway,
                scope: vendor,
                fallbackVariableName: nil,
                format: tmuxFormat,
                target: Self.paneTargetString(for: session.tmuxPane),
                variableName: variableName
            ) { _ in }
            userTmuxOptionMonitors.append(created)
            monitor = created
        }
        return monitor.lastValue ?? ""
    }
}
