import XCTest
@testable import iTerm2SharedARC

final class PTYInputGateTests: XCTestCase {
    func testWakeOnlyOnceAfterADeniedRead() throws {
        var wakes = 0
        let gate = PTYInputGate(depth: 2) { wakes += 1 }
        XCTAssertFalse(gate.hasPendingInput)
        var permits = try [XCTUnwrap(gate.tryReserve()), XCTUnwrap(gate.tryReserve())]
        permits.removeLast()
        XCTAssertTrue(gate.hasPendingInput)
        XCTAssertEqual(wakes, 0)
        permits.append(try XCTUnwrap(gate.tryReserve()))
        XCTAssertFalse(gate.canRead)
        XCTAssertNil(gate.tryReserve())
        permits.removeAll()
        XCTAssertEqual(wakes, 1)
        XCTAssertTrue(gate.canRead)
        XCTAssertFalse(gate.hasPendingInput)
        permits.append(try XCTUnwrap(gate.tryReserve()))
        permits.append(try XCTUnwrap(gate.tryReserve()))
        XCTAssertNil(gate.tryReserve())
        permits.removeAll()
        XCTAssertEqual(wakes, 2)
    }

    func testLastTokenDiscardAndCleanupReturnExactlyOneSlot() throws {
        for action in 0..<4 {
            var wakes = 0
            let gate = PTYInputGate(depth: 0) { wakes += 1 }
            var vector = CVector()
            CVectorCreate(&vector, 2)
            CVectorAppendVT100Token(&vector, VT100Token())
            CVectorAppendVT100Token(&vector, VT100Token())
            let batch = TokenArray(vector, lengthTotal: 2, lengthExcludingInBandSignaling: 2,
                                   permit: try XCTUnwrap(gate.tryReserve()))
            XCTAssertTrue(batch.consume())
            XCTAssertFalse(gate.canRead)
            XCTAssertEqual(wakes, 0)
            switch action {
            case 0: XCTAssertFalse(batch.consume())
            case 1: XCTAssertNotNil(batch.next())
            case 2: batch.skipToEnd()
            default: batch.cleanup(asyncFree: false)
            }
            XCTAssertEqual(wakes, 1)
            batch.cleanup(asyncFree: false)
            var permits = try [XCTUnwrap(gate.tryReserve())]
            XCTAssertFalse(gate.canRead)
            XCTAssertNil(gate.tryReserve())
            permits.removeAll()
            XCTAssertEqual(wakes, 2)
        }
    }

    func testBlockingChannelIsReleasedWhenFlowResumes() throws {
        let gate = PTYInputGate(depth: 1) {}
        var permits = try [XCTUnwrap(gate.tryReserve())]
        let ready = expectation(description: "waiting producer")
        let done = expectation(description: "channel acquired a slot")
        DispatchQueue.global(qos: .userInitiated).async {
            ready.fulfill()
            withExtendedLifetime(gate.reserveForChannel()) {
                XCTAssertFalse(gate.canRead)
            }
            done.fulfill()
        }
        wait(for: [ready], timeout: 5)
        XCTAssertFalse(gate.canRead)
        permits.removeAll()
        wait(for: [done], timeout: 5)
        XCTAssertTrue(gate.canRead)
    }

    func testIncompleteSequenceReleasesPermitAndSurvivesInjection() throws {
        let harness = TerminalTestHarness(width: 32, height: 3)
        let screen = harness.screen
        let gate = screen.taskInputGate
        var held = [PTYInputPermit]()
        while let permit = gate.tryReserve() { held.append(permit) }
        XCTAssertFalse(gate.canRead)
        func read(_ bytes: [UInt8]) throws {
            try bytes.withUnsafeBufferPointer { bytes in
                let ptr = UnsafeRawPointer(try XCTUnwrap(bytes.baseAddress))
                screen.threadedReadTask(ptr.assumingMemoryBound(to: CChar.self),
                                        length: Int32(bytes.count), permit: held.removeLast())
            }
        }
        try read([0x1b, 0x5b])
        XCTAssertTrue(gate.canRead)
        held.append(try XCTUnwrap(gate.tryReserve()))
        XCTAssertFalse(gate.canRead)
        screen.inject(Data("inserted".utf8))
        XCTAssertFalse(gate.canRead)
        try read(Array("31mplain".utf8))
        let drained = expectation(description: "parsed both inputs")
        screen.prepareForJobHandoff { ready in
            XCTAssertTrue(ready)
            drained.fulfill()
        }
        wait(for: [drained], timeout: 5)
        XCTAssertTrue(gate.canRead)
        XCTAssertTrue(screen.compactLineDumpWithHistory().contains("insertedplain"))
        withExtendedLifetime(held) {}
    }
}
