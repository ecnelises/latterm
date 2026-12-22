import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TaskSubscriptionTests: XCTestCase {
    typealias Query = LattermQuery
    typealias Pane = LattermQueryService.Pane

    private func read(_ query: Query, panes: [Pane], journal: TaskEventJournal) throws -> Query.Reply {
        guard case .immediate(let reply) = try LattermQueryService.prepare(query, panes: panes, journal: journal) else {
            XCTFail("Metadata observers must never capture output")
            throw Query.Failure.invalidRequest
        }
        return reply
    }

    func testRestrictedPanesAndClosedScreensCannotLeakHistory() throws {
        let journal = TaskEventJournal()
        let harness = TerminalTestHarness()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let shown = Pane(id: UUID().uuidString, history: history)
        let locked = Pane(id: UUID().uuidString, history: history, restricted: true)
        let closed = UUID().uuidString
        let commandID = UUID().uuidString
        let anchor = journal.cursor
        for sessionID in [locked.id, closed] {
            journal.append(.init(sessionID: sessionID, state: .completed, commandID: commandID, exitCode: 1))
        }
        journal.append(.init(sessionID: locked.id, state: .restricted))
        journal.append(.init(sessionID: shown.id, state: .idle, atShellPrompt: true))
        let resuming = Query(operation: .events, cursor: anchor)
        let reply = try read(resuming, panes: [shown, locked], journal: journal)
        XCTAssertEqual(reply.events?.map(\.event), [.restricted, .waitingForInput])
        let encoded = try Query.jsonString(reply)
        XCTAssertFalse(encoded.contains(commandID))
        XCTAssertFalse(encoded.contains(closed))
        XCTAssertNil(reply.output)
        for query in [Query(operation: .events, session: locked.id, cursor: anchor),
                      Query(operation: .events, session: locked.id, limit: 1)] {
            XCTAssertThrowsError(try read(query, panes: [locked], journal: journal)) {
                XCTAssertEqual($0 as? Query.Failure, .restricted)
            }
        }
        let snapshot = try read(.init(operation: .events), panes: [locked], journal: journal)
        XCTAssertEqual(snapshot.events?.map(\.event), [.restricted])
        XCTAssertNil(snapshot.events?.first?.status.commandID)
    }

    func testWorkspaceWatchReportsOnlyObservedExitsAfterThePanesDisappeared() throws {
        let journal = TaskEventJournal()
        let harness = TerminalTestHarness()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let leaving = Pane(id: UUID().uuidString, history: history, location: "w0t0p0")
        let replacement = Pane(id: UUID().uuidString, history: history, location: leaving.location)
        let initial = try read(.init(operation: .events), panes: [leaving], journal: journal)
        let cursor = try XCTUnwrap(initial.cursor)
        let commandID = UUID().uuidString
        journal.append(.init(sessionID: leaving.id, state: .completed, commandID: commandID, exitCode: 1))
        journal.append(.init(sessionID: UUID().uuidString, state: .exited))
        journal.append(.init(sessionID: leaving.id, state: .exited))
        journal.append(.init(sessionID: leaving.id, state: .exited))
        let reply = try read(.init(operation: .events, cursor: cursor), panes: [replacement], journal: journal)
        XCTAssertEqual(reply.events?.map(\.event), [.exited])
        let event = try XCTUnwrap(reply.events?.first)
        XCTAssertEqual(event.status.sessionID, leaving.id)
        XCTAssertEqual(event.status.index, 1)
        XCTAssertNil(event.status.commandID)
        XCTAssertNil(event.status.pane)
        XCTAssertNil(event.status.exitCode)
        XCTAssertNotNil(event.cursor)
        let resumed = try read(.init(operation: .events, cursor: event.cursor), panes: [], journal: journal)
        XCTAssertEqual(resumed.events?.count, 0)
        let timeline = try read(.init(operation: .events, cursor: cursor, limit: 5), panes: [], journal: journal)
        XCTAssertEqual(timeline.events?.count, 0)
        XCTAssertThrowsError(try read(.init(operation: .events, session: leaving.id, cursor: cursor),
                                      panes: [replacement], journal: journal)) {
            XCTAssertEqual($0 as? Query.Failure, .sessionNotFound)
        }
    }

    func testQuietWatchRechecksAccessAfterNotification() async throws {
        let journal = TaskEventJournal()
        let harness = TerminalTestHarness()
        var pane = Pane(id: UUID().uuidString, history: PTYSessionCommandOutput(screen: harness.screen))
        let query = Query(operation: .events, session: pane.id, cursor: journal.cursor, holdMilliseconds: 2_000)
        XCTAssertEqual(try read(query, panes: [pane], journal: journal).events?.count, 0)
        let finished = expectation(description: "read denied")
        journal.wait(sessionID: pane.id, milliseconds: 2_000) {
            defer { finished.fulfill() }
            do {
                _ = try self.read(query, panes: [pane], journal: journal)
                XCTFail("Access changed during a pending read")
            } catch {
                XCTAssertEqual(error as? Query.Failure, .restricted)
            }
        }
        pane.restricted = true
        journal.changed(pane.id)
        await fulfillment(of: [finished], timeout: 5)
    }

    func testValidationRejectsUnboundedAmbiguousOrMutatingReads() {
        let id = UUID().uuidString
        let invalid = [
            Query(operation: .events, cursor: "invalid"),
            Query(operation: .events, commandID: id),
            Query(operation: .events, limit: 0),
            Query(operation: .events, limit: Query.pageLimit + 1),
            Query(operation: .events, cursor: id, limit: 5, holdMilliseconds: 1),
            Query(operation: .events, cursor: id, holdMilliseconds: Query.heartbeatMilliseconds + 1),
            Query(operation: .events, session: "1", cursor: id, holdMilliseconds: 1),
            Query(operation: .events, holdMilliseconds: 1),
            Query(operation: .events, includeCommand: true),
            Query(operation: .events, changesSince: id),
            Query(operation: .status, session: id, holdMilliseconds: 1),
            Query(operation: .output, session: id, cursor: id),
            Query(operation: .sessions, cursor: id)
        ]
        for query in invalid {
            XCTAssertThrowsError(try query.validate()) { XCTAssertEqual($0 as? Query.Failure, .invalidRequest) }
        }
    }

    func testAllWatchDrainsPagesThenWaitsAndCanBeCancelled() async throws {
        let cursor = UUID().uuidString
        let second = UUID().uuidString
        let third = UUID().uuidString
        let query = Query(operation: .events, cursor: cursor)
        let a = Query.Session(index: 1, sessionID: UUID().uuidString, state: .completed, exitCode: 0)
        let b = Query.Session(index: 2, sessionID: UUID().uuidString, state: .completed, exitCode: 7)
        let task = Task {
            var events = [Query.Event]()
            var requests = [Query]()
            do {
                try await query.watch(timeout: 120, send: { request, _ in
                    requests.append(request)
                    switch requests.count {
                    case 1: return .init(events: [.init(event: .succeeded, status: a)], cursor: second, hasMore: true)
                    case 2: return .init(events: [.init(event: .failed, status: b)], cursor: third)
                    default: throw CancellationError()
                    }
                }, emit: { events.append($0) })
                XCTFail("Did not propagate cancellation")
            } catch is CancellationError {}
            XCTAssertEqual(requests.map(\.cursor), [cursor, second, third])
            XCTAssertEqual(requests.map(\.holdMilliseconds), [nil, nil, Query.heartbeatMilliseconds])
            XCTAssertTrue(requests.allSatisfy { $0.session == nil })
            XCTAssertEqual(events.map(\.event), [.succeeded, .failed])
        }
        try await task.value
    }

    func testWaitUsesABoundedHoldOnlyAfterPinning() async throws {
        let id = UUID().uuidString
        let mark = UUID().uuidString
        let query = Query(operation: .status, session: "1")
        var requests = [Query]()
        let reply = try await query.waitForCompletion(caller: nil, timeout: 60) { request, _ in
            try request.validate()
            requests.append(request)
            let state: Query.State = requests.count == 1 ? .running : .completed
            return .init(status: .init(index: 1, sessionID: id, state: state, commandID: mark),
                         cursor: UUID().uuidString)
        }
        XCTAssertEqual(requests.map(\.session), ["1", id])
        XCTAssertEqual(requests.map(\.commandID), [nil, mark])
        XCTAssertEqual(requests.map(\.holdMilliseconds), [nil, Query.heartbeatMilliseconds])
        XCTAssertEqual(reply.status?.state, .completed)
    }

    func testWatchRejectsForeignJournalRowsBeforeEmittingAnything() async throws {
        let current = Query.Session(index: 1, sessionID: UUID().uuidString, state: .idle)
        let foreign = Query.Session(index: 2, sessionID: UUID().uuidString, state: .idle)
        do {
            try await Query(operation: .events, session: current.sessionID).watch(timeout: 5, send: { _, _ in
                .init(status: current, events: [.init(event: .idle, status: current),
                                                .init(event: .idle, status: foreign)], cursor: UUID().uuidString)
            }, emit: { _ in XCTFail("Unexpected event") })
            XCTFail("Mixed sessions")
        } catch {
            XCTAssertEqual(error as? Query.Failure, .sessionNotFound)
        }
    }
}
