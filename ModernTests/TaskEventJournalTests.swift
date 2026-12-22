import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TaskEventJournalTests: XCTestCase {
    func testWrapBoundaryPagingAndCursorExpiry() {
        let journal = TaskEventJournal(capacity: 3)
        let empty = journal.cursor
        let entries = (1...5).map { TaskEventJournal.Entry(sessionID: "pane", state: .completed, exitCode: $0) }
        let afterFirst = entries[0].cursor
        for item in entries.prefix(4) { journal.append(item) }
        let first = journal.page(after: afterFirst, limit: 2) { _ in true }
        XCTAssertFalse(first.gap)
        XCTAssertTrue(first.hasMore)
        XCTAssertEqual(first.entries.compactMap(\.exitCode), [2, 3])
        XCTAssertEqual(first.cursor, entries[2].cursor)
        journal.append(entries[4])
        let second = journal.page(after: first.cursor, limit: 2) { _ in true }
        XCTAssertFalse(second.hasMore)
        XCTAssertEqual(second.entries.compactMap(\.exitCode), [4, 5])
        XCTAssertEqual(second.cursor, journal.cursor)
        for expired in [empty, afterFirst, UUID().uuidString] {
            let page = journal.page(after: expired, limit: 2) { _ in true }
            XCTAssertTrue(page.gap)
            XCTAssertFalse(page.hasMore)
            XCTAssertEqual(page.entries.compactMap(\.exitCode), [4, 5])
        }
        XCTAssertTrue(journal.page(after: journal.cursor, limit: 1) { _ in true }.entries.isEmpty)
    }

    func testFilteringDoesNotLoseEventsOrRetainUnboundedHistory() {
        let journal = TaskEventJournal()
        for i in 1...10_000 {
            journal.append(.init(sessionID: i.isMultiple(of: 2) ? "a" : "b", state: .completed, exitCode: i))
        }
        let all = journal.page(after: nil, limit: .max) { _ in true }
        XCTAssertEqual(all.entries.count, 2_048)
        let anchor = journal.page(after: nil, limit: 4) { $0.sessionID == "b" }
        XCTAssertEqual(anchor.entries.compactMap(\.exitCode), [9993, 9995, 9997, 9999])
        XCTAssertFalse(anchor.gap)
        XCTAssertEqual(anchor.cursor, journal.cursor)
        let filtered = journal.page(after: anchor.entries[0].cursor, limit: 2) { $0.sessionID == "a" }
        XCTAssertEqual(filtered.entries.compactMap(\.exitCode), [9994, 9996])
        XCTAssertTrue(filtered.hasMore)
        let rest = journal.page(after: filtered.cursor, limit: 2) { $0.sessionID == "a" }
        XCTAssertEqual(rest.entries.compactMap(\.exitCode), [9998, 10_000])
        XCTAssertFalse(rest.hasMore)
    }

    func testWaitersOnlyWakeAfterSubscriptionAndOnlyOnce() async {
        let journal = TaskEventJournal(waiterLimit: 2)
        var responses = [String]()
        let all = expectation(description: "workspace changed")
        let pane = expectation(description: "pane changed")
        journal.changed("a")
        journal.wait(sessionID: "a", milliseconds: LattermQuery.heartbeatMilliseconds) {
            responses.append("a")
            pane.fulfill()
        }
        journal.wait(sessionID: nil, milliseconds: LattermQuery.heartbeatMilliseconds) {
            responses.append("all")
            all.fulfill()
        }
        XCTAssertFalse(journal.canWait)
        XCTAssertFalse(journal.wait(sessionID: nil, milliseconds: 1) { XCTFail("Overflow request resumed") })
        journal.changed("b")
        XCTAssertTrue(responses.isEmpty)
        await fulfillment(of: [all], timeout: 5)
        XCTAssertTrue(journal.canWait)
        XCTAssertEqual(responses, ["all"])
        journal.changed("a")
        journal.changed("a")
        await fulfillment(of: [pane], timeout: 5)
        XCTAssertEqual(responses, ["all", "a"])
    }

    func testHeartbeatReleasesSlot() async {
        let journal = TaskEventJournal(waiterLimit: 1)
        let expired = expectation(description: "quiet session")
        journal.wait(sessionID: "quiet", milliseconds: 1) { expired.fulfill() }
        XCTAssertFalse(journal.canWait)
        await fulfillment(of: [expired], timeout: 5)
        XCTAssertTrue(journal.canWait)
    }
}
