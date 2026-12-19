import XCTest
@testable import iTerm2SharedARC

@MainActor
final class WindowShortcutAccessoryTests: XCTestCase {
    private static let modifierChangedNotification = Notification.Name("kPSMModifierChangedNotification")

    private func label(in controller: iTermWindowShortcutLabelTitlebarAccessoryViewController) throws -> NSTextField {
        try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSTextField }.first)
    }

    func testProgrammaticInitBuildsRightAlignedTitlebarLabel() throws {
        let controller = try XCTUnwrap(iTermWindowShortcutLabelTitlebarAccessoryViewController())
        XCTAssertEqual(controller.layoutAttribute, .right)

        let field = try label(in: controller)
        XCTAssertEqual(controller.view.frame.size, NSSize(width: 65, height: 22))
        XCTAssertEqual(field.frame, NSRect(x: 0, y: 7, width: 56, height: 17))
        XCTAssertFalse(field.isEditable)
        XCTAssertFalse(field.isSelectable)
        XCTAssertFalse(field.isBordered)
        XCTAssertFalse(field.drawsBackground)
        XCTAssertEqual(field.alignment, .right)
        XCTAssertEqual(field.font, NSFont.titleBarFont(ofSize: NSFont.systemFontSize))
    }

    func testOrdinalFormattingAndModifierChangeNotification() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let key = kPreferenceKeySwitchWindowModifier
        let hadPrevious = defaults.object(forKey: key) != nil
        let previous = defaults.object(forKey: key)
        defer {
            if hadPrevious {
                defaults.set(previous, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }

        let controller = try XCTUnwrap(iTermWindowShortcutLabelTitlebarAccessoryViewController())
        let field = try label(in: controller)

        defaults.set(iTermPreferencesModifierTag.preferencesModifierTagEitherCommand.rawValue, forKey: key)
        controller.ordinal = 0
        XCTAssertEqual(field.stringValue, "")

        controller.ordinal = 1
        XCTAssertEqual(field.stringValue, "\(iTermWindowShortcutLabelTitlebarAccessoryViewController.modifiersString() ?? "")1")

        controller.ordinal = 12
        XCTAssertEqual(field.stringValue, "12")
        XCTAssertEqual(field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                       NSColor.lightGray)

        controller.ordinal = 2
        defaults.set(iTermPreferencesModifierTag.preferenceModifierTagNone.rawValue, forKey: key)
        NotificationCenter.default.post(name: Self.modifierChangedNotification, object: nil)
        XCTAssertEqual(field.stringValue, "2")
        XCTAssertEqual(field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                       NSColor.lightGray)
    }

    func testViewDidLayoutAlignsLabelRelativeToContainerHeight() throws {
        let controller = try XCTUnwrap(iTermWindowShortcutLabelTitlebarAccessoryViewController())
        controller.titlebarStyle = .compact
        controller.view.frame = NSRect(x: 0, y: 0, width: 65, height: 38)
        controller.viewDidLayout()

        let field = try label(in: controller)
        XCTAssertEqual(field.frame.origin.y, 17, accuracy: 0.001)
    }
}
