// Window-level playback and transport controls for Instant Replay.
import AppKit

@MainActor
@objc(TerminalInstantReplay)
final class TerminalInstantReplay: NSObject, InstantReplayControlsDelegate {
    private weak var terminal: PseudoTerminal?
    private var controls: InstantReplayControlsController?

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
    }

    @objc var isVisible: Bool { controls != nil }

    @objc func refresh() {
        controls?.refresh()
    }

    @objc func close() {
        controls?.close()
    }

    @objc func setVisible(_ visible: Bool) {
        guard visible != isVisible, let terminal else { return }
        if visible {
            let controller = InstantReplayControlsController(playback: self)
            controls = controller
            if let panel = controller.window, let hostWindow = terminal.window {
                let tabOrigin = terminal.tabView()?.convert(NSPoint.zero, to: nil) ?? .zero
                let origin = Self.panelOrigin(size: panel.frame.size,
                                              host: hostWindow.frame,
                                              screen: hostWindow.screen?.visibleFrame ?? .zero,
                                              tabOriginY: hostWindow.convertPoint(toScreen: tabOrigin).y)
                panel.setFrameOrigin(origin)
            }
            controller.window?.orderFront(nil)
            refresh()
        } else {
            close()
        }
        focusCurrentSession()
    }

    private static func panelOrigin(size: NSSize, host: NSRect, screen: NSRect, tabOriginY: CGFloat) -> NSPoint {
        let x = host.minX + ((host.width - size.width) / 2).rounded()
        if screen.minY + size.height < host.minY {
            return NSPoint(x: x, y: host.minY - size.height)
        }
        if screen.maxY > host.maxY + size.height {
            return NSPoint(x: x, y: host.maxY)
        }
        return NSPoint(x: x, y: tabOriginY - size.height)
    }

    @objc func synchronizeVisibility() {
        let session = terminal?.currentSession()
        setVisible(session?.live != nil && session?.dvr != nil)
    }

    @objc func begin(_ session: PTYSession) {
        guard let terminal, let dvr = session.screen.dvr, dvr.lastTimeStamp != 0,
              let tab = terminal.tab(for: session), tab.activeSession === session,
              let synthetic = makeSyntheticSession(for: session) else { return }
        // Fitting the synthetic pane can shrink the window because it lacks the live pane’s chrome.
        if let frame = terminal.window?.frame {
            synthetic.savedWindowFrameForInstantReplay = NSValue(rect: frame)
        }
        guard tab.install(synthetic, replacing: session) else { return }
        synthetic.setDvr(dvr, live: session)
        setVisible(true)
    }

    @objc func advance(_ direction: Int32) {
        guard let session = terminal?.currentSession() else { return }
        if session.live == nil {
            guard direction <= 0 else {
                RLog("Beep: no time travel allowed")
                NSSound.beep()
                return
            }
            begin(session)
        }
        guard let replay = terminal?.currentSession(), replay.dvr != nil else { return }
        replay.irAdvance(direction)
    }

    private func focusCurrentSession() {
        terminal?.window?.makeFirstResponder(terminal?.currentSession()?.mainResponder)
    }

    func replayControlsDidClose() {
        // Clear ownership before restoring the live pane. The swap can synchronously
        // ask us to hide the controls again.
        controls = nil
        guard recording != nil else { return }
        terminal?.replaceSyntheticActiveSessionWithLiveSessionIfNeeded()
    }

    @objc(step:)
    func step(_ direction: Int32) {
        advance(direction)
        focusCurrentSession()
    }

    var recording: DVR? { terminal?.currentSession()?.dvr }

    var playbackTimestamp: Int64? { terminal?.currentSession()?.dvrDecoder?.timestamp }

    func seek(to fraction: Double) {
        guard let session = terminal?.currentSession() else { return }
        if session.live == nil {
            begin(session)
        }
        guard let replay = terminal?.currentSession(), let dvr = replay.dvr else { return }
        let first = dvr.firstTimeStamp
        let last = dvr.lastTimeStamp
        // Handle both endpoints exactly even when a long recording exceeds Float precision.
        let timestamp = fraction >= 1 ? last : first + Int64(Double(last - first) * max(0, fraction))
        _ = replay.irSeekTo(atLeast: timestamp)
    }

    func export(from start: Int64, to end: Int64) {
        guard let terminal, let live = terminal.currentSession()?.live else { return }
        iTermRecordingCodec.exportRecording(live, from: start, to: end, window: terminal.window)
    }
}

