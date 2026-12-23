import XCTest
@testable import iTerm2SharedARC

@MainActor
final class LocalProcessCacheTests: XCTestCase {
    private final class Source: NSObject, ProcessDataSource {
        let device: dev_t
        let start: Date
        var rootReads = 0

        init(device: dev_t = 7, start: TimeInterval = 10) {
            self.device = device
            self.start = Date(timeIntervalSince1970: start)
        }

        func nameOfProcess(withPid pid: pid_t, isForeground: UnsafeMutablePointer<ObjCBool>) -> String? {
            isForeground.pointee = ObjCBool(pid != 901)
            return nil
        }
        func commandLineArguments(forProcess pid: pid_t,
                                  execName: AutoreleasingUnsafeMutablePointer<NSString?>?) -> [String]? { nil }
        func startTime(forProcess pid: pid_t) -> Date? { start }
        func ttyRdev(forFileDescriptor fd: Int32, ofProcess pid: pid_t) -> dev_t {
            if pid == 901 { rootReads += 1 }
            return pid == 903 ? 0 : device
        }

        func snapshot(_ name: String = "editor") -> ProcessCollection {
            let tree = ProcessCollection(dataSource: self)
            tree.addProcess(withProcessID: 901, parentProcessID: 1, name: "-shell", isForeground: false)
            tree.addProcess(withProcessID: 902, parentProcessID: 901, name: name, isForeground: true)
            tree.addProcess(withProcessID: 903, parentProcessID: 902, name: "helper", isForeground: true)
            tree.commit()
            return tree
        }
    }

    private final class TitleSource: NSObject, SessionProcessInfoProvider {
        var current: iTermProcessInfo?
        var reply: ((iTermProcessInfo?) -> Void)?
        func cachedProcessInfoIfAvailable() -> iTermProcessInfo? { current }
        func fetchProcessInfoForCurrentJob(completion: @escaping (iTermProcessInfo?) -> Void) {
            reply = completion
        }
    }

    private final class TitleTarget: NSObject, SessionTitleTarget {
        var titleRootPID: pid_t = 901
        var jobName: String?
        var processInfoProvider: ProcessInfoProvider?
        var sessionProcessInfoProvider: SessionProcessInfoProvider?
        var updates = [pid_t?]()
        func updateTitle(with job: iTermProcessInfo?) { updates.append(job?.processID) }
    }

    func testTitleCadenceAndFastOSCUpdatesStayWithTheOriginalProvider() throws {
        let table = Source().snapshot()
        let provider = TitleSource()
        let target = TitleTarget()
        let title = SessionTitleRefresh()
        provider.current = try XCTUnwrap(table.info(forProcessID: 902))
        target.sessionProcessInfoProvider = provider
        title.poll(target, now: 1)
        target.jobName = "editor"
        title.poll(target, now: 1.69)
        XCTAssertEqual(target.updates, [902])
        title.poll(target, now: 1.71)
        XCTAssertEqual(target.updates, [902, 902])

        provider.current = nil
        title.dirty = true
        title.poll(target, now: 1.72)
        XCTAssertTrue(title.dirty)
        title.poll(target, now: 1.74)
        XCTAssertFalse(title.dirty)
        XCTAssertEqual(target.updates, [902, 902, 902])
        let oldReply = try XCTUnwrap(provider.reply)
        target.sessionProcessInfoProvider = TitleSource()
        oldReply(table.info(forProcessID: 903))
        title.dirty = true
        title.refresh(target)
        XCTAssertEqual(target.updates, [902, 902, 902])
    }

    func testNewerTitleSupersedesPendingRepliesAndOldRootFallback() throws {
        let table = Source().snapshot()
        let provider = TitleSource()
        let target = TitleTarget()
        let title = SessionTitleRefresh()
        target.sessionProcessInfoProvider = provider
        title.refresh(target)
        let reply = try XCTUnwrap(provider.reply)
        provider.current = try XCTUnwrap(table.info(forProcessID: 902))
        title.refresh(target)
        reply(table.info(forProcessID: 903))
        XCTAssertEqual(target.updates, [902])
        provider.current = nil
        target.titleRootPID = 911
        title.dirty = true
        title.refresh(target)
        XCTAssertEqual(target.updates, [902])
        let freshReply = try XCTUnwrap(provider.reply)
        freshReply(table.info(forProcessID: 903))
        freshReply(nil)
        XCTAssertEqual(target.updates, [902, 903])
    }

