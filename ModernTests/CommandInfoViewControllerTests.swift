//
//  CommandInfoViewControllerTests.swift
//  ModernTests
//

import AppKit
import XCTest
@testable import iTerm2SharedARC

private final class RecordingCommandInfoDelegate: NSObject, CommandInfoViewControllerDelegate {
    var sentStrings: [String] = []
    var composerStrings: [String] = []
    var selectedMarks: [VT100ScreenMarkReading] = []

    func commandInfoSend(_ string: String) {
        sentStrings.append(string)
    }

    func commandInfoOpenInCompose(_ string: String) {
        composerStrings.append(string)
    }

    func commandInfoSelectOutput(_ mark: VT100ScreenMarkReading) {
        selectedMarks.append(mark)
    }
}

final class CommandInfoViewControllerTests: XCTestCase {
    private func makeController(
        command: String = "ls -la",
        directory: String? = "/tmp",
        returnCode: Int = 0,
        runningTime: TimeInterval? = 1.25,
        size: Int = 1024,
        lines: Int = 12,
        startDate: Date? = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> (CommandInfoViewController, VT100ScreenMark, () -> Void, RecordingCommandInfoDelegate) {
        let mark = VT100ScreenMark()
        var capturedSeal: iTermPromiseSeal!
        var settled = false
        let outputPromise = iTermRenegablePromise<NSString>({ seal in
            capturedSeal = seal
        }, renege: {
            if !settled {
                settled = true
                capturedSeal?.rejectWithDefaultError()
            }
        })
        let fulfillOutput = {
            if !settled {
                settled = true
                capturedSeal.fulfill("hello output" as NSString)
            }
        }
        let vc = CommandInfoViewController(
            mark: mark,
            command: command,
            directory: directory,
            remoteHost: nil,
            returnCode: iTermPromise(value: NSNumber(value: returnCode)),
            runningTime: runningTime,
            size: size,
            lines: lines,
            outputPromise: outputPromise,
            outputProgress: Progress(),
            startDate: startDate
        )
        let delegate = RecordingCommandInfoDelegate()
        vc.delegate = delegate
        return (vc, mark, fulfillOutput, delegate)
    }

    func testLoadsProgrammaticallyAndFormatsFields() {
        let (vc, _, _, _) = makeController(returnCode: 0, size: 2048, lines: 1)
        vc.loadViewIfNeeded()
        vc.sizeToFit()

        XCTAssertTrue(vc.view is CommandInfoView)
        XCTAssertNotNil(vc.stackView)
        XCTAssertNotNil(vc.copiedView)
        XCTAssertTrue(vc.copiedView.isHidden)
        XCTAssertEqual(vc.command.stringValue, "ls -la")
        XCTAssertEqual(vc.directory.stringValue, "/tmp")
        XCTAssertTrue(vc.sendDirectory.isEnabled)
        XCTAssertTrue(vc.copyDirectory.isEnabled)
        XCTAssertEqual(vc.returnCode.stringValue, "0 ✅")
        XCTAssertEqual(vc.runningTime.stringValue, "0:01.250")
        XCTAssertTrue(vc.output.stringValue.contains("(1 line)"))
        XCTAssertFalse(vc.copyOutput.isEnabled)
        XCTAssertFalse(vc.progressIndicator.isHidden)
        XCTAssertTrue(vc.startedAt.stringValue.hasPrefix("Started at "))
        XCTAssertGreaterThan(vc.view.frame.width, 0)
        XCTAssertGreaterThan(vc.view.frame.height, 0)
    }

    func testNonZeroReturnCodeAndMissingDirectoryAndStartDate() {
        let (vc, _, _, _) = makeController(
            directory: nil,
            returnCode: 2,
            runningTime: nil,
            size: 12,
            lines: 3,
            startDate: nil
        )
        vc.loadViewIfNeeded()

        XCTAssertEqual(vc.returnCode.stringValue, "2 🛑")
        XCTAssertEqual(vc.returnCode.textColor, .red)
        XCTAssertEqual(vc.runningTime.stringValue, "Unknown")
        XCTAssertEqual(vc.directory.stringValue, "")
        XCTAssertFalse(vc.sendDirectory.isEnabled)
        XCTAssertFalse(vc.copyDirectory.isEnabled)
        XCTAssertTrue(vc.output.stringValue.contains("(3 lines)"))
        XCTAssertTrue(vc.startedAtStackView.isHidden)
        XCTAssertNil(vc.startedAtStackView.superview)
    }

    func testOutputPromiseEnablesCopyAndHidesProgress() {
        let (vc, _, fulfillOutput, _) = makeController()
        vc.loadViewIfNeeded()

        XCTAssertFalse(vc.copyOutput.isEnabled)
        XCTAssertFalse(vc.progressIndicator.isHidden)

        let enabled = expectation(description: "copyOutput enabled after promise fulfills")
        fulfillOutput()
        DispatchQueue.main.async {
            if vc.copyOutput.isEnabled && vc.progressIndicator.isHidden {
                enabled.fulfill()
            }
        }
        wait(for: [enabled], timeout: 2.0)
    }

    func testDelegateCallbacks() {
        let (vc, mark, _, delegate) = makeController(command: "echo hi", directory: "/tmp/my dir")
        vc.loadViewIfNeeded()

        vc.sendCommand(vc)
        vc.sendDirectory(vc)
        vc.openInComposer(vc)
        vc.selectOutput(vc)

        XCTAssertEqual(delegate.sentStrings, ["echo hi", "/tmp/my dir"])
        XCTAssertEqual(delegate.composerStrings, ["cd /tmp/my\\ dir\necho hi"])
        XCTAssertEqual(delegate.selectedMarks.count, 1)
        XCTAssertTrue(delegate.selectedMarks.first === mark)
    }
}
