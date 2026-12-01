import AppKit
import Carbon
import XCTest
@testable import iTerm2SharedARC

final class PTYSessionScreenConfigurationTests: XCTestCase {
    func testSessionRefreshOnlyRecordsChangedKeys() {
        let config = VT100MutableScreenConfiguration()
        func update(_ logging: Bool) -> Bool {
            config.updateSession(guid: "test", unicodeVersion: 15, doubleWidth: false, tmux: false,
                                 logging: logging, alert: false, publishing: false)
        }
        XCTAssertTrue(update(false))
        XCTAssertEqual(config.dirtyKeyPaths(), ["sessionGuid", "unicodeVersion"])
        XCTAssertFalse(update(false))
        XCTAssertTrue(config.dirtyKeyPaths().isEmpty)
        XCTAssertTrue(update(true))
        XCTAssertEqual(config.dirtyKeyPaths(), ["loggingEnabled"])
    }

    func testTerminfoCachesKeyboardDigestIncludingUnsupportedKeysAndShiftedArrows() {
        let config = VT100MutableScreenConfiguration()
        var count = 0
        func encode(_ code: UInt16, _ flags: NSEvent.ModifierFlags, _ characters: String) -> String? {
            count += 1
            if code == kVK_F19 { return nil }
            return "\(code)/\(flags.rawValue)/\(characters)"
        }
        XCTAssertTrue(config.updateTerminfo(digest: [:], keypress: encode))
        XCTAssertEqual(count, 35)
        XCTAssertTrue(config.terminfoValues["F9"] is NSNull)
        let shifted = NSEvent.ModifierFlags([.function, .numericPad, .shift]).rawValue
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        XCTAssertEqual(config.terminfoValues["#4"] as? String, "\(kVK_LeftArrow)/\(shifted)/\(left)")
        XCTAssertEqual(config.terminfoValues["kb"] as? String, "\(kVK_Delete)/0/\u{7f}")
        XCTAssertFalse(config.updateTerminfo(digest: [:], keypress: encode))
        XCTAssertEqual(count, 35)
        XCTAssertTrue(config.updateTerminfo(digest: ["layout": 2], keypress: encode))
        XCTAssertEqual(count, 70)
    }
}
