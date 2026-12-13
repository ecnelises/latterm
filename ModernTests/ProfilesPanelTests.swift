import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class ProfilesPanelTests: XCTestCase {
    private final class Actions: NSObject {
        var calls: [Selector] = []
        @objc func openBookmarkInTab(_ sender: Any) { calls.append(#selector(openBookmarkInTab(_:))) }
        @objc func openBookmarkInWindow(_ sender: Any) { calls.append(#selector(openBookmarkInWindow(_:))) }
    }

    private func button(_ panel: ProfilesPanel, _ action: Selector) throws -> NSButton {
        let content = try XCTUnwrap(panel.contentView)
        return try XCTUnwrap(content.subviews.compactMap { $0 as? NSButton }.first { $0.action == action })
    }

    func testProgrammaticPanelPreservesActionsAndResizeMargins() throws {
        let controller = iTermProfilesWindowController()
        let panel = try XCTUnwrap(controller.window as? ProfilesPanel)
        defer { controller.close() }
        XCTAssertTrue(panel.profiles.delegate === controller)
        XCTAssertTrue(panel.initialFirstResponder === panel.profiles)
        XCTAssertNotNil(panel.restorationClass)
        XCTAssertTrue(panel.isRestorable)
        let content = try XCTUnwrap(panel.contentView)
        let buttons = content.subviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 8)
        let sizes = [panel.contentMinSize, NSSize(width: 1090, height: 560)]
        for size in sizes {
            panel.setContentSize(size)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(panel.profiles.frame.width, size.width - 40, accuracy: 1)
            XCTAssertEqual(panel.profiles.frame.height, size.height - 106, accuracy: 1)
            for (index, button) in buttons.enumerated() {
                XCTAssertTrue(button.target === controller)
                XCTAssertTrue(controller.responds(to: button.action))
                XCTAssertTrue(content.bounds.contains(button.frame))
                XCTAssertLessThanOrEqual(button.frame.maxY, panel.profiles.frame.minY)
                for other in buttons.dropFirst(index + 1) {
                    XCTAssertFalse(button.frame.intersects(other.frame), "\(button.title) overlaps \(other.title)")
                }
            }
        }
    }

    func testSelectionAndOptionSplitControls() throws {
        let controller = iTermProfilesWindowController()
        let panel = try XCTUnwrap(controller.window as? ProfilesPanel)
        defer { controller.close() }
        let horizontal = try button(panel, #selector(iTermProfilesWindowController.openBookmarkInHorizontalPane(_:)))
        let vertical = try button(panel, #selector(iTermProfilesWindowController.openBookmarkInVerticalPane(_:)))
        let group = try button(panel, #selector(iTermProfilesWindowController.newTabsInNewWindow(_:)))
        let tab = try button(panel, #selector(Actions.openBookmarkInTab(_:)))
        let window = try button(panel, #selector(Actions.openBookmarkInWindow(_:)))
        XCTAssertEqual(horizontal.keyEquivalent, "D")
        XCTAssertEqual(vertical.keyEquivalent, "d")
        XCTAssertEqual(vertical.keyEquivalentModifierMask, .command)
        for count in 0...2 {
            for hasTerminal in [true, false] {
                for allowsTabs in [true, false] {
                    panel.updateSelection(count: count, allowsTabs: allowsTabs, hasTerminal: hasTerminal)
                    XCTAssertEqual(horizontal.isEnabled, count == 2 || (count == 1 && hasTerminal))
                    XCTAssertEqual(vertical.isEnabled, horizontal.isEnabled)
                    XCTAssertEqual(group.isEnabled, count == 2 && allowsTabs)
                    XCTAssertEqual(tab.isEnabled, count > 0 && allowsTabs)
                    XCTAssertEqual(window.isEnabled, count > 0)
                    XCTAssertEqual(window.keyEquivalentModifierMask, count > 0 && !allowsTabs ? [] : .shift)
                }
            }
        }
        panel.updateSplitIcons(.option)
        XCTAssertNotNil(horizontal.image)
        XCTAssertNotNil(vertical.image)
        panel.updateSplitIcons([])
        XCTAssertNil(horizontal.image)
        XCTAssertNil(vertical.image)
    }

    func testReturnAndDoubleClickOpenTheSelectionOnlyOnce() throws {
        let controller = iTermProfilesWindowController()
        let panel = try XCTUnwrap(controller.window as? ProfilesPanel)
        defer { controller.close() }
        let spy = Actions()
        let tab = #selector(Actions.openBookmarkInTab(_:))
        let window = #selector(Actions.openBookmarkInWindow(_:))
        try button(panel, tab).target = spy
        try button(panel, window).target = spy
        panel.updateSelection(count: 0, allowsTabs: true, hasTerminal: true)
        XCTAssertFalse(panel.openSelection([]))
        panel.updateSelection(count: 3, allowsTabs: true, hasTerminal: true)
        func pressReturn(_ modifiers: NSEvent.ModifierFlags) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                       timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                       characters: "\r", charactersIgnoringModifiers: "\r",
                                                       isARepeat: false, keyCode: 36))
            XCTAssertTrue(panel.performKeyEquivalent(with: event))
        }
        try pressReturn([])
        try pressReturn(.shift)
        XCTAssertTrue(panel.openSelection(.shift))
        panel.updateSelection(count: 2, allowsTabs: false, hasTerminal: true)
        try pressReturn([])
        XCTAssertEqual(spy.calls, [tab, window, window, window])
    }

    func testLegacyStateRestoresTagsAndCloseAfterOpening() throws {
        let controller = iTermProfilesWindowController()
        let panel = try XCTUnwrap(controller.window as? ProfilesPanel)
        defer { controller.close() }
        for show in [true, false] {
            let archive = NSKeyedArchiver(requiringSecureCoding: true)
            archive.encode(show, forKey: "Tags Open")
            archive.encode(!show, forKey: "Close After Opening")
            archive.finishEncoding()
            let decoder = try NSKeyedUnarchiver(forReadingFrom: archive.encodedData)
            panel.restoreState(with: decoder)
            decoder.finishDecoding()
            XCTAssertEqual(panel.profiles.tagsVisible, show)
            XCTAssertEqual(panel.closeAfterOpening, !show)
        }
    }
}
