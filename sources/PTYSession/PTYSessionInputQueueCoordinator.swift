//
//  PTYSessionInputQueueCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 8) to isolate input buffering,
//  deferred write data queue, composer command queue, exec-failure state,
//  and dock/visual attention requests.
//

import Cocoa

@objc final class PTYSessionInputQueueCoordinator: NSObject {
    private weak var session: PTYSession?

    @objc var buffering: Bool = false
    @objc var execDidFail: Bool = false
    private var dataQueue: [Data] = []
    private var commandQueue: [String] = []
    private var requestAttentionId: Int = 0

    @objc var queuedDataCount: Int { dataQueue.count }
    @objc var queuedCommandCount: Int { commandQueue.count }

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
        return (buffering || sendingIsBlocked || bracketedPastePending > 0) && !reporting
    }

    static func shouldFlushDataQueue(
        buffering: Bool,
        sendingIsBlocked: Bool,
        bracketedPastePending: Int
    ) -> Bool {
        return !buffering && !sendingIsBlocked && bracketedPastePending == 0
    }

    // MARK: - Input Buffer & Data Queue

    @objc(shouldDeferWriteWithBracketedPastePending:reporting:)
    func shouldDeferWrite(bracketedPastePending: Int, reporting: Bool) -> Bool {
        let blocked = session?.screenSendingIsBlocked ?? false
        return Self.shouldDeferWrite(
            buffering: buffering,
            sendingIsBlocked: blocked,
            bracketedPastePending: bracketedPastePending,
            reporting: reporting
        )
    }

    @objc(enqueueData:)
    func enqueueData(_ data: Data) {
        dataQueue.append(data)
    }

    @objc func sendDataQueue() {
        let queued = dataQueue
        dataQueue.removeAll()
        for data in queued {
            session?.writeQueuedInputData(data)
        }
    }

    @objc(flushDataQueueIfReadyWithBracketedPastePending:)
    func flushDataQueueIfReady(bracketedPastePending: Int) {
        let blocked = session?.screenSendingIsBlocked ?? false
        if Self.shouldFlushDataQueue(
            buffering: buffering,
            sendingIsBlocked: blocked,
            bracketedPastePending: bracketedPastePending
        ) {
            sendDataQueue()
        }
    }

    @objc func toggleBufferInput() {
        buffering.toggle()
        session?.requestRedraw()
        if !buffering && !(session?.screenSendingIsBlocked ?? false) {
            sendDataQueue()
        }
    }

    // MARK: - Composer Command Queue

    @objc(enqueueCommand:)
    func enqueueCommand(_ command: String) {
        commandQueue.append(command)
    }

    @objc func dequeueNextCommand() -> String? {
        guard !commandQueue.isEmpty else {
            return nil
        }
        return commandQueue.removeFirst()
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
