import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class OpenPanelSelectionTests: XCTestCase {
    func testFinishInSelectionOrderEvenWhenFirstDownloadArrivesLast() {
        let directory = FileManager.default.temporaryDirectory
        let first = directory.appendingPathComponent("first")
        let second = directory.appendingPathComponent("second")
        var seal: iTermPromiseSeal?
        let pending = iTermRenegablePromise<NSURL> { seal = $0 }
        let ready = iTermRenegablePromise<NSURL> { $0.fulfill(second as NSURL) }
        let done = expectation(description: "Return the entire selection in order")
        iTermOpenPanel.resolveSelection([pending, ready]) { response, urls in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(response, .OK)
            XCTAssertEqual(urls, [first, second])
            done.fulfill()
        }
        seal?.fulfill(first as NSURL)
        wait(for: [done], timeout: 5)
    }

    func testRejectedRemoteFileCancelsTheWholeSelection() {
        let local = FileManager.default.temporaryDirectory
        let ready = iTermRenegablePromise<NSURL> { $0.fulfill(local as NSURL) }
        let failed = iTermRenegablePromise<NSURL> { $0.reject(CocoaError(.fileReadNoSuchFile)) }
        let done = expectation(description: "Reject partial selection")
        iTermOpenPanel.resolveSelection([ready, failed]) { response, urls in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(response, .cancel)
            XCTAssertNil(urls)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }
}

@MainActor
final class SavePanelTests: XCTestCase {
    private func isolatedDefaults() throws -> UserDefaults {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testSwitchingPickersIgnoresStaleAndDuplicateCompletions() {
        let presentation = SavePanelPresentation()
        let system = NSObject()
        let ssh = NSObject()
        let item = iTermSavePanelItem(filename: "/tmp/document.txt", host: .localhost)
        var results = [String?]()
        presentation.completion = { _, result in results.append(result?.filename) }
        presentation.picker = system
        presentation.picker = ssh
        presentation.finish(system, response: .cancel, item: nil)
        XCTAssertTrue(results.isEmpty)
        presentation.finish(ssh, response: .OK, item: item)
        presentation.finish(ssh, response: .cancel, item: nil)
        XCTAssertEqual(results, [item.filename])
        XCTAssertNil(presentation.picker)
        XCTAssertNil(presentation.completion)

        presentation.picker = system
        presentation.completion = { _, result in results.append(result?.filename) }
        presentation.finish(system, response: .cancel, item: item)
        XCTAssertEqual(results, [item.filename, nil])
    }

    func testExportRestoresItsOwnDirectoryAndAddsExtensionBeforeConfirmation() throws {
        let defaults = try isolatedDefaults()
        defaults.set(["Initial Directory": "/tmp/saved"], forKey: "NoSyncSavePanelSavedSettings_ExportRecording")
        let export = SavePanel(.export("itr"), identifier: "ExportRecording", defaults: defaults)
        let panel = export.makePanel(filename: "Recording")
        XCTAssertEqual(panel.directoryURL?.path, "/tmp/saved")
        XCTAssertEqual(panel.preferredSSHIdentity, .localhost)
        XCTAssertFalse(panel.requireLocalhost)
        XCTAssertNil(panel.accessoryView)
        XCTAssertEqual(export.panel(panel, userEnteredFilename: "Recording", confirmed: false), "Recording")
        XCTAssertEqual(export.panel(panel, userEnteredFilename: "Recording", confirmed: true), "Recording.itr")
        XCTAssertEqual(export.panel(panel, userEnteredFilename: "Recording.itr", confirmed: true), "Recording.itr")
    }

    func testFormatAndTimestampControlsRemainIndependent() async throws {
        let defaults = try isolatedDefaults()
        defaults.set(true, forKey: "NoSyncSaveWithTimestamps")
        let delegate = SavePanel(.contents, identifier: "SaveContents", defaults: defaults)
        let panel = delegate.makePanel(filename: "session.txt")
        let accessory = try XCTUnwrap(panel.accessoryView)
        let formats = try XCTUnwrap(accessory.subviews.compactMap { $0 as? NSPopUpButton }.first)
        let toggle = try XCTUnwrap(accessory.subviews.compactMap { $0 as? NSButton }.first { !($0 is NSPopUpButton) })
        XCTAssertEqual(toggle.state, .on)
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "session", confirmed: true), "session.txt")
        formats.selectItem(at: 1)
        toggle.performClick(nil)
        XCTAssertFalse(defaults.bool(forKey: "NoSyncSaveWithTimestamps"))
        XCTAssertEqual(delegate.panel(panel, userEnteredFilename: "session", confirmed: true), "session.rtf")
        let wrong = iTermSavePanelItem(filename: "/tmp/session.txt", host: .localhost)
        let invalid = await delegate.resolve(wrong) { _ in
            XCTFail()
            return .retry
        }
        XCTAssertEqual(invalid, .cancel)
    }

    func testLogRetryKeepsStyleAndRequiresANewConfirmedFilename() async throws {
        let defaults = try isolatedDefaults()
        let delegate = SavePanel(.log, identifier: "StartSessionLog", defaults: defaults)
        let panel = delegate.makePanel(filename: "")
        let popup = try XCTUnwrap(panel.accessoryView?.subviews.first as? NSPopUpButton)
        XCTAssertTrue(panel.requireLocalhost)
        XCTAssertEqual(popup.numberOfItems, 4)
        popup.selectItem(withTag: Int(iTermLoggingStyle.asciicast.rawValue))
        let existing = URL(fileURLWithPath: #filePath)
        let placeholder = try XCTUnwrap(delegate.panel(panel, userEnteredFilename: existing.lastPathComponent, confirmed: true))
        XCTAssertNotEqual(placeholder, existing.lastPathComponent)
        let item = iTermSavePanelItem(filename: existing.deletingLastPathComponent().appendingPathComponent(placeholder).path,
                                      host: .localhost)
        let retryDecision = await delegate.resolve(item) { _ in .retry }
        XCTAssertEqual(retryDecision, .retry)
        XCTAssertEqual(item.filename, existing.path)
        let retry = delegate.makePanel(filename: existing.lastPathComponent)
        XCTAssertEqual(retry.nameFieldStringValue, existing.lastPathComponent)
        XCTAssertEqual(popup.selectedTag(), Int(iTermLoggingStyle.asciicast.rawValue))
        let unconfirmed = await delegate.resolve(item) { _ in
            XCTFail()
            return .retry
        }
        XCTAssertEqual(unconfirmed, .cancel)
        _ = delegate.panel(retry, userEnteredFilename: existing.lastPathComponent, confirmed: true)
        for append in [false, true] {
            let decision = await delegate.resolve(item) { _ in .accept(append: append) }
            XCTAssertEqual(decision, .accept(append: append))
        }
    }

    func testTerminalExportPreservesUnicodeInPlainTextAndRTF() throws {
        let content = "你好 🌍"
        XCTAssertEqual(try TerminalTextSaver.encoded(content, rich: false), Data(content.utf8))
        let original = NSAttributedString(string: content, attributes: [.foregroundColor: NSColor.red])
        let rtf = try XCTUnwrap(TerminalTextSaver.encoded(original, rich: true))
        let decoded = try XCTUnwrap(NSAttributedString(rtf: rtf, documentAttributes: nil))
        XCTAssertEqual(decoded.string, content)
        XCTAssertNotNil(decoded.attribute(.foregroundColor, at: 0, effectiveRange: nil))
    }
}
