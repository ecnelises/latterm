import AppKit

struct TerminalWindowMeasurements {
    let screen: NSRect
    let window: NSRect
    let cell: NSSize
    let grid: VT100GridSize

    func availableGrid(rounding rule: FloatingPointRoundingRule) -> VT100GridSize {
        func count(current: Int32, room: CGFloat, cell: CGFloat) -> Int32 {
            guard cell > 0, cell.isFinite else { return current }
            let count = (CGFloat(current) + room / cell).rounded(rule)
            guard count.isFinite else { return current }
            return Int32(min(CGFloat(Int32.max), max(CGFloat(Int32.min), count)))
        }
        return VT100GridSizeMake(count(current: grid.width, room: screen.width - window.width, cell: cell.width),
                                 count(current: grid.height, room: screen.height - window.height, cell: cell.height))
    }
}

@MainActor
protocol TerminalWindowResizeContext: AnyObject {
    var terminalWindowMeasurements: TerminalWindowMeasurements { get }
    var locksTerminalColumns: Bool { get }
    func screenWindowIsFullscreen() -> Bool
    func screenShouldInitiateWindowResize() -> PTYSessionResizePermission
    func confirmResize(whenInactive: Bool, once: @escaping () -> Void)
    func resizeTerminalGrid(_ size: VT100GridSize)
    func resizeTerminalFrame(_ size: NSSize)
}

enum TerminalResizeRequest {
    case cells(rows: Int32, columns: Int32)
    case points(NSSize)

    @MainActor
    func perform(in context: TerminalWindowResizeContext) {
        guard !context.screenWindowIsFullscreen() else { return }
        if case .cells = self, context.locksTerminalColumns { return }
        let permission = context.screenShouldInitiateWindowResize()
        switch permission {
        case .allowed:
            applyResize(in: context)
        case .denied, .deniedInactive:
            context.confirmResize(whenInactive: permission == .deniedInactive) { [weak context] in
                guard let context else { return }
                self.applyResize(in: context)
            }
        @unknown default:
            break
        }
    }

    @MainActor
    fileprivate func applyResize(in context: TerminalWindowResizeContext) {
        // The window may have moved displays while the confirmation was visible.
        let measurements = context.terminalWindowMeasurements
        switch self {
        case .cells(let rows, let columns):
            let maximum = measurements.availableGrid(rounding: .toNearestOrAwayFromZero)
            func count(_ value: Int32, current: Int32, maximum: Int32) -> Int32 {
                switch value {
                case -1: return current
                case 0: return maximum
                default: return value
                }
            }
            context.resizeTerminalGrid(VT100GridSizeMake(count(columns, current: measurements.grid.width, maximum: maximum.width),
                                                         count(rows, current: measurements.grid.height, maximum: maximum.height)))
        case .points(let proposed):
            func length(_ value: CGFloat, current: CGFloat, maximum: CGFloat) -> CGFloat {
                if value < 0 { return current }
                return value == 0 ? maximum : value
            }
            context.resizeTerminalFrame(NSSize(width: length(proposed.width, current: measurements.window.width,
                                                             maximum: measurements.screen.width),
                                               height: length(proposed.height, current: measurements.window.height,
                                                              maximum: measurements.screen.height)))
        }
    }
}

extension PTYSession: TerminalWindowResizeContext {
    var terminalWindowMeasurements: TerminalWindowMeasurements {
        TerminalWindowMeasurements(screen: screenWindowScreenFrame(), window: screenWindowFrame(), cell: screenCellSize(),
                                   grid: screen.size)
    }

    var locksTerminalColumns: Bool { view?.preferredWidth != nil }

    func resizeTerminalGrid(_ size: VT100GridSize) {
        _ = delegate?.sessionInitiatedResize(self, width: size.width, height: size.height)
    }

    func resizeTerminalFrame(_ size: NSSize) {
        delegate?.realParentWindow()?.setFrameSize(size)
    }

    @objc(terminalResizePermissionWhenFocused:)
    func terminalResizePermission(focused: Bool) -> PTYSessionResizePermission {
        let disabled = profile?[KEY_DISABLE_WINDOW_RESIZING]
        if (disabled as? NSNumber)?.boolValue == true || (disabled as? NSString)?.boolValue == true { return .denied }
        if !focused, iTermProfilePreferences.bool(forKey: KEY_DISABLE_UNFOCUSED_WINDOW_RESIZING, inProfile: profile ?? [:]) {
            return .deniedInactive
        }
        return .allowed
    }

    @objc(requestTerminalRows:columns:)
    func requestTerminal(rows: Int32, columns: Int32) {
        TerminalResizeRequest.cells(rows: rows, columns: columns).perform(in: self)
    }

    @objc(applyTerminalRows:columns:)
    func applyTerminal(rows: Int32, columns: Int32) {
        TerminalResizeRequest.cells(rows: rows, columns: columns).applyResize(in: self)
    }

    @objc(requestTerminalPointSize:)
    func requestTerminal(pointSize: NSSize) {
        TerminalResizeRequest.points(pointSize).perform(in: self)
    }

    func confirmResize(whenInactive: Bool, once: @escaping () -> Void) {
        let suppressionKey = whenInactive ? "NoSyncSuppressPromptToEnableUnfocusedResizing" : "NoSyncSuppressPromptToEnableResizing"
        let defaults = iTermUserDefaults.userDefaults()
        guard !defaults.bool(forKey: suppressionKey) else { return }
        let identifier = whenInactive ? "Resize Unfocused Window Announcement" : "Resize Window Announcement"
        let settingsKey = whenInactive ? KEY_DISABLE_UNFOCUSED_WINDOW_RESIZING : KEY_DISABLE_WINDOW_RESIZING
        let completion: (Int32) -> Void = { [weak self] selection in
            switch selection {
            case 0: once()
            case 1: self?.revealProfileSetting(withKey: settingsKey)
            case 2: defaults.set(true, forKey: suppressionKey)
            default: break
            }
        }
        let announcements = swiftState.announcementCoordinator
        if let existing = announcements.announcement(withIdentifier: identifier) {
            announcements.setCompletion(completion, in: existing, identifier: identifier)
        } else {
            let title = whenInactive ?
                "A program has tried to resize the window while this session was not active. Allow it?" :
                "A program has tried to resize the window. Allow it?"
            let announcement = iTermAnnouncementViewController.announcement(withTitle: title, style: .warning,
                                                                          withActions: ["_Allow Once", "_Open Settings", "Don’t Show This Again"],
                                                                          completion: completion)
            announcements.queueAnnouncement(announcement, identifier: identifier)
        }
    }
}
