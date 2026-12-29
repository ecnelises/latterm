import XCTest
@testable import iTerm2SharedARC

final class CommandOutputModelTests: XCTestCase {
    private typealias Location = CommandOutputModel.Location

    private struct Payload: Decodable {
        struct Row: Decodable {
            struct Position: Decodable {
                let path: String
                let line: Int
                let column: Int?
            }
            let number: Int
            let severity: String
            let text: String
            let location: Position?
        }
        let formatVersion: Int
        let source: String
        let sessionID: String?
        let commandID: String?
        let capturedLineCount: Int
        let command: String?
        let exitCode: Int?
        let truncated: Bool
        let lines: [Row]
    }

    private func decode(_ json: String) throws -> Payload {
        XCTAssertLessThanOrEqual(json.utf8.count, 16 * 1024)
        return try JSONDecoder().decode(Payload.self, from: Data(json.utf8))
    }

    func testLineTerminatorsBlankRowsAndOriginalSpacing() {
        XCTAssertTrue(CommandOutputModel(text: "").lines.isEmpty)
        let model = CommandOutputModel(text: "\n  一 \r\n\t🧪\r\n\r\nok\n")
        XCTAssertEqual(model.lines.map(\.text), ["", "  一 ", "\t🧪", "", "ok"])
        XCTAssertEqual(model.lines.map(\.number), [1, 2, 3, 4, 5])
        XCTAssertEqual(model.filtered(scope: .all, query: ""), Array(0..<5))
        XCTAssertEqual(model.filtered(scope: .all, query: "  "), [1])
    }

    func testChangesPreserveOrderDuplicatesNumbersAndDiagnostics() throws {
        let old = CommandOutputModel(text: "same\nrepeat\nrepeat\nold\nend")
        let new = CommandOutputModel(text: "same\nrepeat\nFile.swift:42: error: new\nend\n\n尾")
        let diff = try XCTUnwrap(CommandOutputModel.changes(from: old.lines, to: new.lines, source: .command))
        XCTAssertEqual(diff.lines.map(\.copyText), ["- repeat", "- old", "+ File.swift:42: error: new", "+ ", "+ 尾"])
        XCTAssertEqual(diff.lines.map(\.number), [3, 4, 3, 5, 6])
        XCTAssertEqual(diff.lines[2].location?.line, 42)
        XCTAssertEqual(diff.additions.total, 3)
        XCTAssertEqual(diff.filtered(scope: .errors, query: "NEW", addedOnly: true), [2])
        XCTAssertEqual(diff.filtered(scope: .all, query: "", addedOnly: true), [2, 3, 4])
        XCTAssertEqual(diff.filtered(scope: .all, query: "+ "), [])
    }

    func testChangesHandleEmptyAndByteDistinctLines() throws {
        func changes(_ a: String, _ b: String) throws -> [String] {
            try XCTUnwrap(CommandOutputModel.changes(from: CommandOutputModel(text: a).lines,
                                                     to: CommandOutputModel(text: b).lines,
                                                     source: .scrollback)).lines.map(\.copyText)
        }
        XCTAssertEqual(try changes("", ""), [])
        XCTAssertEqual(try changes("ok", "ok"), [])
        XCTAssertEqual(try changes("a", ""), ["- a"])
        XCTAssertEqual(try changes("", "b"), ["+ b"])
        XCTAssertEqual(try changes("é\n x", "e\u{301}\nx"), ["- é", "-  x", "+ e\u{301}", "+ x"])
        XCTAssertEqual(try changes("a\nb\nc", "c\na\nb"), ["+ c", "- c"])
    }

    func testDiagnosticScopesCombineWithCaseInsensitiveLiteralSearch() {
        let model = CommandOutputModel(text: """
        Sources/My App/main.swift:128:12: error: undefined [Name]
        ./Parser.m:8: warning: invalid [name]
        [ERROR] service unavailable
        2026-12-21 10:11:12 WARN continuing
        FAILED tests/example.py::test_parser - AssertionError
        npm ERR! build failed
        errorCount=0, 0 errors and 0 warnings
        """)
        XCTAssertEqual(model.counts.errors, 4)
        XCTAssertEqual(model.counts.warnings, 2)
        XCTAssertEqual(model.filtered(scope: .all, query: "[nAme]"), [0, 1])
        XCTAssertEqual(model.filtered(scope: .errors, query: "[Name]"), [0])
        XCTAssertEqual(model.filtered(scope: .warnings, query: ""), [1, 3])
        XCTAssertEqual(model.filtered(scope: .all, query: ".*"), [])
        XCTAssertEqual(model.lines[0].location, Location(path: "Sources/My App/main.swift", line: 128, column: 12))
        XCTAssertEqual(model.lines[1].location, Location(path: "./Parser.m", line: 8, column: nil))
        XCTAssertNil(model.lines[3].location)
    }

