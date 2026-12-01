import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalCursorPresentationTests: XCTestCase {
    func testExternalCursorOverrideDuringEscapeFlashSurvivesRestoration() {
        let state = TerminalCursorState()
        let apply: (NSNumber?) -> Void = { state.typeOverride = $0 }
        XCTAssertTrue(state.beginFlash(currentType: .CURSOR_BOX, apply: apply))
        XCTAssertEqual(state.typeOverride, NSNumber(value: ITermCursorType.CURSOR_UNDERLINE.rawValue))
        XCTAssertFalse(state.beginFlash(currentType: .CURSOR_UNDERLINE, apply: apply))
        let replacement = NSNumber(value: ITermCursorType.CURSOR_VERTICAL.rawValue)
        apply(replacement)
        state.finishFlash(apply: apply)
        XCTAssertEqual(state.typeOverride, replacement)
        XCTAssertTrue(state.beginFlash(currentType: .CURSOR_VERTICAL, apply: apply))
        state.finishFlash(apply: apply)
        XCTAssertEqual(state.typeOverride, replacement)
    }

    func testScreenDelegateResetsCursorToProfileAndUnknownPointerToDefault() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        pane.setSessionSpecificProfileValues([KEY_ALLOW_CHANGE_CURSOR_BLINK: true, KEY_BLINKING_CURSOR: false])
        pane.screenSetCursorType(.CURSOR_UNDERLINE)
        XCTAssertEqual(pane.cursorTypeOverride, NSNumber(value: ITermCursorType.CURSOR_UNDERLINE.rawValue))
        pane.screenSetCursorBlinking(true)
        XCTAssertTrue(pane.screenCursorIsBlinking())
        pane.screenResetCursorTypeAndBlink()
        XCTAssertNil(pane.cursorTypeOverride)
        XCTAssertFalse(pane.screenCursorIsBlinking())
        pane.screenSetPointerShape("cross_reverse")
        XCTAssertEqual(pane.defaultPointer, NSCursor.crosshair)
        pane.screenSetPointerShape("unspecified")
        XCTAssertNil(pane.defaultPointer)
    }
}
