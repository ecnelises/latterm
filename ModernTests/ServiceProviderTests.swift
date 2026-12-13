import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class ServiceProviderTests: XCTestCase {
    private func pasteboard() -> NSPasteboard {
        let board = NSPasteboard(name: .init(UUID().uuidString))
        addTeardownBlock { board.releaseGlobally() }
        return board
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("目录 \(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testServicesKeepTheirObjectiveCSelectors() {
        let provider = ServiceProvider()
        XCTAssertTrue(provider.responds(to: NSSelectorFromString("openTab:userData:error:")))
        XCTAssertTrue(provider.responds(to: NSSelectorFromString("openWindow:userData:error:")))
        XCTAssertEqual(NSStringFromClass(ServiceProvider.self), "iTermServiceProvider")
    }

    func testOrderedFileURLsUseParentDirectoriesAndIgnoreMissingAndWebURLs() throws {
        let board = pasteboard()
        let first = try directory()
        let second = try directory()
        let file = first.appendingPathComponent("file name.txt")
        try Data().write(to: file)
        let web = try XCTUnwrap(URL(string: "https://example.org/tmp"))
        let missing = second.appendingPathComponent("missing")
        let remote = try XCTUnwrap(URL(string: "file://example.org/tmp"))
        let urls = [file, web, second, missing, remote, first]
        XCTAssertTrue(board.writeObjects(urls.map { $0 as NSURL }))
        XCTAssertEqual(ServiceProvider.directories(from: board), [first.path, second.path, first.path])
    }

    func testLegacyFilenamesAndPlainPaths() throws {
        let board = pasteboard()
        let folder = try directory()
        let file = folder.appendingPathComponent("no extension")
        try Data().write(to: file)
        XCTAssertTrue(board.setPropertyList([file.path, folder.path], forType: .init("NSFilenamesPboardType")))
        XCTAssertEqual(ServiceProvider.directories(from: board), [folder.path, folder.path])
        board.clearContents()
        XCTAssertTrue(board.setString(file.path, forType: .string))
        XCTAssertEqual(ServiceProvider.directories(from: board), [folder.path])
        board.clearContents()
        XCTAssertTrue(board.setString("https://example.org/tmp", forType: .string))
        XCTAssertTrue(ServiceProvider.directories(from: board).isEmpty)
    }

    func testTabTargetsAndWindowIndependence() throws {
        let board = pasteboard()
        let first = try directory()
        let second = try directory()
        XCTAssertTrue(board.writeObjects([first as NSURL, second as NSURL]))
        let current = TerminalWindowTestFixture()
        let created = TerminalWindowTestFixture()
        defer {
            created.close()
            current.close()
        }
        var active: PseudoTerminal?
        var paths: [String] = []
        var targets: [PseudoTerminal?] = []
        let provider = ServiceProvider(currentTerminal: { active }) { path, target in
            paths.append(path)
            targets.append(target)
            return target ?? created.terminal
        }
        provider.openTab(board, userData: nil, error: nil)
        XCTAssertEqual(paths, [first.path, second.path])
        XCTAssertEqual(targets.count, 2)
        XCTAssertNil(targets.first ?? nil)
        XCTAssertTrue((targets.last ?? nil) === created.terminal)

        active = current.terminal
        targets.removeAll()
        provider.openTab(board, userData: nil, error: nil)
        XCTAssertEqual(targets.count, 2)
        XCTAssertTrue(targets.allSatisfy { $0 === current.terminal })

        targets.removeAll()
        provider.openWindow(board, userData: nil, error: nil)
        XCTAssertEqual(targets.count, 2)
        XCTAssertTrue(targets.allSatisfy { $0 == nil })

        _ = current.terminal.perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil)
        XCTAssertTrue(current.terminal.layoutLocked)
        targets.removeAll()
        provider.openTab(board, userData: nil, error: nil)
        XCTAssertEqual(targets.count, 2)
        XCTAssertNil(targets.first ?? nil)
        XCTAssertTrue((targets.last ?? nil) === created.terminal)
    }

    func testWorkingDirectoryIsOverriddenOnlyOnTheLaunchedProfile() {
        let original: [AnyHashable: Any] = [KEY_NAME: "Test", KEY_WORKING_DIRECTORY: "/original"]
        let copy = ServiceProvider.profile(original, in: "/selected")
        XCTAssertEqual(copy[KEY_NAME] as? String, "Test")
        XCTAssertEqual(copy[KEY_CUSTOM_DIRECTORY] as? String, kProfilePreferenceInitialDirectoryCustomValue)
        XCTAssertEqual(copy[KEY_WORKING_DIRECTORY] as? String, "/selected")
        XCTAssertEqual(original[KEY_WORKING_DIRECTORY] as? String, "/original")
        XCTAssertNil(original[KEY_CUSTOM_DIRECTORY])
    }
}
