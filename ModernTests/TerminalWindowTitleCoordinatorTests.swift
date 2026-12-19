//
//  TerminalWindowTitleCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowTitleCoordinatorTests: XCTestCase {
    func testCanShowSubtitleInTitlebar() {
        XCTAssertTrue(TerminalWindowTitleCoordinator.canShowSubtitleInTitlebar(tabStyle: .TAB_STYLE_MINIMAL))
        XCTAssertFalse(TerminalWindowTitleCoordinator.canShowSubtitleInTitlebar(tabStyle: .TAB_STYLE_COMPACT))
        XCTAssertFalse(TerminalWindowTitleCoordinator.canShowSubtitleInTitlebar(tabStyle: .TAB_STYLE_AUTOMATIC))
        XCTAssertFalse(TerminalWindowTitleCoordinator.canShowSubtitleInTitlebar(tabStyle: .TAB_STYLE_DARK))
    }

    func testFormatTransientTitle() {
        let narrow = TerminalWindowTitleCoordinator.formatTransientTitle(
            undecoratedTitle: "zsh",
            columns: 80,
            rows: 24,
            windowWidth: 200,
            detail: "100x200px"
        )
        XCTAssertEqual(narrow, "80✕24")

        let wide = TerminalWindowTitleCoordinator.formatTransientTitle(
            undecoratedTitle: "zsh",
            columns: 80,
            rows: 24,
            windowWidth: 800,
            detail: "100x200px"
        )
        XCTAssertEqual(wide, "zsh \u{2014} 80✕24 \u{2014}\u{00a0}100x200px")

        let alreadyIncludesSize = TerminalWindowTitleCoordinator.formatTransientTitle(
            undecoratedTitle: "zsh 80✕24",
            columns: 80,
            rows: 24,
            windowWidth: 800,
            detail: nil
        )
        XCTAssertEqual(alreadyIncludesSize, "zsh 80✕24")
    }

    func testDecorateTitleTruncatesAndAppliesDecorations() {
        let longTitle = String(repeating: "a", count: 300)
        let truncated = TerminalWindowTitleCoordinator.decorateTitle(
            longTitle,
            showWindowNumber: true,
            windowNumber: 2,
            includeInlineWindowNumber: true,
            tmuxClientName: "work",
            showBell: true
        )
        XCTAssertEqual(truncated.windowTitle, "2. " + String(repeating: "a", count: 256) + "… [work] 🔔")
        XCTAssertEqual(truncated.titleExcludingWindowNumber, String(repeating: "a", count: 256) + "… [work] 🔔")

        let nilTitle = TerminalWindowTitleCoordinator.decorateTitle(
            nil,
            showWindowNumber: false,
            windowNumber: 1,
            includeInlineWindowNumber: false,
            tmuxClientName: nil,
            showBell: false
        )
        XCTAssertEqual(nilTitle.windowTitle, "")
        XCTAssertEqual(nilTitle.titleExcludingWindowNumber, "")
    }

    func testFormatWindowMenuTitle() {
        XCTAssertEqual(
            TerminalWindowTitleCoordinator.formatWindowMenuTitle(
                windowTitle: "1. zsh",
                contentViewTitle: "zsh",
                includeShortcut: false,
                modifiers: "⌘",
                windowNumber: 1
            ),
            "1. zsh"
        )
        XCTAssertEqual(
            TerminalWindowTitleCoordinator.formatWindowMenuTitle(
                windowTitle: "1. zsh",
                contentViewTitle: "zsh",
                includeShortcut: true,
                modifiers: "⌘",
                windowNumber: 1
            ),
            "zsh —\u{00a0}⌘1"
        )
        XCTAssertEqual(
            TerminalWindowTitleCoordinator.formatWindowMenuTitle(
                windowTitle: "10. zsh",
                contentViewTitle: "zsh",
                includeShortcut: true,
                modifiers: "⌘",
                windowNumber: 10
            ),
            "10. zsh —\u{00a0}10"
        )
    }

    func testObjectMethodRegistryRegistersSetTitle() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowTitleCoordinator(terminal: terminal)
        let registry = coordinator.objectMethodRegistry()
        XCTAssertNotNil(registry)
        XCTAssertTrue(registry?.haveFunction(withName: "set_title", namespace: "iterm2", arguments: ["title"]) ?? false)
        coordinator.invalidate()
    }
}
