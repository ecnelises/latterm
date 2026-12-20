import XCTest
@testable import iTerm2SharedARC

final class PTYSessionContentPublisherTests: XCTestCase {
    private final class Subscriber: ContentSubscriber {
        var generations: [Int64] = []
        var ranges: [NSRange] = []
        var onDelivery: ((ContentDelivery) -> Void)?

        func updateMetadata(absLineRange: NSRange, cumulativeOverflow: Int64) {
            ranges.append(absLineRange)
        }

        func deliver(_ delivery: ContentDelivery) {
            generations.append(delivery.lineBufferGeneration)
            onDelivery?(delivery)
        }
    }

    func testDeliveryOwnsBorrowedCellsAndIndependentMetadata() throws {
        weak var attributes: iTermExternalAttributeIndex?
        var queue = FIFOQueue<ContentDelivery>()
        autoreleasepool {
            let index = iTermExternalAttributeIndex()
            attributes = index
            var metadata = iTermImmutableMetadataDefault()
            iTermImmutableMetadataInit(&metadata, 42, true, index, .singleWidth)
            defer { iTermImmutableMetadataRelease(metadata) }

            var cell = screen_char_t()
            cell.code = 65
            withUnsafePointer(to: &cell) { pointer in
                let array = ScreenCharArray(line: pointer, length: 1, continuation: screen_char_t())
                queue.enqueue(ContentDelivery(array, metadata: metadata, lineBufferGeneration: 7))
            }
            cell.code = 66
        }
        XCTAssertNotNil(attributes)
        XCTAssertEqual(queue.first?.array.line.pointee.code, 65)
        XCTAssertEqual(queue.first?.metadata.timestamp, 42)
        XCTAssertEqual(queue.first?.metadata.rtlFound.boolValue, true)
        queue.dequeue()
        XCTAssertNil(attributes)
    }

    func testDeferredDeliveryPreservesOrderThroughReentrantPublish() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let publisher = session.swiftState.contentPublisher
        let subscriber = Subscriber()
        let done = expectation(description: "All content delivered")
        publisher.subscribe(subscriber)
        publisher.subscribe(subscriber)
        defer { publisher.unsubscribe(subscriber) }
        subscriber.onDelivery = { [weak publisher] delivery in
            switch delivery.lineBufferGeneration {
            case 1:
                XCTAssertEqual(delivery.array.stringValue, "first")
                publisher?.publishNewline(lineBufferGeneration: 3)
            case 2:
                XCTAssertEqual(delivery.array.length, 0)
                XCTAssertEqual(delivery.array.eol, EOL_HARD)
            case 3:
                done.fulfill()
            default:
                XCTFail("Unexpected delivery")
            }
        }
        let line = screenCharArrayWithDefaultStyle("first", eol: EOL_SOFT)
        publisher.publish(line, metadata: line.metadata, lineBufferGeneration: 1)
        publisher.publishNewline(lineBufferGeneration: 2)
        XCTAssertTrue(subscriber.generations.isEmpty)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(subscriber.generations, [1, 2, 3])
        XCTAssertEqual(subscriber.ranges.count, 3)
        withExtendedLifetime(session) {}
    }

    func testReplacingLastSubscriberDropsItsBacklog() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let publisher = session.swiftState.contentPublisher
        let old = Subscriber()
        let replacement = Subscriber()
        let done = expectation(description: "Replacement receives fresh content")
        publisher.publishNewline(lineBufferGeneration: 0)
        publisher.subscribe(old)
        publisher.publishNewline(lineBufferGeneration: 1)
        publisher.unsubscribe(old)
        XCTAssertFalse(publisher.hasSubscribers)
        publisher.subscribe(replacement)
        replacement.onDelivery = { _ in done.fulfill() }
        publisher.publishNewline(lineBufferGeneration: 2)
        wait(for: [done], timeout: 5)
        XCTAssertTrue(old.generations.isEmpty)
        XCTAssertEqual(replacement.generations, [2])
        publisher.unsubscribe(replacement)
        withExtendedLifetime(session) {}
    }

    func testUnsubscribeDuringCallbackAffectsNextDelivery() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let publisher = session.swiftState.contentPublisher
        let first = Subscriber()
        let second = Subscriber()
        let done = expectation(description: "Remaining subscriber receives both lines")
        first.onDelivery = { [weak publisher, weak first] _ in
            if let first { publisher?.unsubscribe(first) }
        }
        second.onDelivery = { delivery in
            if delivery.lineBufferGeneration == 2 { done.fulfill() }
        }
        publisher.subscribe(first)
        publisher.subscribe(second)
        publisher.publishNewline(lineBufferGeneration: 1)
        publisher.publishNewline(lineBufferGeneration: 2)
        wait(for: [done], timeout: 5)
        XCTAssertEqual(first.generations, [1])
        XCTAssertEqual(second.generations, [1, 2])
        publisher.unsubscribe(second)
        withExtendedLifetime(session) {}
    }
}