    private final class TrackingTask: PTYTask {
        var tracked: NSNumber?
        override var tmuxClientProcessID: NSNumber! {
            get { tracked }
            set { tracked = newValue }
        }
        override var pid: pid_t { 404 }
    }

    func testPaneTitlesReadTheTrackedClientAndCompleteOnlyOnceOnCacheHits() throws {
        let task = try XCTUnwrap(TrackingTask())
        let cache = LocalProcessCache(collect: { Source().snapshot() }, monitor: { false }, pruneNames: false)
        cache.register(trackedPID: 901)
        cache.updateSynchronously()
        XCTAssertNil(task.cachedForegroundJob(in: cache))
        task.tracked = 901
        XCTAssertEqual(task.cachedForegroundJob(in: cache)?.processID, 903)
        var replies = [pid_t?]()
        task.fetchForegroundJob(in: cache) { replies.append($0?.processID) }
        XCTAssertEqual(replies, [903])
        XCTAssertEqual(task.requestedForegroundPID, 0)
        task.tracked = 0
        task.fetchForegroundJob(in: cache) { replies.append($0?.processID) }
        let drained = expectation(description: "All refresh requests delivered")
        cache.requestImmediateUpdate { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(replies, [903, nil])
    }

    func testLateTitleLookupIsDiscardedAndNextPaneCanRefreshImmediately() throws {
        let task = try XCTUnwrap(TrackingTask())
        let cache = LocalProcessCache(collect: { Source().snapshot() }, monitor: { false }, pruneNames: false)
        task.tracked = 901
        task.fetchForegroundJob(in: cache) { _ in XCTFail("Delivered a stale title") }
        XCTAssertEqual(task.requestedForegroundPID, 901)
        task.tracked = 911
        let delivered = expectation(description: "Refreshed new pane")
        task.fetchForegroundJob(in: cache) { _ in delivered.fulfill() }
        XCTAssertEqual(task.requestedForegroundPID, 911)
        wait(for: [delivered], timeout: 5)
    }

    func testTerminalCacheRequiresTheSameProcessLifetimeAndFiltersPipedHelpers() throws {
        func snapshot(_ source: Source, _ prior: ForegroundJobSnapshot.Terminal?) -> ForegroundJobSnapshot {
            let tree = source.snapshot()
            return withExtendedLifetime(tree) {
                ForegroundJobSnapshot(root: tree.info(forProcessID: 901), previous: prior,
                                      monitoring: true, diagnostics: true)
            }
        }
        let first = snapshot(Source(), nil)
        XCTAssertEqual(first.display?.processID, 902)
        XCTAssertEqual(first.deepest?.processID, 903)
        XCTAssertEqual(first.names, ["helper", "editor"])
        XCTAssertEqual(first.chain, [903, 902])
        XCTAssertEqual(first.tree, [901: 1, 902: 901, 903: 902])
        XCTAssertEqual(first.terminal?.device, 7)
        let same = Source()
        let next = snapshot(same, first.terminal)
        XCTAssertEqual(same.rootReads, 0)
        let changed = Source(device: 13, start: 11)
        let replacement = snapshot(changed, next.terminal)
        XCTAssertGreaterThan(changed.rootReads, 0)
        XCTAssertEqual(replacement.terminal?.device, 13)
        XCTAssertEqual(replacement.display?.processID, 902)
    }

    func testChangeDuringCollectionSurvivesAndOneRefreshServesAllWaiters() {
        let scanning = expectation(description: "First scan started")
        let release = DispatchSemaphore(value: 0)
        let refreshed = expectation(description: "One follow-up snapshot")
        let delivered = expectation(description: "All callbacks delivered")
        delivered.expectedFulfillmentCount = 32
        var count = 0
        let cache = LocalProcessCache(collect: {
            count += 1
            if count == 1 {
                scanning.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 10), .success)
            } else if count == 2 {
                refreshed.fulfill()
            }
            return Source().snapshot("job-\(count)")
        }, monitor: { false }, pruneNames: false)
        cache.register(trackedPID: 901)
        wait(for: [scanning], timeout: 5)
        XCTAssertNil(cache.deepestForegroundJob(for: 901))
        for _ in 0..<32 {
            cache.requestImmediateUpdate {
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(cache.displayForegroundJob(for: 901)?.name, "job-2")
                delivered.fulfill()
            }
        }
        // A synchronous registry read fences all the requests without
        // waiting on the process table.
        XCTAssertNil(cache.processInfo(for: 901))
        release.signal()
        wait(for: [refreshed, delivered], timeout: 10)
        XCTAssertEqual(count, 2)
        XCTAssertTrue(cache.processIsDirty(901))
        XCTAssertFalse(cache.processIsDirty(901))
    }

    func testLiveChildExitWakesTheMonitorAndUnchangedScansReuseTheWatch() throws {
        let child = Process()
        let input = Pipe()
        child.executableURL = URL(fileURLWithPath: "/bin/cat")
        child.standardInput = input
        child.standardOutput = FileHandle.nullDevice
        try child.run()
        defer {
            input.fileHandleForWriting.closeFile()
            if child.isRunning { child.terminate() }
            child.waitUntilExit()
        }
        let queue = DispatchQueue(label: "test.foreground-monitor")
        let monitor = ProcessTreeMonitor()
        let event = expectation(description: "Child exit reached its tracking queue")
        let tree = [child.processIdentifier: getpid()]
        queue.sync {
            XCTAssertTrue(monitor.reconcile(tree, on: queue) {
                dispatchPrecondition(condition: .onQueue(queue))
                event.fulfill()
            })
            XCTAssertFalse(monitor.reconcile(tree, on: queue) { XCTFail("Replaced a live watch") })
        }
        try input.fileHandleForWriting.close()
        wait(for: [event], timeout: 10)
        queue.sync {
            XCTAssertTrue(monitor.reconcile([:], on: queue) {})
            XCTAssertFalse(monitor.reconcile([:], on: queue) {})
        }
    }

    func testInvalidationDuringSnapshotIsConsumedOnlyByTheNextScan() {
        let scanning = expectation(description: "Collecting")
        let release = DispatchSemaphore(value: 0)
        let first = expectation(description: "Published first table")
        let second = expectation(description: "Invalidated the first table")
        var count = 0
        let cache = LocalProcessCache(collect: {
            count += 1
            if count == 1 {
                scanning.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 10), .success)
            } else {
                second.fulfill()
            }
            return Source().snapshot()
        }, monitor: { false }, pruneNames: false)
        cache.requestImmediateUpdate { first.fulfill() }
        wait(for: [scanning], timeout: 5)
        cache.setNeedsUpdate(true)
        release.signal()
        wait(for: [first], timeout: 5)
        cache.refreshIfNeeded()
        wait(for: [second], timeout: 5)
    }

    private final class Changes: NSObject {
        var names = [[String]]()
        @objc func receive(_ note: Notification) {
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(note.userInfo?[LocalProcessCache.ancestorPIDKey] as? Int32, 901)
            names.append(note.userInfo?[LocalProcessCache.ancestorsKey] as? [String] ?? ["invalid"])
        }
    }

    func testUnregisteredScanCannotPublishToAReplacementAndExitIsSentOnce() {
        let scanning = expectation(description: "Old process snapshot collected")
        let release = DispatchSemaphore(value: 0)
        var count = 0
        let cache = LocalProcessCache(collect: {
            count += 1
            if count == 1 {
                scanning.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 10), .success)
            }
            return Source().snapshot(count == 1 ? "old" : "live")
        }, monitor: { false }, pruneNames: false)
        let changes = Changes()
        let center = NotificationCenter.default
        center.addObserver(changes, selector: #selector(Changes.receive(_:)),
                           name: LocalProcessCache.ancestorsDidChange, object: cache)
        defer { center.removeObserver(changes) }
        cache.register(trackedPID: 901)
        wait(for: [scanning], timeout: 5)
        cache.unregister(trackedPID: 901)
        cache.register(trackedPID: 901)
        let live = expectation(description: "New process published")
        cache.requestImmediateUpdate { live.fulfill() }
        XCTAssertNil(cache.displayForegroundJob(for: 901))
        release.signal()
        wait(for: [live], timeout: 5)
        XCTAssertEqual(cache.displayForegroundJob(for: 901)?.name, "live")
        cache.updateSynchronously()
        XCTAssertEqual(changes.names, [["helper", "live"]])
        cache.unregister(trackedPID: 901)
        cache.unregister(trackedPID: 901)
        XCTAssertNil(cache.displayForegroundJob(for: 901))
        let exited = expectation(description: "All removals published")
        DispatchQueue.main.async { exited.fulfill() }
        wait(for: [exited], timeout: 5)
        XCTAssertEqual(changes.names, [["helper", "live"], []])
    }
}
