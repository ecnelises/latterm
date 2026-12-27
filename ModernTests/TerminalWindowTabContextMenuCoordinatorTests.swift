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

    func testTabsToCloseForCloseOthersAndToRightRespectsPinnedAndMissingTarget() {
        let tab0 = PTYTab()
        let tab1 = PTYTab()
        let tab2 = PTYTab()
        let tab3 = PTYTab()
        let orphan = PTYTab()
        tab2.isPinned = true
        let tabs = [tab0, tab1, tab2, tab3]

        let others = TerminalWindowTabContextMenuCoordinator.tabsToCloseForCloseOthers(in: tabs, keeping: tab1)
        XCTAssertEqual(others.count, 2)
        XCTAssertTrue(others[0] === tab0)
        XCTAssertTrue(others[1] === tab3)

        let right = TerminalWindowTabContextMenuCoordinator.tabsToCloseToRight(in: tabs, keeping: tab0)
        XCTAssertEqual(right.count, 2)
        XCTAssertTrue(right[0] === tab1)
        XCTAssertTrue(right[1] === tab3)

        XCTAssertTrue(TerminalWindowTabContextMenuCoordinator.tabsToCloseToRight(in: tabs, keeping: tab3).isEmpty)
        XCTAssertTrue(TerminalWindowTabContextMenuCoordinator.tabsToCloseToRight(in: tabs, keeping: nil).isEmpty)
        XCTAssertTrue(TerminalWindowTabContextMenuCoordinator.tabsToCloseToRight(in: tabs, keeping: orphan).isEmpty)
    }
}