// Replay, selection zoom and filters share a synthetic pane. Only replay
// snapshots the window frame, because entering it can resize the window.
extension TerminalInstantReplay {
    private func profile(for live: PTYSession) -> [AnyHashable: Any] {
        if var profile = live.profile {
            if live.isDivorced {
                // Two session-specific profiles cannot share a GUID.
                profile[KEY_GUID] = UUID().uuidString
                ProfileModel.sessionsInstance()?.addBookmark(profile)
            }
            return profile
        }
        if let profile = ProfileModel.sharedInstance()?.defaultBookmark() { return profile }
        let defaults = NSMutableDictionary()
        ITAddressBookMgr.setDefaultsInBookmark(defaults)
        defaults[KEY_GUID] = ProfileModel.freshGuid()
        return defaults as? [AnyHashable: Any] ?? [:]
    }

    @objc(makeSyntheticSessionFor:)
    func makeSyntheticSession(for live: PTYSession) -> PTYSession? {
        guard let terminal, let tab = terminal.tab(for: live), tab.realParentWindow() === terminal,
              let source = live.view, tab.session(for: source) === live,
              source.isDescendant(of: tab.realRootView) else { return nil }
        let profile = profile(for: live)
        guard iTermSessionLauncher.profileIsWellFormed(profile),
              let synthetic = PTYSession(synthetic: true) else { return nil }
        synthetic.profile = profile
        terminal.setupSession(synthetic, with: nil)
        synthetic.setSize(live.screen.size)
        if let view = synthetic.view {
            view.viewId = source.viewId
            _ = view.setShowTitle(source.showTitle(), adjustScrollView: true)
            _ = view.setShowBottomStatusBar(source.showBottomStatusBar(), adjustScrollView: true)
            view.updateFindDriver()
        }
        synthetic.setSessionSpecificProfileValues([KEY_SCROLLBACK_LINES: 0])
        synthetic.delegate = tab
        return synthetic
    }

    @objc(restoreIfNeeded:)
    func restoreIfNeeded(_ synthetic: PTYSession?) {
        guard let synthetic, let live = synthetic.live, let terminal else { return }
        let readOnly = live.screen.dvr?.readOnly == true
        guard restore(live, replacing: synthetic) else { return }
        if readOnly { DispatchQueue.main.async { [weak terminal] in terminal?.close() } }
    }

    @discardableResult
    @objc(restoreLiveSession:replacing:)
    func restore(_ live: PTYSession, replacing synthetic: PTYSession) -> Bool {
        guard let terminal, let tab = terminal.tab(for: synthetic), tab.realParentWindow() === terminal,
              synthetic.live === live else { return false }
        let focused = tab === terminal.currentTab() && tab.activeSession === synthetic
        let frame = focused && !tab.isMaximized ? synthetic.savedWindowFrameForInstantReplay?.rectValue : nil
        guard tab.showLiveSession(live, inPlaceOf: synthetic) else { return false }
        live.restoreState(forZoom: synthetic.savedStateForZoom)
        synthetic.softTerminate()
        if let frame { terminal.window?.setFrame(frame, display: true) }
        if focused { refresh() }
        return true
    }

    @objc(restorePanesBeforeClosingTab:)
    func restorePanesBeforeClosing(_ tab: PTYTab) {
        for pane in tab.sessions() ?? [] {
            var current = pane
            while let live = current.live, restore(live, replacing: current) {
                current = live
            }
            if current !== pane, current.live == nil {
                current.view?.findDriver?.setFilterWithoutSideEffects("")
            }
        }
    }

    @objc func zoomOnSelection() {
        guard let live = terminal?.currentSession(),
              let selection = live.textview?.selection.allSubSelections.last else { return }
        VT100GridAbsCoordRangeTryMakeRelative(selection.absRange.coordRange,
                                              live.screen.totalScrollbackOverflow()) { [self] range in
            let start = Int(range.start.y)
            let end = Int(range.end.y)
            guard start >= 0, end >= start else { return }
            zoom(on: NSRange(location: start, length: end - start + 1), in: live)
        }
    }

    func zoom(on lines: NSRange, in live: PTYSession) {
        guard let tab = terminal?.tab(for: live), tab.activeSession === live,
              let synthetic = makeSyntheticSession(for: live) else { return }
        let state = live.stateToSaveForZoom
        live.resetMode()
        synthetic.screen.performBlock(joinedThreads: { _, state, _ in
            state.cursorVisible = false
        })
        synthetic.appendLines(in: lines, from: live)
        guard tab.install(synthetic, replacing: live) else { return }
        synthetic.savedStateForZoom = state
    }
}
