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

    // MARK: - Wave 21: Display & Executor Updates

    static func shouldRemainActiveAfterDisplayUpdate(
        somethingIsBlinking: Bool,
        transientTitle: Bool,
        animationPlaying: Bool
    ) -> Bool {
        return somethingIsBlinking || transientTitle || animationPlaying
    }

    static func shouldRecordNewOutputFromExecutor(
        bytesExecuted: Int,
        timeSinceLastJiggle: TimeInterval
    ) -> Bool {
        return bytesExecuted > 0 && timeSinceLastJiggle > 0.25
    }

    static func shouldMarkProcessInfoNeedsUpdate(
        bytesExecuted: Int,
        titleRootPID: pid_t,
        jobName: String?
    ) -> Bool {
        return bytesExecuted > 0 && (titleRootPID > 0 || (jobName?.isEmpty == false))
    }

    @MainActor
    @objc(updateDisplayBecause:)
    func updateDisplayBecause(_ reason: String) {
        guard let session else {
            return
        }
        DLog("updateDisplayBecause:\(reason) \(session.cadenceController)")
        if recordUpdateAndShouldRefreshMetal(useMetal: session.useMetal) {
            session.saveUpdateDisplayCadenceLog()
        }
        timerRunning = true

        DLog("Session \(session) calling refresh")
        let somethingIsBlinking = session.textview?.refresh() ?? false

        if !session.isTmuxGateway {
            session.delegate?.updateLabelAttributes()
        }

        if session.delegate?.sessionIsActive(inTab: session) == true {
            session.pollTitleRefresh()
        } else {
            session.setCurrentForegroundJobProcessInfoFromCachedProvider()
            session.view?.setTitle(session.nameController.presentationSessionTitle)
        }

        let transientTitle = session.delegate?.realParentWindow()?.isShowingTransientTitle() ?? false
        let animationPlaying = session.textview?.getAndResetDrawingAnimatedImageFlag() ?? false
        session.active = Self.shouldRemainActiveAfterDisplayUpdate(
            somethingIsBlinking: somethingIsBlinking,
            transientTitle: transientTitle,
            animationPlaying: animationPlaying
        )

        if session.view?.findViewIsHidden == true {
            session.stopContinuousTailFind()
        }
        session.updateDebouncedPasswordInput()
        timerRunning = false
    }

    @MainActor
    @objc(handleScreenExecutorDidUpdate:)
    func handleScreenExecutorDidUpdate(_ update: VT100ScreenTokenExecutorUpdate) {
        guard let session else {
            return
        }
        DLog("screenExecutorDidUpdate")
        estimatedThroughput = update.estimatedThroughput
        DLog("estimated throughput: \(update.estimatedThroughput)")

        let bytesExecuted = update.numberOfBytesExecutedExcludingInBandSignaling
        if bytesExecuted > 0 {
            DLog("Session \(session) (\(session.nameController.presentationSessionTitle ?? "")) is processing")
            let recordNewOutput = Self.shouldRecordNewOutputFromExecutor(
                bytesExecuted: bytesExecuted,
                timeSinceLastJiggle: session.shell.winSizeController?.timeSinceLastJiggle ?? 0
            )
            session.recordExecutorOutputActivity(withNewOutput: recordNewOutput)
            session.active = true
            if Self.shouldMarkProcessInfoNeedsUpdate(
                bytesExecuted: bytesExecuted,
                titleRootPID: session.titleRootPID,
                jobName: session.jobName
            ) {
                session.processInfoProvider?.setNeedsUpdate(true)
            }
        }
        recordEstimatedThroughput(update.estimatedThroughput)
    }
}

// MARK: - Wave 29 Swift Implementations

extension PTYSession {
    @objc(updateDisplayBecause:)
    func updateDisplayBecause(_ reason: String) {
        swiftState.activityAndCadenceCoordinator.updateDisplayBecause(reason)
    }

    @objc(windowWillStartLiveResize:)
    func windowWillStartLiveResize(_ notification: Notification) {
        if let win = textview?.window, (notification.object as AnyObject?) === win {
            swiftState.activityAndCadenceCoordinator.willStartLiveResize()
        }
    }

    @objc(windowDidEndLiveResize:)
    func windowDidEndLiveResize(_ notification: Notification) {
        let obj = notification.object
        let win = textview?.window
        DLog("windowDidEndLiveResize: notification.object=\(String(describing: obj)) self.textview.window=\(String(describing: win)) match=\((obj as AnyObject?) === win)")
        if let win, (obj as AnyObject?) === win {
            swiftState.activityAndCadenceCoordinator.didEndLiveResize()
        }
    }
}
