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

    private final class ManagerDelegate: NSObject, iTermPasteViewManagerDelegate {
        let scope = iTermVariableScope()
        var cancels = 0
        var visibilityChanges = 0

        func pasteViewManagerDropDownPasteViewVisibilityDidChange() {
            visibilityChanges += 1
        }

        func pasteViewManagerUserDidCancel() {
            cancels += 1
        }

        func pasteViewManagerScope() -> iTermVariableScope { scope }
    }

    func testStoppedDropdownReleasesPasteAndIgnoresLateCancel() throws {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        let manager = iTermPasteViewManager()
        let delegate = ManagerDelegate()
        manager.delegate = delegate
        weak var oldContext: PasteContext?
        let oldController = try autoreleasepool {
            let context = try XCTUnwrap(PasteContext())
            oldContext = context
            manager.pasteContext = context
            manager.bufferLength = 500
            manager.start(in: parent, statusBar: nil)
            let view = try XCTUnwrap(parent.subviews.last)
            let button = try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first)
            let controller = try XCTUnwrap(button.target as? PasteViewController)
            manager.didStop()
            XCTAssertFalse(button.isEnabled)
            return controller
        }
        XCTAssertNil(oldContext)
        XCTAssertEqual(manager.bufferLength, 0)
        XCTAssertFalse(manager.dropDownPasteViewIsVisible)
        manager.pasteContext = try XCTUnwrap(PasteContext())
        manager.bufferLength = 10
        manager.start(in: parent, statusBar: nil)
        defer { manager.didStop() }
        oldController.cancel(nil)
        XCTAssertEqual(delegate.cancels, 0)
        XCTAssertTrue(manager.dropDownPasteViewIsVisible)
    }

    func testStatusBarHandoffPreservesNewOwnerAndDetachesOldCancel() throws {
        let delegate = ManagerDelegate()
        let layout = iTermStatusBarLayout(scope: delegate.scope)
        let status = iTermStatusBarViewController(layout: layout, scope: delegate.scope)
        status.view.frame = NSRect(x: 0, y: 0, width: 500, height: 24)
        let first = iTermPasteViewManager()
        first.delegate = delegate
        first.bufferLength = 500
        weak var oldContext: PasteContext?
        autoreleasepool {
            first.pasteContext = PasteContext()
            oldContext = first.pasteContext
            first.start(in: nil, statusBar: status)
        }
        XCTAssertNotNil(oldContext)
        let original = try XCTUnwrap(status.temporaryRightComponent)
        let button = try XCTUnwrap(original.statusBarComponentView().subviews.compactMap { $0 as? NSButton }.first)
        let controller = try XCTUnwrap(button.target as? PasteViewController)
        status.temporaryRightComponent = nil
        first.temporaryRightStatusBarComponentDidBecomeAvailable()
        XCTAssertTrue(status.temporaryRightComponent === original)

        // While the slot is in use, a new paste can still show its own controls.
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        let second = iTermPasteViewManager()
        second.delegate = delegate
        second.pasteContext = try XCTUnwrap(PasteContext())
        second.bufferLength = 100
        second.start(in: parent, statusBar: status)
        XCTAssertTrue(second.dropDownPasteViewIsVisible)
        XCTAssertTrue(status.temporaryRightComponent === original)
        second.didStop()

        // Another feature now owns the slot while the first paste finishes.
        status.temporaryRightComponent = nil
        second.pasteContext = try XCTUnwrap(PasteContext())
        second.bufferLength = 25
        second.start(in: nil, statusBar: status)
        defer { second.didStop() }
        let replacement = try XCTUnwrap(status.temporaryRightComponent)
        first.temporaryRightStatusBarComponentDidBecomeAvailable()
        XCTAssertTrue(status.temporaryRightComponent === replacement)
        first.didStop()
        XCTAssertTrue(status.temporaryRightComponent === replacement)
        XCTAssertNil(oldContext)
        withExtendedLifetime(original) {
            controller.cancel(button)
            XCTAssertEqual(delegate.cancels, 0)
        }
    }

    func testNoIndicatorWithoutViewOrStatusBar() {
        let manager = iTermPasteViewManager()
        let delegate = ManagerDelegate()
        manager.delegate = delegate
        manager.pasteContext = PasteContext()
        manager.start(in: nil, statusBar: nil)
        XCTAssertFalse(manager.dropDownPasteViewIsVisible)
        manager.didStop()
        manager.didStop()
        XCTAssertNil(manager.pasteContext)
        XCTAssertEqual(delegate.visibilityChanges, 0)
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
