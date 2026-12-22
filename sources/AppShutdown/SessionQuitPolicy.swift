import Foundation

/// Closing a pane only detaches the view when its job has a background
/// owner. Keep automatic last-window termination separate from explicit Quit.
@MainActor
@objc final class SessionQuitPolicy: NSObject {
    struct Preferences {
        let confirmQuit: Bool
        let confirmWithoutWindows: Bool
        let confirmMultiple: Bool

        static var current: Preferences {
            Preferences(confirmQuit: iTermPreferences.bool(forKey: kPreferenceKeyPromptOnQuit),
                        confirmWithoutWindows: iTermPreferences.bool(forKey: kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows),
                        confirmMultiple: iTermPreferences.bool(forKey: kPreferenceKeyConfirmClosingMultipleTabs))
        }
    }

    static func running(_ background: [PTYSession]) -> [PTYSession] {
        background.filter { !$0.exited && !$0.isTmuxClient && !$0.isArchive }
    }

    private static var detached: [PTYSession] {
        iTermBuriedSessions.sharedInstance()?.buriedSessions() ?? []
    }

    @objc static var hasRunningBackgroundSessions: Bool { !running(detached).isEmpty }

    @objc(confirmationForApp:afterLastWindowClosed:preservingSessions:)
    static func confirmation(appName: String, afterLastWindowClosed automatic: Bool, preserving: Bool) -> String? {
        let windows = iTermController.sharedInstance()?.terminals() ?? []
        return confirmation(appName: appName, automatic: automatic, preserving: preserving,
                            windows: windows, background: detached, preferences: .current)
    }

    static func confirmation(appName: String, automatic: Bool, preserving: Bool, windows: [PseudoTerminal],
                             background: [PTYSession], preferences: Preferences) -> String? {
        // A synchronous close callback may see the same pane in both owners.
        let visible = Set(windows.flatMap { $0.allSessions() ?? [] }.map { ObjectIdentifier($0.live ?? $0) })
        let hidden = running(background).filter { !visible.contains(ObjectIdentifier($0)) }
        let explicit = !automatic && preferences.confirmQuit &&
            (!windows.isEmpty || !hidden.isEmpty || preferences.confirmWithoutWindows)
        let multiple = preferences.confirmMultiple && visible.count + hidden.count > 1
        guard explicit || multiple || windows.contains(where: { $0.promptOnCloseReason.hasReason }) ||
                hidden.contains(where: { $0.promptOnCloseReason.hasReason }) else { return nil }

        if preserving {
            let format = NSLocalizedString("Sessions will be restored automatically when %@ is relaunched.",
                                           comment: "Quit alert when jobs can be reattached")
            return String(format: format, appName)
        }
        if !hidden.isEmpty {
            return NSLocalizedString("All sessions will be closed, including background sessions.",
                                     comment: "Quit alert with running background sessions")
        }
        return NSLocalizedString("All sessions will be closed.", comment: "Quit alert when jobs will end")
    }
}
