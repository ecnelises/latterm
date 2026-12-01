import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalSessionTitleTests: XCTestCase {
    func testTerminalWindowIconAndSubtitleRemainLiteral() async throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        let title = #"Build \(release)"#
        let literal = "Build \\\u{200B}(release)"
        pane.screenSetWindowTitle(title)
        pane.screenSetIconName(title)
        pane.screenSetSubtitle(title)
        let scope = pane.genericScope
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionWindowName) as? String, literal)
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionIconName) as? String, literal)
        // The subtitle modifies the session profile after the screen side effect completes.
        await withCheckedContinuation { resume in
            DispatchQueue.main.async { resume.resume() }
        }
        XCTAssertEqual(pane.profile?[KEY_SUBTITLE] as? String, literal)
    }

    func testPoppingAWindowTitleRestoresItsValueBeforeCompletion() async throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        pane.screenSetWindowTitle("First")
        pane.screenPushCurrentTitle(forWindow: true)
        pane.screenSetWindowTitle("Second")
        await withCheckedContinuation { resume in
            pane.screenPopCurrentTitle(forWindow: true) {
                XCTAssertEqual(pane.genericScope.value(forVariableName: iTermVariableKeySessionWindowName) as? String, "First")
                resume.resume()
            }
        }
    }

    func testTitleReportKeepsUnicodeAndUsesTheRequestedTitleSelector() {
        let title = "周报;A|B\r\nC"
        XCTAssertEqual(String(decoding: TerminalSessionTitles.report(title, icon: false), as: UTF8.self),
                       "\u{1b}]l周报 A B  C\u{1b}\\")
        XCTAssertEqual(String(decoding: TerminalSessionTitles.report(nil, icon: true), as: UTF8.self),
                       "\u{1b}]L\u{1b}\\")
    }
}
