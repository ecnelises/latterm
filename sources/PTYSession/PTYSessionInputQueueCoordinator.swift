//
//  PTYSessionInputQueueCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 8) to isolate input buffering,
//  deferred write data queue, composer command queue,
//  and dock/visual attention requests.
//

import Cocoa

@objc final class PTYSessionInputQueueCoordinator: NSObject {
    private weak var session: PTYSession?

    @objc var buffering: Bool = false
    private var dataQueue = FIFOQueue<Data>()
    private var commandQueue = FIFOQueue<String>()
    private var sshWriteQueue = Data()
    @objc private(set) var generation = 0
    private(set) var pendingPastes = 0
    @objc private(set) var lastNonFocusReportingWrite: Date?

    private var requestAttentionId: Int = 0

    var queuedDataCount: Int { dataQueue.count }
    var queuedCommandCount: Int { commandQueue.count }

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        super.init()
    }

    // MARK: - Pure Policy Helpers

    static func shouldDeferWrite(
        buffering: Bool,
        sendingIsBlocked: Bool,
        bracketedPastePending: Int,
        reporting: Bool
    ) -> Bool {
        return !reporting && !shouldFlushDataQueue(buffering: buffering,
                                                  sendingIsBlocked: sendingIsBlocked,
                                                  bracketedPastePending: bracketedPastePending)
    }

    static func shouldFlushDataQueue(
        buffering: Bool,
        sendingIsBlocked: Bool,
        bracketedPastePending: Int
    ) -> Bool {
        return !buffering && !sendingIsBlocked && bracketedPastePending == 0
    }

    // MARK: - Input Buffer & Data Queue

    @objc(acceptsInputForGeneration:)
    func acceptsInput(for generation: Int) -> Bool {
        generation == self.generation && session?.exited == false
    }

    func discardPendingInput() {
        // Buffering is a pane preference. Only its contents belong to the task.
        generation += 1
        pendingPastes = 0
        dataQueue.removeAll()
        commandQueue.removeAll()
        clearSSHWriteQueue()
        lastNonFocusReportingWrite = nil
    }

    func submit(_ data: Data, reporting: Bool, queueForSSH: Bool) {
        guard let session, !session.exited else { return }
        if queueForSSH {
            sshWriteQueue.append(data)
            return
        }
        if Self.shouldDeferWrite(buffering: buffering,
                                 sendingIsBlocked: session.screen.sendingIsBlocked,
                                 bracketedPastePending: pendingPastes,
                                 reporting: reporting) {
            DLog("Deferring \(data.count) input bytes")
            dataQueue.enqueue(data)
        } else {
            write(data, to: session)
        }
    }

    private func write(_ data: Data, to session: PTYSession) {
        if data.contains(0x0d) || data.contains(0x0a) {
            session.swiftState.activityAndCadenceCoordinator.recordNewline()
        }
        if !session.swiftState.focusAndGraphicCoordinator.reportingFocus {
            lastNonFocusReportingWrite = Date()
        }
        session.shell.write(data)
    }

    /// Apply the same gates as a normal write before fetching the next
    /// archive block. Blocked sessions must not accumulate the entire upload.
    @MainActor var readyForUpload: Bool {
        guard let session, canWriteUploadPacket else { return false }
        if session.isTmuxClient {
            // The client task is virtual. The gateway's PTY is where these
            // packets can actually accumulate.
            guard let gateway = session.tmuxGateway else { return false }
            return gateway.swiftState.inputQueueCoordinator.canWriteUploadPacket
        }
        return true
    }

    @MainActor private var canWriteUploadPacket: Bool {
        guard let session, !session.exited, dataQueue.isEmpty,
              Self.shouldFlushDataQueue(buffering: buffering,
                                        sendingIsBlocked: session.screen.sendingIsBlocked,
                                        bracketedPastePending: pendingPastes) else { return false }
        if let conductor = session.conductor {
            // A framed SSH connection keeps queueWrites set even after setup.
            // Its sendKeys path bypasses the pre-handshake SSH input buffer.
            guard conductor.handlesKeystrokes else { return false }
            var hop: Conductor? = conductor
            while let current = hop {
                guard current.queue.isEmpty else { return false }
                hop = current.parent
            }
        } else if !sshWriteQueue.isEmpty {
            return false
        }
        return session.isTmuxClient || session.shell.writeBufferHasRoom
    }

    func beginBracketedPaste() -> Int {
        pendingPastes += 1
        return generation
    }

    func bracketedPasteDidExpect(generation: Int) {
        // The main queue may already hold this callback even after cancellation.
        guard generation == self.generation else { return }
        it_assert(pendingPastes > 0, "Unbalanced bracketed paste callback")
        pendingPastes -= 1
        flushDataQueueIfReady()
    }

    // All three gates must open before ordinary input can follow a report.
    @objc func flushDataQueueIfReady() {
        guard let session else { return }
        while !dataQueue.isEmpty,
              Self.shouldFlushDataQueue(buffering: buffering,
                                        sendingIsBlocked: session.screen.sendingIsBlocked,
                                        bracketedPastePending: pendingPastes),
              let data = dataQueue.dequeue() {
            write(data, to: session)
        }
    }

    @objc func toggleBufferInput() {
        buffering.toggle()
        session?.requestRedraw()
        flushDataQueueIfReady()
    }

    func flushSSHWriteQueue() {
        guard let session, !sshWriteQueue.isEmpty else { return }
        let bytes = sshWriteQueue
        sshWriteQueue = Data()
        write(bytes, to: session)
    }

    func clearSSHWriteQueue() {
        sshWriteQueue = Data()
    }

    // MARK: - Composer Command Queue

    @objc(enqueueCommand:)
    func enqueueCommand(_ command: String) {
        guard session?.exited == false else { return }
        commandQueue.enqueue(command)
    }

    @objc func dequeueNextCommand() -> String? {
        commandQueue.dequeue()
    }

    // MARK: - Attention Requests

    @objc(screenRequestAttention:)
    func screenRequestAttention(_ request: VT100AttentionRequestType) {
        switch request {
        case .fireworks:
            session?.showTextViewFireworks()
        case .stopBouncingDockIcon:
            let identifier = requestAttentionId
            MainActor.assumeIsolated {
                NSApp.cancelUserAttentionRequest(identifier)
            }
        case .startBouncingDockIcon:
            requestAttentionId = MainActor.assumeIsolated {
                NSApp.requestUserAttention(.criticalRequest)
            }
        case .bounceOnceDockIcon:
            MainActor.assumeIsolated {
                _ = NSApp.requestUserAttention(.informationalRequest)
            }
        case .flash:
            session?.beginFlashingFullScreenIndicator()
        @unknown default:
            it_assert(false, "Unexpected attention request \(request.rawValue)")
        }
    }
}
