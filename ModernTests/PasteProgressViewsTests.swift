import XCTest
@testable import iTerm2SharedARC

@MainActor
final class PasteProgressViewsTests: XCTestCase {
    private final class MockPasteDelegate: NSObject, PasteViewControllerDelegate {
        var cancelCount = 0

        func pasteViewControllerDidCancel() {
            cancelCount += 1
        }
    }

    func testMinimalPasteViewBuildsVisualEffectViewAndTracksProgress() throws {
        try withAdvancedSetting("UseOldStyleDropDownViews", false) {
            let context = try XCTUnwrap(PasteContext())
            context.isUpload = false
            let controller = try XCTUnwrap(PasteViewController(context: context, length: 100, mini: false))
            let delegate = MockPasteDelegate()
            controller.delegate = delegate

            let root = try XCTUnwrap(controller.view as? MinimalPasteView)
            XCTAssertEqual(root.frame.size, NSSize(width: 323, height: 60))
            XCTAssertTrue(root.subviews.contains { $0 is NSVisualEffectView })

            let label = try XCTUnwrap(root.subviews.compactMap { $0 as? NSTextField }.first)
            let progress = try XCTUnwrap(root.subviews.compactMap { $0 as? NSProgressIndicator }.first)
            let cancelButton = try XCTUnwrap(root.subviews.compactMap { $0 as? NSButton }.first)

            XCTAssertEqual(label.stringValue, NSLocalizedString("Pasting…", comment: ""))
            controller.remainingLength = 25
            XCTAssertEqual(progress.doubleValue, 0.75, accuracy: 0.001)

            controller.cancel(cancelButton)
            XCTAssertEqual(delegate.cancelCount, 1)
        }
    }

    func testOldStylePasteViewUsesFlippedCoordinatesAndUploadTitle() throws {
        try withAdvancedSetting("UseOldStyleDropDownViews", true) {
            let context = try XCTUnwrap(PasteContext())
            context.isUpload = true
            let controller = try XCTUnwrap(PasteViewController(context: context, length: 0, mini: false))

            let root = try XCTUnwrap(controller.view as? PasteView)
            XCTAssertTrue(root.isFlipped)
            XCTAssertEqual(root.frame.size, NSSize(width: 334, height: 29))

            let label = try XCTUnwrap(root.subviews.compactMap { $0 as? NSTextField }.first)
            let progress = try XCTUnwrap(root.subviews.compactMap { $0 as? NSProgressIndicator }.first)
            XCTAssertEqual(label.stringValue, NSLocalizedString("Sending…", comment: ""))
            XCTAssertEqual(label.frame.origin.y, 8, accuracy: 0.001)

            // Zero total length must not produce NaN.
            controller.remainingLength = 0
            XCTAssertFalse(progress.doubleValue.isNaN)
            XCTAssertEqual(progress.doubleValue, 1.0, accuracy: 0.001)
        }
    }

    func testMiniPasteViewBuildsCompactControls() throws {
        let context = try XCTUnwrap(PasteContext())
        context.isUpload = true
        let controller = try XCTUnwrap(PasteViewController(context: context, length: 200, mini: true))

        XCTAssertTrue(controller.mini)
        XCTAssertEqual(controller.view.frame.size, NSSize(width: 334, height: 18))
        let label = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSTextField }.first)
        let progress = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSProgressIndicator }.first)
        XCTAssertEqual(label.stringValue, NSLocalizedString("Sending…", comment: ""))
        controller.remainingLength = 50
        XCTAssertEqual(progress.doubleValue, 0.75, accuracy: 0.001)
    }

    func testNumberOfSpacesAccessoryLoadsClampsAndSaves() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let key = kPreferenceKeyPasteWarningNumberOfSpacesPerTab
        let hadPrevious = defaults.object(forKey: key) != nil
        let previous = defaults.object(forKey: key)
        defer {
            if hadPrevious {
                defaults.set(previous, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }

        defaults.set(8, forKey: key)
        let controller = try XCTUnwrap(iTermNumberOfSpacesAccessoryViewController())
        _ = controller.view
        XCTAssertEqual(controller.numberOfSpaces, 8)

        let textField = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSTextField }.first { $0.isEditable })
        let stepper = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? NSStepper }.first)

        stepper.integerValue = 12
        _ = stepper.sendAction(stepper.action, to: stepper.target)
        XCTAssertEqual(controller.numberOfSpaces, 12)
        XCTAssertEqual(textField.integerValue, 12)

        textField.integerValue = 250
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: textField)
        XCTAssertEqual(controller.numberOfSpaces, 100)
        XCTAssertEqual(stepper.integerValue, 100)

        textField.integerValue = -5
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: textField)
        XCTAssertEqual(controller.numberOfSpaces, 0)
        XCTAssertEqual(stepper.integerValue, 0)

        stepper.integerValue = 6
        _ = stepper.sendAction(stepper.action, to: stepper.target)
        controller.saveToUserDefaults()
        XCTAssertEqual(iTermPreferences.int(forKey: key), 6)
    }
}
