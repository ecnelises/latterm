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
              let synthetic = terminal.syntheticSession(for: session) else { return }
        // Fitting the synthetic pane can shrink the window because it lacks the live pane’s chrome.
        if let frame = terminal.window?.frame {
            synthetic.savedWindowFrameForInstantReplay = NSValue(rect: frame)
        }
        tab.setDvrIn(synthetic)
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