    func testContextMergesOverlappingRangesAndPreservesGaps() {
        let model = CommandOutputModel(text: "error: first\nline\nerror: third\nline\nskip\nline\nerror: last")
        let errors = model.filtered(scope: .errors, query: "")
        XCTAssertEqual(model.includingContext(1, around: errors), [0, 1, 2, 3, 5, 6])
        XCTAssertEqual(model.includingContext(0, around: [6, 2, 2, 0]), errors)
        XCTAssertEqual(model.includingContext(.max, around: [2]), Array(model.lines.indices))
        XCTAssertEqual(model.includingContext(.min, around: [3]), [3])
        XCTAssertTrue(model.includingContext(2, around: [.min, -1, 7, .max]).isEmpty)
        XCTAssertTrue(model.includingContext(2, around: []).isEmpty)
    }

    func testRustArrowKeepsFilteredDiagnosticNavigable() {
        let model = CommandOutputModel(text: """
        error[E0308]: mismatched types
            --> src/main.rs:3:2
        warning: unused import
         --> src/代码.rs:14:27
        """)
        XCTAssertEqual(model.filtered(scope: .errors, query: ""), [0])
        XCTAssertEqual(model.filtered(scope: .warnings, query: ""), [2])
        XCTAssertEqual(model.lines[0].location, Location(path: "src/main.rs", line: 3, column: 2))
        XCTAssertEqual(model.lines[1].location, model.lines[0].location)
        XCTAssertEqual(model.lines[2].location, Location(path: "src/代码.rs", line: 14, column: 27))
    }

    func testStackTraceLocationsAndMalformedCoordinates() {
        let model = CommandOutputModel(text: """
          File "test folder/🧪.py", line 98, in handle
        ValueError: unexpected input
            at run (src/util.js:2:11)
        Makefile:18: recipe failed
        https://example.org:443
        localhost:8080
        127.0.0.1:8080
        src/a.swift:0:9
        src/a.swift:5:0
        src/a.swift:99999999999999999999999999
        """)
        XCTAssertEqual(model.lines[0].location, Location(path: "test folder/🧪.py", line: 98, column: nil))
        XCTAssertEqual(model.lines[1].severity, .errors)
        XCTAssertEqual(model.lines[2].location, Location(path: "src/util.js", line: 2, column: 11))
        XCTAssertEqual(model.lines[3].location, Location(path: "Makefile", line: 18, column: nil))
        XCTAssertTrue(model.lines.dropFirst(4).allSatisfy { $0.location == nil })
    }

    func testPlainAndStructuredExcerptsContainOnlyRequestedRows() throws {
        let model = CommandOutputModel(text: "private\n代码.swift:9:8: error: 🧪\nconfidential\n[WARN] slow\nok")
        let plain = model.excerpt(indices: [-1, 1, 3, 99], command: nil, exitCode: 1, truncated: true)
        XCTAssertEqual(plain, "Exit code 1\n2 | 代码.swift:9:8: error: 🧪\n4 | [WARN] slow\n[truncated]\n")
        let payload = try decode(model.jsonExcerpt(indices: [-1, 1, 3, 99], command: nil, exitCode: 1, truncated: true))
        XCTAssertEqual(payload.formatVersion, 1)
        XCTAssertNil(payload.sessionID)
        XCTAssertNil(payload.commandID)
        XCTAssertNil(payload.command)
        XCTAssertEqual(payload.exitCode, 1)
        XCTAssertTrue(payload.truncated)
        XCTAssertEqual(payload.lines.map(\.number), [2, 4])
        XCTAssertEqual(payload.lines.map(\.severity), ["error", "warning"])
        XCTAssertEqual(payload.lines.map(\.text), [model.lines[1].text, model.lines[3].text])
        XCTAssertEqual(payload.lines.first?.location?.path, "代码.swift")
        XCTAssertEqual(payload.lines.first?.location?.line, 9)
        XCTAssertEqual(payload.lines.first?.location?.column, 8)
        XCTAssertNil(payload.lines.last?.location)

        let command = "printf 'x\\n'"
        let selected = try decode(model.jsonExcerpt(indices: [4], command: command, exitCode: nil, truncated: false))
        XCTAssertFalse(selected.truncated)
        XCTAssertNil(selected.exitCode)
        XCTAssertEqual(selected.command, command)
        XCTAssertEqual(selected.lines.first?.severity, "text")
    }

