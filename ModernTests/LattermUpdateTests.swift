import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class LattermUpdateTests: XCTestCase {
    private let system = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 1)
    private let expected = LattermRelease.Offer.available(
        version: "26.12.10",
        download: URL(string: "https://aozy.app/downloads/com.ecnelises.latterm/26.12.10-26120010.zip")!)

    private func feed(_ changes: [String: Any] = [:]) throws -> Data {
        var fields: [String: Any] = [
            "bundleID": "com.ecnelises.latterm",
            "version": "26.12.10",
            "build": 26120010,
            "sha256": String(repeating: "ab", count: 32),
            "minimumOS": "15.0"
        ]
        fields.merge(changes) { _, new in new }
        return try JSONSerialization.data(withJSONObject: fields)
    }

    func testChecksNumericVersionMinimumOSAndFixedOrigin() throws {
        XCTAssertEqual(LattermRelease.feed.absoluteString,
                       "https://aozy.app/downloads/com.ecnelises.latterm/latest.json")
        let data = try feed(["url": "https://example.org/other.zip"])
        XCTAssertEqual(try LattermRelease.offer(from: data, installed: "26.12.9", system: system), expected)
        for current in ["26.12.10", "26.12.11", "27.1.0"] {
            XCTAssertEqual(try LattermRelease.offer(from: data, installed: current, system: system), .current)
        }
        let newer = try feed(["minimumOS": "15.0.2"])
        XCTAssertEqual(try LattermRelease.offer(from: newer, installed: "26.11.1", system: system), .incompatible("15.0.2"))
    }

    func testJanuaryReleaseUpgradesDecemberBuilds() throws {
        let data = try feed(["version": "27.1.1", "build": 27010001])
        XCTAssertEqual(try LattermRelease.offer(from: data, installed: "26.12.6", system: system),
                       .available(version: "27.1.1", download: URL(string: "https://aozy.app/downloads/com.ecnelises.latterm/27.1.1-27010001.zip")!))
        XCTAssertEqual(try LattermRelease.offer(from: data, installed: "27.1.1", system: system), .current)
    }

    func testRejectsMalformedOrUnboundedResponses() throws {
        let cases: [[String: Any]] = [
            ["bundleID": "com.example.app"], ["version": "../27.1.0"], ["version": "26.13.0"],
            ["build": -1], ["minimumOS": "15.beta"], ["sha256": String(repeating: "x", count: 64)]
        ]
        let large = try feed() + Data(repeating: 32, count: LattermRelease.byteLimit)
        for data in try cases.map(feed) + [large, Data()] {
            XCTAssertThrowsError(try LattermRelease.offer(from: data, installed: "26.12.9", system: system))
        }
    }

    func testAutomaticIsOptInAndSkipsOneVersionWhileManualAlwaysChecks() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var attempts = 0
        let data = try feed()
        let updates = LattermUpdates(defaults: defaults) {
            attempts += 1
            return data
        }
        let now = Date()
        func check(_ seconds: TimeInterval, manual: Bool = false) async throws -> LattermRelease.Offer? {
            try await updates.check(manual: manual, installed: "26.12.9", now: now.addingTimeInterval(seconds))
        }
        XCTAssertFalse(updates.automatic)
        let off = try await check(0)
        XCTAssertNil(off)
        XCTAssertEqual(attempts, 0)
        updates.automatic = true
        updates.skip("26.12.8")
        let first = try await check(0)
        XCTAssertEqual(first, expected)
        let early = try await check(86_399)
        XCTAssertNil(early)
        XCTAssertEqual(attempts, 1)
        updates.skip("26.12.10")
        let skipped = try await check(86_400)
        XCTAssertNil(skipped)
        XCTAssertEqual(attempts, 2)
        let manual = try await check(86_401, manual: true)
        XCTAssertEqual(manual, expected)
        XCTAssertEqual(attempts, 3)
    }

    func testFailedCheckIsThrottledAndClockRollbackRecovers() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let data = try feed()
        var offline = true
        let updates = LattermUpdates(defaults: defaults) {
            if offline { throw URLError(.notConnectedToInternet) }
            return data
        }
        updates.automatic = true
        let now = Date()
        do {
            _ = try await updates.check(manual: false, installed: "26.12.9", now: now)
            XCTFail("Expected an offline error")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        XCTAssertFalse(updates.checking)
        offline = false
        let early = try await updates.check(manual: false, installed: "26.12.9", now: now)
        XCTAssertNil(early)
        let rollback = try await updates.check(manual: false, installed: "26.12.9", now: now.addingTimeInterval(-10))
        XCTAssertEqual(rollback, expected)
    }

    func testApplicationMenuProvidesBothActions() throws {
        let items = try XCTUnwrap(NSApp.mainMenu?.items.first?.submenu?.items)
        for name in ["checkForLattermUpdates:", "toggleLattermUpdateChecks:"] {
            let action = NSSelectorFromString(name)
            let item = try XCTUnwrap(items.first { $0.action == action })
            XCTAssertTrue(item.target?.responds(to: action) == true)
        }
    }
}
