//
//  PTYSessionActivityAndCadenceCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PTYSession.m (Wave 9) to isolate activity timestamps,
//  anti-idle / short-lived checks, live-resize state, and adaptive
//  frame-rate / throughput tracking.
//

import Cocoa

@objc final class PTYSessionActivityAndCadenceCoordinator: NSObject {
    private weak var session: PTYSession?

    @objc var lastInput: TimeInterval
    @objc var lastUserInput: TimeInterval = 0
    @objc var lastUpdate: TimeInterval
    @objc var lastScreenContentsChangeTime: TimeInterval
    @objc let creationDate: Date
    @objc let idleTime: TimeInterval
    @objc var inLiveResize: Bool = false
    @objc let useAdaptiveFrameRate: Bool
    @objc let adaptiveFrameRateThroughputThreshold: Int
    @objc var estimatedThroughput: Int = 0
    @objc var updateCount: Int32 = 0
    @objc var timerRunning: Bool = false
    @objc var activityInfo: iTermActivityInfo = iTermActivityInfo(lastNewline: 0, lastActivity: 0)

    @objc(initWithSession:)
    init(session: PTYSession) {
        self.session = session
        let now = Date.timeIntervalSinceReferenceDate
        self.lastInput = now
        self.lastUpdate = now
        self.lastScreenContentsChangeTime = NSDate.it_timeSinceBoot()
        self.creationDate = Date()
        self.idleTime = iTermAdvancedSettingsModel.idleTimeSeconds()
        self.useAdaptiveFrameRate = iTermAdvancedSettingsModel.useAdaptiveFrameRate()
        self.adaptiveFrameRateThroughputThreshold = Int(iTermAdvancedSettingsModel.adaptiveFrameRateThroughputThreshold())
        super.init()
    }

    // MARK: - Pure Policy Helpers

    static func isProcessing(now: TimeInterval, lastOutput: TimeInterval, idleTime: TimeInterval) -> Bool {
        return (now - lastOutput) < idleTime
    }

    static func isIdle(now: TimeInterval, lastOutput: TimeInterval, idleTime: TimeInterval) -> Bool {
        return (now - lastOutput) > (idleTime + 1)
    }

    static func isShortLived(elapsedSinceCreation: TimeInterval, threshold: TimeInterval) -> Bool {
        return elapsedSinceCreation < threshold
    }

    static func shouldSendAntiIdle(
        isTmuxGateway: Bool,
        now: TimeInterval,
        lastInput: TimeInterval,
        antiIdlePeriod: TimeInterval,
        gracePeriod: TimeInterval
    ) -> Bool {
        return !isTmuxGateway && now >= lastInput + antiIdlePeriod - gracePeriod
    }

    static func timeSinceLastUserInput(now: TimeInterval, lastUserInput: TimeInterval) -> TimeInterval {
        return lastUserInput == 0 ? .infinity : (now - lastUserInput)
    }

    // MARK: - Activity & Timing

    @objc func recordNewline() {
        activityInfo.lastNewline = NSDate.it_timeSinceBoot()
    }

    @objc func recordActivity() {
        activityInfo.lastActivity = NSDate.it_timeSinceBoot()
    }

    @objc func noteUserInput() {
        lastUserInput = NSDate.it_timeSinceBoot()
    }

    @objc func timeSinceLastUserInput() -> TimeInterval {
        return Self.timeSinceLastUserInput(now: NSDate.it_timeSinceBoot(), lastUserInput: lastUserInput)
    }

    @objc func markScreenContentsChanged() {
        lastScreenContentsChangeTime = NSDate.it_timeSinceBoot()
    }

    @objc func timeSinceLastScreenContentsChange() -> TimeInterval {
        return NSDate.it_timeSinceBoot() - lastScreenContentsChangeTime
    }

    @objc(isProcessingWithLastOutput:)
    func isProcessing(lastOutput: TimeInterval) -> Bool {
        return Self.isProcessing(
            now: Date.timeIntervalSinceReferenceDate,
            lastOutput: lastOutput,
            idleTime: idleTime
        )
    }

    @objc(isIdleWithLastOutput:)
    func isIdle(lastOutput: TimeInterval) -> Bool {
        return Self.isIdle(
            now: Date.timeIntervalSinceReferenceDate,
            lastOutput: lastOutput,
            idleTime: idleTime
        )
    }

    @objc func isShortLived() -> Bool {
        return Self.isShortLived(
            elapsedSinceCreation: Date().timeIntervalSince(creationDate),
            threshold: iTermAdvancedSettingsModel.shortLivedSessionDuration()
        )
    }

    @objc(shouldSendAntiIdleWithIsTmuxGateway:antiIdlePeriod:gracePeriod:)
    func shouldSendAntiIdle(
        isTmuxGateway: Bool,
        antiIdlePeriod: TimeInterval,
        gracePeriod: TimeInterval
    ) -> Bool {
        return Self.shouldSendAntiIdle(
            isTmuxGateway: isTmuxGateway,
            now: Date.timeIntervalSinceReferenceDate,
            lastInput: lastInput,
            antiIdlePeriod: antiIdlePeriod,
            gracePeriod: gracePeriod
        )
    }

    // MARK: - Cadence & Throughput

    @objc(recordUpdateAndShouldRefreshMetal:)
    func recordUpdateAndShouldRefreshMetal(useMetal: Bool) -> Bool {
        updateCount &+= 1
        return useMetal && (updateCount % 10 == 0)
    }

    @objc(recordEstimatedThroughput:)
    func recordEstimatedThroughput(_ throughput: Int) {
        estimatedThroughput = throughput
        session?.cadenceDidHandleInput(withThroughput: throughput)
    }

    @objc func willStartLiveResize() {
        if iTermAdvancedSettingsModel.trackingRunloopForLiveResize() {
            inLiveResize = true
            session?.cadenceWillStartLiveResize()
        }
    }

    @objc func didEndLiveResize() {
        if iTermAdvancedSettingsModel.trackingRunloopForLiveResize() {
            inLiveResize = false
            session?.cadenceLiveResizeDidEnd()
        }
        session?.swiftState.findCoordinator.refreshSearchAfterResize()
    }
}
