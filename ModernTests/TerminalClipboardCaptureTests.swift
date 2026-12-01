import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalClipboardCaptureTests: XCTestCase {
    func testTerminalWritesOnlyCompletedCaptureToNamedDestination() {
        var names = [NSPasteboard.Name]()
        var values = [Data]()
        let capture = TerminalClipboardCapture(limit: 16, allowed: { true }) { name, data in
            names.append(name)
            values.append(data)
        }
        capture.finish()
        capture.begin("font")
        capture.append(Data("old".utf8))
        capture.begin("find")
        capture.append(Data("one".utf8))
        capture.append(Data("two".utf8))
        capture.finish()
        capture.finish()
        XCTAssertEqual(names, [.find])
        XCTAssertEqual(values, [Data("onetwo".utf8)])
    }

    func testCaptureAtSizeLimitPublishesOnlyPreviouslyAcceptedBytes() {
        var values = [Data]()
        let capture = TerminalClipboardCapture(limit: 4, allowed: { true }) { name, data in
            XCTAssertEqual(name, .general)
            values.append(data)
        }
        capture.begin("ruler")
        capture.append(Data([1, 2, 3, 4]))
        XCTAssertTrue(values.isEmpty)
        capture.append(Data([5]))
        capture.append(Data([6]))
        capture.finish()
        XCTAssertEqual(values, [Data([1, 2, 3, 4])])
    }

    func testRevokedPermissionDiscardsPendingData() {
        var permitted = true
        var values = [Data]()
        let capture = TerminalClipboardCapture(limit: 4, allowed: { permitted }) { _, bytes in values.append(bytes) }
        capture.begin("find")
        capture.append(Data([1]))
        permitted = false
        capture.finish()
        permitted = true
        capture.finish()
        XCTAssertTrue(values.isEmpty)
        capture.begin("font")
        capture.append(Data([2]))
        permitted = false
        capture.append(Data([3]))
        permitted = true
        capture.finish()
        XCTAssertTrue(values.isEmpty)
    }
}
