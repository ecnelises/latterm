import AppKit

/// Routes terminal events to the one visible editor. A profile shortcut can
/// load the panel offscreen, which must not opt it into session tracking.
@objc final class SessionEditorCoordinator: NSObject {
    @objc static func open(_ session: PTYSession, makeKey: Bool) {
        guard session.profile != nil else { return }
        let panel = PreferencePanel.sessionsInstance()
        panel.bindSession(session, selectGeneralTab: makeKey, showWindow: true)
        if makeKey { panel.window?.makeKeyAndOrderFront(nil) }
    }

    @objc static func follow(_ session: PTYSession?) {
        guard let panel = PreferencePanel.visibleSessionEditor(),
              !iTermAdvancedSettingsModel.pinEditSession(),
              let session, session.profile != nil else { return }
        panel.bindSession(session, selectGeneralTab: false, showWindow: false)
    }

    @objc static func didTerminate(_ session: PTYSession, replacement: PTYSession?) {
        guard let panel = PreferencePanel.visibleSessionEditor(),
              let guid = session.profile?[KEY_GUID] as? String,
              panel.currentProfileGuid == guid else { return }
        if let replacement, replacement !== session, replacement.profile != nil {
            panel.bindSession(replacement, selectGeneralTab: false, showWindow: false)
        } else {
            panel.close()
        }
    }

    @objc static func refresh(_ session: PTYSession) {
        guard session.isDivorced, let panel = PreferencePanel.visibleSessionEditor(),
              let guid = session.profile?[KEY_GUID] as? String,
              panel.currentProfileGuid == guid else { return }
        panel.underlyingProfileDidChange()
    }
}
