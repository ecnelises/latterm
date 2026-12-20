import XCTest
@testable import iTerm2SharedARC

final class PasteStreamTests: XCTestCase {
    private func chunks(_ text: String, limit: Int, bracket: Bool = false,
                        perLine: Bool = false, commands: Bool = false) -> [String] {
        var stream = PasteStream(text, bracket: bracket, perLine: perLine, commands: commands)
        var groups = [""]
        while stream.remaining > 0 {
            let before = stream.remaining
            let chunk = stream.next(limit: limit)
            guard stream.remaining < before else {
                XCTFail("No progress at limit \(limit)")
                break
            }
            groups[groups.count - 1] += chunk.text
            if chunk.waitForPrompt {
                XCTAssertFalse(stream.isBracketOpen)
                XCTAssertGreaterThan(stream.remaining, 0)
                groups.append("")
            }
        }
        XCTAssertFalse(stream.isBracketOpen)
        return groups
    }

    func testExactUTF8AcrossEveryUTF16Boundary() {
        let payload = "a🐚中文e\u{301}👩‍💻\r\n🚀"
        for limit in -1...payload.utf16.count {
            let result = chunks(payload, limit: limit)
            XCTAssertEqual(result.map { Array($0.utf8) }, [Array(payload.utf8)])
            let bracketed = chunks(payload, limit: limit, bracket: true)
            let expected = "\u{1b}[200~" + payload + "\u{1b}[201~"
            XCTAssertEqual(bracketed.map { Array($0.utf8) }, [Array(expected.utf8)])
        }
    }

    func testEmptyLinesAndFinalNewlineDoNotIntroduceExtraPrompt() {
        let lines = ["🌱", "", "three", "四"]
        let endings = ["\r\n", "\r", "\r", "\n"]
        let commands = zip(lines, endings).map(+)
        let payload = commands.joined()
        let bracketed = zip(lines, endings).map { "\u{1b}[200~" + $0 + "\u{1b}[201~" + $1 }
        for limit in 1...32 {
            XCTAssertEqual(chunks(payload, limit: limit, commands: true), commands)
            XCTAssertEqual(chunks(payload, limit: limit, bracket: true, commands: true), bracketed)
            XCTAssertEqual(chunks(payload, limit: limit, bracket: true, perLine: true), [bracketed.joined()])
        }
    }

    func testTinyChunksNeverLeavePartOfAControlSequenceOnTheWire() {
        var stream = PasteStream("🐚B", bracket: true, perLine: false, commands: false)
        XCTAssertEqual(stream.next(limit: 1).text, "\u{1b}[200~🐚")
        XCTAssertTrue(stream.isBracketOpen)
        XCTAssertEqual(stream.next(limit: 1).text, "B\u{1b}[201~")
        XCTAssertFalse(stream.isBracketOpen)
        XCTAssertEqual(stream.remaining, 0)
    }

    func testLeadingCombiningMarkCannotAbsorbThePreviousLineBreak() {
        for newline in ["\n", "\r", "\r\n"] {
            let source = "A" + newline + "\u{301}b"
            let first = "\u{1b}[200~A\u{1b}[201~" + newline
            let second = "\u{1b}[200~\u{301}b\u{1b}[201~"
            for limit in [1, 7, 8, 768] {
                let framed = chunks(source, limit: limit, bracket: true, perLine: true)
                XCTAssertEqual(framed.map { Data($0.utf8) }, [Data((first + second).utf8)])
                let commands = chunks(source, limit: limit, bracket: true, commands: true)
                XCTAssertEqual(commands.map { Data($0.utf8) }, [Data(first.utf8), Data(second.utf8)])
            }
        }
    }

    func testChunkSizeChangesDuringLargePasteKeepAllBytesInOrder() {
        let payload = String(repeating: "🧪abc中\r\n", count: 65_536)
        var stream = PasteStream(payload, bracket: false, perLine: false, commands: false)
        var received = Data()
        for pass in 0..<10_000 {
            if stream.remaining == 0 { break }
            let chunk = stream.next(limit: [1, 768, 16, 4_096][pass % 4])
            received.append(contentsOf: chunk.text.utf8)
        }
        XCTAssertEqual(stream.remaining, 0)
        XCTAssertEqual(received, Data(payload.utf8))
    }
}
