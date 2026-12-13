import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalSessionPrinterTests: XCTestCase {
    private final class Host: TerminalPrintHost {
        var profileAllowsPrinting = true
        var decision = iTermWarningSelection.kiTermWarningSelection0
        var promptCount = 0
        var permanentlyDisabled = false
        var requests = [String]()
        func confirmRepeatedPrinting() -> iTermWarningSelection {
            promptCount += 1
            return decision
        }
        func disableProfilePrinting() { permanentlyDisabled = true }
        func printTerminalText(_ text: String) { requests.append(text) }
        func printTerminalView() { requests.append("visible") }
    }

    func testConfigurationProbesDoNotTriggerOrPostponeRepeatedPrintPrompt() {
        var now: TimeInterval = 100
        let host = Host()
        let printer = TerminalSessionPrinter(host: host) { now }
        XCTAssertTrue(printer.canPrint(forRequest: false))
        printer.printVisibleArea()
        XCTAssertEqual(host.requests, ["visible"])
        now += 31
        XCTAssertTrue(printer.canPrint(forRequest: false))
        printer.printVisibleArea()
        XCTAssertEqual(host.promptCount, 0)
        host.decision = .kiTermWarningSelection1
        now += 1
        printer.printVisibleArea()
        XCTAssertEqual(host.promptCount, 1)
        XCTAssertFalse(printer.canPrint(forRequest: false))
        now += 300
        XCTAssertTrue(printer.canPrint(forRequest: false))
        printer.printVisibleArea()
        XCTAssertEqual(host.requests, ["visible", "visible", "visible"])
    }

    func testDeferredTextCompletionRunsAfterPrintingOrProfileDenial() async {
        let host = Host()
        let printer = TerminalSessionPrinter(host: host) { 100 }
        await withCheckedContinuation { continuation in
            printer.print(text: "document") {
                XCTAssertEqual(host.requests, ["document"])
                continuation.resume()
            }
            XCTAssertTrue(host.requests.isEmpty)
        }
        host.profileAllowsPrinting = false
        await withCheckedContinuation { continuation in
            printer.print(text: "ignored") { continuation.resume() }
        }
        XCTAssertEqual(host.requests, ["document"])
        XCTAssertEqual(host.promptCount, 0)
    }

    func testPermanentDenialUpdatesOwningProfileOnceAndRejectsLaterRequests() {
        var now: TimeInterval = 500
        let host = Host()
        let printer = TerminalSessionPrinter(host: host) { now }
        printer.printVisibleArea()
        host.decision = .kiTermWarningSelection2
        printer.printVisibleArea()
        XCTAssertTrue(host.permanentlyDisabled)
        now += 601
        printer.printVisibleArea()
        XCTAssertEqual(host.promptCount, 1)
        XCTAssertEqual(host.requests, ["visible"])
    }

    func testPlainTextUsesTerminalFontWithoutColorAccessory() {
        let view = NSTextView()
        let font = NSFont.monospacedSystemFont(ofSize: 15, weight: .medium)
        XCTAssertNil(TerminalPrintJob.prepare(view, content: "plain", font: font))
        XCTAssertEqual(view.string, "plain")
        XCTAssertEqual(view.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, font)
    }

    func testPrintPreviewUsesSavedColorsAndRestoresOriginalRuns() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let view = NSTextView()
        let original = NSAttributedString(string: "red", attributes: [
            .foregroundColor: NSColor.red, .backgroundColor: NSColor.black, .underlineStyle: 1
        ])
        let accessory = try XCTUnwrap(TerminalPrintJob.prepare(view, content: original, font: nil, defaults: defaults))
        XCTAssertEqual(accessory.keyPathsForValuesAffectingPreview(), ["blackAndWhite"])
        let storage = try XCTUnwrap(view.textStorage)
        XCTAssertNil(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        XCTAssertNil(storage.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertEqual(storage.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)

        let checkbox = try XCTUnwrap(accessory.view.subviews.first as? NSButton)
        XCTAssertEqual(checkbox.state, .on)
        checkbox.performClick(nil)
        XCTAssertFalse(accessory.blackAndWhite)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red)
        XCTAssertEqual(storage.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor, .black)
        let next = try XCTUnwrap(TerminalPrintJob.prepare(view, content: original, font: nil, defaults: defaults))
        XCTAssertFalse(next.blackAndWhite)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red)
    }
}
