import AppKit

// One registration with a recorder per replay pane. Replacing or closing a
// replay must release its decoder even if no frame was available.
@objc(PTYSessionReplay)
final class PTYSessionReplay: NSObject {
    @objc let recording: DVR
    @objc let decoder: DVRDecoder

    @objc(initWithRecording:)
    init?(recording: DVR?) {
        guard let recording, let decoder = recording.getDecoder() else { return nil }
        self.recording = recording
        self.decoder = decoder
    }

    deinit {
        recording.release(decoder)
    }

    @MainActor
    @objc(advance:inSession:)
    static func advance(_ direction: Int32, in session: PTYSession) {
        guard let decoder = session.dvrDecoder else {
            guard direction < 0 else {
                NSSound.beep()
                return
            }
            let window = session.delegate?.realParentWindow()
            window?.replay(session)
            if let replay = window?.currentSession(), replay !== session, replay.dvrDecoder != nil {
                replay.irAdvance(direction)
            }
            return
        }
        guard direction > 0 ? decoder.next() : decoder.prev() else {
            NSSound.beep()
            return
        }
        display(decoder.frame, in: session)
    }

    @MainActor
    @objc(seek:inSession:)
    func seek(_ timestamp: Int64, in session: PTYSession) -> Int64 {
        if decoder.seek(timestamp) {
            Self.display(decoder.frame, in: session)
        }
        return decoder.timestamp
    }

    @MainActor
    private static func display(_ frame: DVRDecodedFrame?, in session: PTYSession) {
        guard let frame else { return }
        session.resetMode()
        session.screen.performBlock(joinedThreads: { _, state, _ in
            let window = session.delegate?.realParentWindow()
            let info = frame.info
            if session.live?.isTmuxClient != true && (info.width != state.width || info.height != state.height) {
                _ = window?.sessionInitiatedResize(session, width: info.width, height: info.height)
            }
            state.applyReplay(frame)
            window?.clearTransientTitle()
            window?.setWindowTitle()
        })
    }
}
