//
//  TerminalWindowTmuxCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowTmuxCoordinatorTests: XCTestCase {
    func testEncodePerWindowSetting() {
        let encoded = TerminalWindowTmuxCoordinator.encodePerWindowSetting(
            shouldShowToolbelt: true,
            profileOpensToolbelt: false,
            anyFullScreen: false,
            windowSize: NSSize(width: 800, height: 600)
        )
        XCTAssertNotNil(encoded)
        let parsed = Dictionary(
            uniqueKeysWithValues: TerminalWindowTmuxCoordinator.parsePerWindowSetting(encoded ?? "")
                .map { ($0.key, $0.value) }
        )
        XCTAssertEqual(parsed["toolbelt"], "1")
        XCTAssertEqual(parsed["size"], NSStringFromSize(NSSize(width: 800, height: 600)))

        let fullScreen = TerminalWindowTmuxCoordinator.encodePerWindowSetting(
            shouldShowToolbelt: false,
            profileOpensToolbelt: false,
            anyFullScreen: true,
            windowSize: NSSize(width: 1440, height: 900)
        )
        XCTAssertEqual(fullScreen, "size=fs")
    }

    func testParsePerWindowSettingIgnoresMalformedPairs() {
        let parsed = TerminalWindowTmuxCoordinator.parsePerWindowSetting("toolbelt=1&invalid&size={800, 600}&empty=")
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[0].key, "toolbelt")
        XCTAssertEqual(parsed[0].value, "1")
        XCTAssertEqual(parsed[1].key, "size")
        XCTAssertEqual(parsed[1].value, "{800, 600}")
        XCTAssertEqual(parsed[2].key, "empty")
        XCTAssertEqual(parsed[2].value, "")
    }

    func testCompatibleSize() {
        let empty = TerminalWindowTmuxCoordinator.compatibleSize(for: [])
        XCTAssertEqual(empty.width, CGFloat(INT_MAX))
        XCTAssertEqual(empty.height, CGFloat(INT_MAX))

        let size = TerminalWindowTmuxCoordinator.compatibleSize(for: [
            NSSize(width: 120.8, height: 40.9),
            NSSize(width: 80.7, height: 50.2),
            NSSize(width: 100.1, height: 24.6)
        ])
        XCTAssertEqual(size.width, 80)
        XCTAssertEqual(size.height, 24)
    }

    func testTmuxOriginatedResizeCounterBalance() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowTmuxCoordinator(terminal: terminal)
        XCTAssertEqual(coordinator.tmuxOriginatedResizeInProgress, 0)
        coordinator.beginTmuxOriginatedResize()
        coordinator.beginTmuxOriginatedResize()
        XCTAssertEqual(coordinator.tmuxOriginatedResizeInProgress, 2)
        coordinator.endTmuxOriginatedResize()
        XCTAssertEqual(coordinator.tmuxOriginatedResizeInProgress, 1)
        coordinator.endTmuxOriginatedResize()
        XCTAssertEqual(coordinator.tmuxOriginatedResizeInProgress, 0)
    }
}
