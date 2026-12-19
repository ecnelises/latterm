//
//  PTYSessionGeometryAndBindingsCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionGeometryAndBindingsCoordinatorTests: XCTestCase {
    func testClampedGridSize() {
        let clamped = PTYSessionGeometryAndBindingsCoordinator.clampedGridSize(VT100GridSizeMake(0, -5))
        XCTAssertEqual(clamped.width, 1)
        XCTAssertEqual(clamped.height, 1)

        let normal = PTYSessionGeometryAndBindingsCoordinator.clampedGridSize(VT100GridSizeMake(120, 40))
        XCTAssertEqual(normal.width, 120)
        XCTAssertEqual(normal.height, 40)
    }

    func testWithWindowAdjustmentDisabledRestoresStateIncludingNesting() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.geometryAndBindingsCoordinator

        XCTAssertFalse(coordinator.windowAdjustmentDisabled)
        coordinator.withWindowAdjustmentDisabled {
            XCTAssertTrue(coordinator.windowAdjustmentDisabled)
            coordinator.withWindowAdjustmentDisabled {
                XCTAssertTrue(coordinator.windowAdjustmentDisabled)
            }
            XCTAssertTrue(coordinator.windowAdjustmentDisabled)
        }
        XCTAssertFalse(coordinator.windowAdjustmentDisabled)
    }

    func testSetNeedsJiggleAndSavedGridSize() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.geometryAndBindingsCoordinator

        coordinator.setNeedsJiggle(true, initializationFinished: false)
        XCTAssertFalse(coordinator.needsJiggle)

        coordinator.setNeedsJiggle(true, initializationFinished: true)
        XCTAssertTrue(coordinator.needsJiggle)

        coordinator.setNeedsJiggle(false, initializationFinished: true)
        XCTAssertFalse(coordinator.needsJiggle)

        coordinator.savedGridSize = VT100GridSizeMake(100, 30)
        XCTAssertEqual(coordinator.savedGridSize.width, 100)
        XCTAssertEqual(coordinator.savedGridSize.height, 30)
    }

    func testBindingsLifecycle() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.geometryAndBindingsCoordinator

        XCTAssertEqual(coordinator.bindingCount, 0)
        coordinator.updateBindings(fromProfile: [KEY_BINDINGS: ["title": "'hello'"]])
        XCTAssertEqual(coordinator.bindingCount, 1)

        coordinator.updateBindings(fromProfile: [:])
        XCTAssertEqual(coordinator.bindingCount, 0)

        coordinator.makeBindings(["a": "'1'", "b": "'2'"])
        XCTAssertEqual(coordinator.bindingCount, 2)
        // Let the async evaluateExpression completion run while still in this test.
        let flushed = expectation(description: "evaluateExpression flushed")
        DispatchQueue.main.async {
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 2.0)
        coordinator.removeBindings()
        XCTAssertEqual(coordinator.bindingCount, 0)
    }
}