    func testSingleOversizedLineAndCommandPreserveUnicodeAndValidJSON() throws {
        let huge = String(repeating: "🧪\t\\\"\u{1}", count: 9000)
        let model = CommandOutputModel(text: "error: " + huge + "marker")
        XCTAssertEqual(model.filtered(scope: .errors, query: "MARKER"), [0])
        let plain = model.excerpt(indices: [0], command: huge, exitCode: -9, truncated: false)
        XCTAssertLessThanOrEqual(plain.utf8.count, 16 * 1024)
        XCTAssertTrue(plain.contains("1 | error: "))
        XCTAssertTrue(plain.hasSuffix("[truncated]\n"))
        XCTAssertFalse(plain.contains("\u{fffd}"))

        let payload = try decode(model.jsonExcerpt(indices: [0], command: huge, exitCode: -9, truncated: false))
        XCTAssertTrue(payload.truncated)
        XCTAssertEqual(payload.exitCode, -9)
        let preview = try XCTUnwrap(payload.lines.first?.text)
        XCTAssertTrue(preview.hasPrefix("error: "))
        XCTAssertTrue(model.lines[0].text.hasPrefix(preview))
        XCTAssertTrue(huge.hasPrefix(try XCTUnwrap(payload.command)))
    }

    func testUnmarkedScrollbackIsIdentifiableAfterCopying() throws {
        let model = CommandOutputModel(text: "$ echo hello\nhello", source: .scrollback)
        let json = model.jsonExcerpt(indices: [1], command: nil, exitCode: nil, truncated: false)
        let payload = try decode(json)
        XCTAssertEqual(payload.source, "scrollback")
        XCTAssertNil(payload.command)
        XCTAssertNil(payload.exitCode)
        XCTAssertEqual(payload.capturedLineCount, 2)
        XCTAssertFalse(payload.truncated)
        XCTAssertEqual(payload.lines.map(\.number), [2])
        let plain = model.excerpt(indices: [1], command: nil, exitCode: nil, truncated: false)
        XCTAssertEqual(plain, "Scrollback (no command marks)\n2 | hello\n")
    }

    func testManyRowsStayWithinByteBudget() throws {
        let model = CommandOutputModel(text: String(repeating: "entry\n", count: 8000))
        let indices = model.filtered(scope: .all, query: "")
        let plain = model.excerpt(indices: indices, command: "demo", exitCode: 0, truncated: false)
        XCTAssertTrue(plain.hasPrefix("$ demo\nExit code 0\n1 | entry\n"))
        XCTAssertLessThanOrEqual(plain.utf8.count, 16 * 1024)
        XCTAssertTrue(plain.hasSuffix("[truncated]\n"))
        let sessionID = UUID().uuidString
        let commandID = UUID().uuidString
        let payload = try decode(model.jsonExcerpt(indices: indices, command: "demo", exitCode: 0, truncated: false,
                                                   sessionID: sessionID, commandID: commandID))
        XCTAssertEqual(payload.sessionID, sessionID)
        XCTAssertEqual(payload.commandID, commandID)
        XCTAssertTrue(payload.truncated)
        XCTAssertFalse(payload.lines.isEmpty)
        XCTAssertLessThan(payload.lines.count, indices.count)
        XCTAssertEqual(payload.lines.last?.number, payload.lines.count)
    }

    func testOversizedMetadataCannotExceedJSONBudget() throws {
        let model = CommandOutputModel(text: "x")
        let json = model.jsonExcerpt(indices: [0], command: nil, exitCode: 0, truncated: false,
                                     sessionID: String(repeating: "\u{1}", count: 4096))
        let payload = try decode(json)
        XCTAssertTrue(payload.truncated)
        XCTAssertTrue(payload.lines.isEmpty)
    }
}
