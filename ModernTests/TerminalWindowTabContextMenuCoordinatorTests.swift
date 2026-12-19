//
//  TerminalWindowTabContextMenuCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class TerminalWindowTabContextMenuCoordinatorTests: XCTestCase {
    func testDirectionAwareTitles() {
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.newTabMenuTitle(for: .topTab),
            NSLocalizedString("New Tab to the Right", comment: "Menu item title")
        )
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.newTabMenuTitle(for: .leftTab),
            NSLocalizedString("New Tab Below", comment: "Menu item title")
        )
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.closeTabsToRightMenuTitle(for: .bottomTab),
            NSLocalizedString("Close Tabs to the Right", comment: "Menu item title")
        )
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.closeTabsToRightMenuTitle(for: .rightTab),
            NSLocalizedString("Close Tabs Below", comment: "Menu item title")
        )
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.pinTabMenuTitle(isPinned: true),
            NSLocalizedString("Unpin Tab", comment: "Menu item title")
        )
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.pinTabMenuTitle(isPinned: false),
            NSLocalizedString("Pin Tab", comment: "Menu item title")
        )
    }

    func testCloseMenuEligibility() {
        let single = TerminalWindowTabContextMenuCoordinator.closeMenuEligibility(tabsPinned: [false], targetIndex: 0)
        XCTAssertFalse(single.hasUnpinnedOther)
        XCTAssertFalse(single.hasUnpinnedToRight)

        let allPinned = TerminalWindowTabContextMenuCoordinator.closeMenuEligibility(tabsPinned: [false, true, true], targetIndex: 0)
        XCTAssertFalse(allPinned.hasUnpinnedOther)
        XCTAssertFalse(allPinned.hasUnpinnedToRight)

        let onlyBefore = TerminalWindowTabContextMenuCoordinator.closeMenuEligibility(tabsPinned: [false, true, false], targetIndex: 2)
        XCTAssertTrue(onlyBefore.hasUnpinnedOther)
        XCTAssertFalse(onlyBefore.hasUnpinnedToRight)

        let hasAfter = TerminalWindowTabContextMenuCoordinator.closeMenuEligibility(tabsPinned: [true, false, false], targetIndex: 1)
        XCTAssertTrue(hasAfter.hasUnpinnedOther)
        XCTAssertTrue(hasAfter.hasUnpinnedToRight)
    }

    func testMinimalMenuAppearanceName() {
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.minimalMenuAppearanceName(perceivedBrightness: 0.2),
            .darkAqua
        )
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.minimalMenuAppearanceName(perceivedBrightness: 0.5),
            .aqua
        )
        XCTAssertEqual(
            TerminalWindowTabContextMenuCoordinator.minimalMenuAppearanceName(perceivedBrightness: 0.9),
            .aqua
        )
    }
}
