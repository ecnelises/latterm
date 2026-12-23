import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SessionParameterSheetTests: XCTestCase {
    private func run(_ sheet: SessionParameterSheet, parent: NSWindow? = nil,
                     action: @escaping () -> Void) -> String? {
        let timeout = Timer(timeInterval: 10, repeats: false) { _ in
            XCTFail("Parameter sheet did not end")
            NSApp.abortModal()
        }
        defer { timeout.invalidate() }
        RunLoop.main.add(timeout, forMode: .modalPanel)
        RunLoop.main.perform(inModes: [.modalPanel]) {
            MainActor.assumeIsolated {
                XCTAssertTrue(NSApp.modalWindow === sheet.panel)
                action()
            }
        }
        return sheet.run(in: parent)
    }

    private func press(_ key: String, in sheet: SessionParameterSheet) {
        // With an active field editor AppKit can transfer Return from
        // keyEquivalent to defaultButtonCell. Exercise the responder chain.
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: sheet.panel.windowNumber, context: nil,
                                           characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                                           keyCode: key == "\r" ? 36 : 53) else {
            XCTFail("Could not create a parameter key event")
            NSApp.abortModal()
            return
        }
        sheet.panel.sendEvent(event)
    }

    func testLabelFocusAndReturnConfirmTheEnteredValue() {
        let sheet = SessionParameterSheet(key: "$$DEPLOY_TARGET$$")
        XCTAssertEqual(sheet.panel.title, "Session Parameter")
        XCTAssertEqual(sheet.name.stringValue, "“Deploy target”:")
        XCTAssertTrue(sheet.panel.initialFirstResponder === sheet.value)
        let buttons = sheet.panel.contentView?.subviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons?.map(\.keyEquivalent), ["\u{1b}", "\r"])
        let result = run(sheet) {
            sheet.value.stringValue = "prod"
            self.press("\r", in: sheet)
        }
        XCTAssertEqual(result, "prod")
        XCTAssertFalse(sheet.panel.isVisible)
    }

    func testEscapeDiffersFromAcceptingAnEmptyValue() {
        let escaped = SessionParameterSheet(key: "$$VALUE$$")
        XCTAssertNil(run(escaped) {
            escaped.value.stringValue = "discard"
            self.press("\u{1b}", in: escaped)
        })
        let empty = SessionParameterSheet(key: "$$VALUE$$")
        XCTAssertEqual(run(empty) { self.press("\r", in: empty) }, "")
    }

    func testClosingParentCancelsTheParameterAndDismissesTheSheet() {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 440),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        parent.orderFront(nil)
        let sheet = SessionParameterSheet(key: "$$BRANCH$$")
        XCTAssertNil(run(sheet, parent: parent) {
            XCTAssertTrue(parent.attachedSheet === sheet.panel)
            parent.close()
        })
        XCTAssertFalse(sheet.panel.isVisible)
    }

    func testClosingStandalonePromptCancelsLaunching() {
        let sheet = SessionParameterSheet(key: "$$BRANCH$$")
        XCTAssertNil(run(sheet) { sheet.panel.performClose(nil) })
        XCTAssertFalse(sheet.panel.isVisible)
    }
}
