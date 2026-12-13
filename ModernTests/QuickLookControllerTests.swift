import QuickLookUI
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class QuickLookControllerTests: XCTestCase {
    private let first = URL(fileURLWithPath: "/tmp/first.txt")
    private let second = URL(fileURLWithPath: "/tmp/second.txt")

    func testItemsStayOrderedAndStaleIndexesReturnNil() throws {
        let frame = NSRect(x: 370, y: 230, width: 10, height: 20)
        XCTAssertNil(QuickLookController(urls: [], sourceRect: frame))
        let preview = try XCTUnwrap(QuickLookController(urls: [first, second], sourceRect: frame))
        XCTAssertEqual(preview.numberOfPreviewItems(in: nil), 2)
        XCTAssertNil(preview.previewPanel(nil, previewItemAt: -1))
        XCTAssertNil(preview.previewPanel(nil, previewItemAt: 2))
        for (index, url) in [first, second].enumerated() {
            let item = try XCTUnwrap(preview.previewPanel(nil, previewItemAt: index))
            XCTAssertEqual(item.previewItemURL, url)
            XCTAssertEqual(preview.previewPanel(nil, sourceFrameOnScreenFor: item), frame)
        }
    }

    func testPlacementUsesTheSourceDisplayAndAvoidsTheDock() {
        let screen = NSRect(x: -1600, y: 50, width: 1600, height: 850)
        let size = NSSize(width: 500, height: 400)
        for point in [NSPoint(x: -1598, y: 55), NSPoint(x: -5, y: 885), NSPoint(x: -700, y: 430)] {
            let source = NSRect(origin: point, size: NSSize(width: 5, height: 10))
            let origin = QuickLookController.origin(for: size, near: source, in: screen)
            let frame = NSRect(origin: origin, size: size)
            XCTAssertTrue(screen.contains(frame))
            XCTAssertTrue(frame.contains(source))
        }
    }

    func testSwitchingSessionsAndReleasingAnOldOwner() throws {
        let panel = try XCTUnwrap(QLPreviewPanel.shared())
        let window = NSObject()
        let other = NSObject()
        let a = try XCTUnwrap(QuickLookController(urls: [first], sourceRect: .zero))
        let b = try XCTUnwrap(QuickLookController(urls: [second], sourceRect: .zero))
        defer { QuickLookController.dismissSharedPanel() }

        a.attach(to: panel, owner: window)
        QuickLookController.update(for: other, controller: b)
        XCTAssertTrue(panel.dataSource as AnyObject? === a)
        QuickLookController.update(for: window, controller: b)
        a.close()
        XCTAssertTrue(panel.dataSource as AnyObject? === b)
        XCTAssertTrue(panel.delegate as AnyObject? === b)
        QuickLookController.update(for: window, controller: nil)
        XCTAssertNil(panel.dataSource)
        XCTAssertNil(panel.delegate)

        a.attach(to: panel, owner: window)
        b.attach(to: panel, owner: other)
        QuickLookController.endControl(of: panel, owner: window)
        XCTAssertTrue(panel.delegate as AnyObject? === b)
        QuickLookController.endControl(of: panel, owner: other)
        XCTAssertNil(panel.dataSource)
        XCTAssertNil(panel.delegate)
    }

    func testEscapeOnlyConsumesKeyDownAndReleasesThePanel() throws {
        let panel = try XCTUnwrap(QLPreviewPanel.shared())
        let preview = try XCTUnwrap(QuickLookController(urls: [first], sourceRect: .zero))
        var detachCount = 0
        preview.onDetach = { detachCount += 1 }
        preview.attach(to: panel, owner: self)
        defer { preview.close() }
        func event(_ type: NSEvent.EventType, _ text: String) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, characters: text,
                                           charactersIgnoringModifiers: text, isARepeat: false, keyCode: 53))
        }
        XCTAssertFalse(preview.previewPanel(panel, handle: try event(.keyUp, "\u{1b}")))
        XCTAssertFalse(preview.previewPanel(panel, handle: try event(.keyDown, "a")))
        XCTAssertTrue(panel.delegate as AnyObject? === preview)
        XCTAssertTrue(preview.previewPanel(panel, handle: try event(.keyDown, "\u{1b}")))
        QuickLookController.endControl(of: panel, owner: self)
        XCTAssertEqual(detachCount, 1)
        XCTAssertNil(panel.delegate)
        XCTAssertNil(panel.dataSource)
    }

    func testOnlyOwnedInlineImageFilesAreRemoved() throws {
        let data = Data("preview".utf8)
        let image = try XCTUnwrap(iTermImageInfo(dictionary: ["Filename": "sample.png", "Image": data]))
        let url = try autoreleasepool { () throws -> URL in
            let preview = try XCTUnwrap(QuickLookController(image: image, sourceRect: .zero))
            let item = try XCTUnwrap(preview.previewPanel(nil, previewItemAt: 0))
            let url = try XCTUnwrap(item.previewItemURL)
            XCTAssertEqual(try Data(contentsOf: url), data)
            return url
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let ordinary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: ordinary)
        defer { try? FileManager.default.removeItem(at: ordinary) }
        autoreleasepool {
            XCTAssertNotNil(QuickLookController(urls: [ordinary], sourceRect: .zero))
        }
        XCTAssertEqual(try Data(contentsOf: ordinary), data)
    }
}
