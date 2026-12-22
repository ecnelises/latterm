//
//  PerformanceTests.swift
//  PerformanceTests
//
//  Performance tests for VT100Screen fast-path optimizations.
//  This target builds with Deployment configuration (optimized, no ASan).
//

import XCTest
import iTerm2SharedARC

class PerformanceTests: XCTestCase {
    private let ptyReader = DispatchQueue(label: "PerformanceTests.ptyReader", attributes: .concurrent)

    private func makeSession() -> FakeSession {
        let session = FakeSession()
        let screen = session.screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, mutableState, _ in
            mutableState.terminalEnabled = true
            mutableState.terminal!.termType = "xterm"
            mutableState.terminal!.encoding = String.Encoding.utf8.rawValue
            mutableState.maxScrollbackLines = 100_000
            screen.destructivelySetScreenWidth(120, height: 50, mutableState: mutableState)
        })
        return session
    }

    private func makeMixedToken(_ string: String) -> VT100Token {
        let token = VT100Token()
        token.type = VT100_MIXED_ASCII_CR_LF;
        var data = string.data(using: .utf8)!
        data.withUnsafeMutableBytes { umrbp -> Void in
            let umbp = umrbp.assumingMemoryBound(to: CChar.self)
            token.setAsciiBytes(umbp.baseAddress!,
                                length: Int32(umbp.count))
            token.realizeCRLFs(withCapacity: 10)
            for i in 0..<umbp.count {
                if umbp[i] == 10 || umbp[i] == 13 {
                    token.appendCRLF(Int32(i))
                }
            }
        }
        return token
    }

    // MARK: - Performance Tests

    // Each sample starts with an empty terminal. Exclude setup, assertions and
    // teardown from both the elapsed-time and process-memory measurements.
    private var sampleOptions: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        return options
    }

    private var pipelineMetrics: [XCTMetric] {
        [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]
    }

    private static func sendReads(_ data: Data, to screen: VT100Screen) {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: CChar.self)
            for offset in stride(from: 0, to: bytes.count, by: 16 * 1024) {
                let length = min(16 * 1024, bytes.count - offset)
                screen.threadedReadTask(UnsafeMutablePointer(mutating: bytes.baseAddress! + offset),
                                        length: Int32(length))
            }
        }
    }

    // Feed PTY-sized reads to the production parser and token executor. A join
    // alone can interrupt a partially executed batch, so wait until all input
    // bytes have been accounted for before taking the main-thread snapshot.
    private func write(_ streams: [(FakeSession, Data)]) {
        let completions = streams.map { session, data in
            let drained = expectation(description: "Executed the complete PTY stream")
            let screen = session.screen
            let expected = data.count
            var executed = 0
            session.onExecutorUpdate = { update in
                guard update.numberOfBytesExecutedTotal > 0 else { return }
                executed += update.numberOfBytesExecutedTotal
                if executed >= expected {
                    XCTAssertEqual(executed, expected)
                    drained.fulfill()
                }
            }
            ptyReader.async {
                Self.sendReads(data, to: screen)
            }
            return drained
        }
        wait(for: completions, timeout: 60)
        for (session, _) in streams {
            session.onExecutorUpdate = nil
            let screen = session.screen
            screen.performLightweightBlock(joinedThreads: { state in
                _ = screen.synchronize(withConfig: session.configuration,
                                       expect: nil, checkTriggers: .none,
                                       resetOverflow: false, mutableState: state)
            })
        }
    }

    private func measureOutput(line: String,
                               lines: Int,
                               prefix: String = "",
                               verify: (ScreenCharArray) -> Void) {
        let data = Data((prefix + String(repeating: line + "\r\n", count: lines)).utf8)
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let session = self.makeSession()
            let terminal = session.screen
            self.startMeasuring()
            self.write([(session, data)])
            self.stopMeasuring()
            XCTAssertEqual(terminal.numberOfLines(), Int32(lines + 1))
            verify(terminal.screenCharArray(forLine: Int32(lines / 2)))
            verify(terminal.screenCharArray(forLine: Int32(lines - 1)))
        }
    }

    private final class WriteSink: PTYTask {
        var descriptor: Int32 = -1
        override var fd: Int32 { descriptor }
    }

    // Isolate PTY input queue work from shell scheduling and terminal echo.
    // One call per 1 KiB write uses the same fairness limit as TaskNotifier.
    func testPTYQueuedPasteDrain() throws {
        let descriptor = open("/dev/null", O_WRONLY)
        guard descriptor >= 0 else { return XCTFail("Could not open write sink") }
        defer { close(descriptor) }
        let task = try XCTUnwrap(WriteSink())
        task.descriptor = descriptor
        let paste = Data(repeating: 0x61, count: 1024 * 1024)
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            task.write(paste)
            XCTAssertFalse(task.writeBufferHasRoom)
            self.startMeasuring()
            for _ in 0..<(paste.count / 1024) {
                task.processWrite()
            }
            self.stopMeasuring()
            XCTAssertTrue(task.writeBufferHasRoom)
            XCTAssertFalse(task.hasBrokenPipe())
        }
    }

    func testPTYPlainTextThroughput() {
        measureOutput(line: String(repeating: "abcdefghij", count: 10), lines: 16_384) { row in
            XCTAssertEqual(row.line[99].code, 106) // j
        }
    }

    // The checkpoint waits for execution and a joined snapshot without
    // waiting for the activity notification consumed by the session UI.
    func testPTYPlainTextCheckpoint() {
        let lines = 16_384
        let row = String(repeating: "abcdefghij", count: 10) + "\r\n"
        let data = Data(String(repeating: row, count: lines).utf8)
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let session = self.makeSession()
            let screen = session.screen
            let drained = self.expectation(description: "Checkpoint has the last row")
            self.startMeasuring()
            self.ptyReader.async {
                Self.sendReads(data, to: screen)
                screen.prepareForJobHandoff { ready in
                    XCTAssertTrue(ready)
                    drained.fulfill()
                }
            }
            self.wait(for: [drained], timeout: 60)
            self.stopMeasuring()
            withExtendedLifetime(session) {
                XCTAssertEqual(screen.numberOfLines(), Int32(lines + 1))
                XCTAssertEqual(screen.screenCharArray(forLine: Int32(lines - 1)).line[99].code, 106)
            }
        }
    }

    // Same total bytes as the plain-text sample, split across four independent
    // readers. Distinct row contents catch cross-pane delivery or lost output.
    func testPTYConcurrentPaneThroughput() {
        let lines = 4_096
        let markers = Array("ABCD".utf8)
        let streams = markers.map { marker in
            let row = String(repeating: Character(UnicodeScalar(marker)), count: 100) + "\r\n"
            return Data(String(repeating: row, count: lines).utf8)
        }
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let panes = streams.map { (self.makeSession(), $0) }
            self.startMeasuring()
            self.write(panes)
            self.stopMeasuring()
            for ((session, _), marker) in zip(panes, markers) {
                let screen = session.screen
                XCTAssertEqual(screen.numberOfLines(), Int32(lines + 1))
                for row in [0, lines / 2, lines - 1] {
                    let line = screen.screenCharArray(forLine: Int32(row))
                    XCTAssertEqual(line.line[0].code, UInt16(marker))
                    XCTAssertEqual(line.line[99].code, UInt16(marker))
                }
            }
        }
    }

    func testPTYShortLinesThroughput() {
        measureOutput(line: "x", lines: 32_768) { row in
            XCTAssertEqual(row.line[0].code, 120)
        }
    }

    func testPTYFrequentSGRThroughput() {
        let run = "\u{1b}[31mred\u{1b}[32mgreen\u{1b}[0m"
        measureOutput(line: String(repeating: run, count: 10), lines: 1_024) { row in
            XCTAssertEqual(row.line[0].foregroundColor, 1)
            XCTAssertEqual(row.line[3].foregroundColor, 2)
        }
    }

    func testPTYTrueColorThroughput() {
        let run = "\u{1b}[38;2;11;27;93;48:5:234;1mfile\u{1b}[0m "
        measureOutput(line: String(repeating: run, count: 16), lines: 1_024) { row in
            XCTAssertEqual(row.line[0].fgBlue, 93)
            XCTAssertEqual(row.line[0].backgroundColor, 234)
            XCTAssertEqual(row.line[0].bold, 1)
            XCTAssertEqual(row.line[4].bold, 0)
        }
    }

    // Change a colored underline on existing text, including the external
    // attribute index. An unchanged neighbor must retain its original style.
    func testPTYRestyleGrid() throws {
        let grid = try XCTUnwrap(VT100Grid(size: VT100GridSizeMake(120, 50), delegate: nil))
        let start = VT100GridCoord(x: 1, y: 0)
        let end = VT100GridCoord(x: 118, y: 49)
        func style(_ value: Int32) -> CSIParam {
            var csi = CSIParam()
            for code: Int32 in [4, 58, 5, value, 1] {
                XCTAssertTrue(iTermParserAddCSIParameter(&csi, code))
            }
            return csi
        }
        let first = style(17)
        let second = style(29)
        grid.setSGR(first, inRectFrom: start, to: end)
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            self.startMeasuring()
            for _ in 0..<4 {
                grid.setSGR(second, inRectFrom: start, to: end)
                grid.setSGR(first, inRectFrom: start, to: end)
            }
            self.stopMeasuring()
            let row = grid.screenChars(atLineNumber: 49)!
            XCTAssertEqual(row[118].bold, 1)
            XCTAssertEqual(row[119].bold, 0)
            let attrs = grid.lineInfo(atLineNumber: 49).externalAttributesCreatingIfNeeded(false)
            XCTAssertEqual(attrs?.attribute(at: 118)?.underlineColor.red, 17)
            XCTAssertNil(attrs?.attribute(at: 119))
        }
    }

    func testPTYHyperlinkedScrollbackThroughput() {
        let url = "https://example.com/"
        measureOutput(line: String(repeating: "abcdefghij", count: 10), lines: 16_384,
                      prefix: "\u{1b}]8;;" + url + "\u{7}") { row in
            XCTAssertEqual(row.eaIndex?.attribute(at: 99)?.url?.url.absoluteString, url)
        }
    }

    // A link in the middle of each log line exercises bounded grid attributes
    // and the ordinary parser path, including both OSC 8 transitions.
    func testPTYLinkedLogLines() {
        let url = "https://example.com/trace"
        let label = String(repeating: "abcdefghij", count: 8)
        let line = "Log: \u{1b}]8;;\(url)\u{7}\(label)\u{1b}]8;;\u{7} ok"
        measureOutput(line: line, lines: 4_096) { row in
            XCTAssertEqual(row.stringValue, "Log: \(label) ok")
            XCTAssertNil(row.eaIndex?.attribute(at: 4)?.url)
            XCTAssertEqual(row.eaIndex?.attribute(at: 5)?.url?.url.absoluteString, url)
            XCTAssertEqual(row.eaIndex?.attribute(at: 84)?.url?.url.absoluteString, url)
            XCTAssertNil(row.eaIndex?.attribute(at: 85)?.url)
        }
    }

    // File and build links share a row in compiler and CI logs. A second
    // link exercises separated spans through grid writes and scrollback.
    func testPTYMultipleLinksPerLine() {
        let file = "https://example.com/source"
        let build = "https://example.com/build"
        let left = String(repeating: "s", count: 38)
        let right = String(repeating: "b", count: 38)
        let close = "\u{1b}]8;;\u{7}"
        let line = "src \u{1b}]8;;\(file)\u{7}\(left)\(close) -> \u{1b}]8;;\(build)\u{7}\(right)\(close) ok"
        measureOutput(line: line, lines: 4_096) { row in
            XCTAssertEqual(row.stringValue, "src \(left) -> \(right) ok")
            XCTAssertNil(row.eaIndex?.attribute(at: 3))
            XCTAssertEqual(row.eaIndex?.attribute(at: 4)?.url?.url.absoluteString, file)
            XCTAssertEqual(row.eaIndex?.attribute(at: 41)?.url?.url.absoluteString, file)
            XCTAssertNil(row.eaIndex?.attribute(at: 42))
            XCTAssertNil(row.eaIndex?.attribute(at: 45))
            XCTAssertEqual(row.eaIndex?.attribute(at: 46)?.url?.url.absoluteString, build)
            XCTAssertEqual(row.eaIndex?.attribute(at: 83)?.url?.url.absoluteString, build)
            XCTAssertNil(row.eaIndex?.attribute(at: 84))
        }
    }

    func testPTYMixedUnicodeThroughput() {
        let line = String(repeating: "build 完成 ", count: 8)
        measureOutput(line: line, lines: 4_096) { row in
            XCTAssertEqual(row.stringValue, line)
        }
    }

    private func measureSearch(query: String, mode: iTermFindMode, normal: String, hit: String,
                               perHit: Int = 1, perMiss: Int = 0, terminalCells: Bool = false) {
        let history = LineBuffer()
        let lines = 8_192
        var continuation = screen_char_t()
        continuation.code = UInt16(EOL_HARD)
        let metadata = iTermImmutableMetadataDefault()
        for i in 0..<lines {
            let text = i % 64 == 0 ? hit : normal
            var cells = text.utf16.map { code in
                var cell = screen_char_t()
                cell.code = code
                return cell
            }
            var length = Int32(cells.count)
            if terminalCells {
                cells = Array(repeating: screen_char_t(), count: text.utf16.count * 2)
                length = Int32(cells.count)
                var wide = ObjCBool(false)
                StringToScreenChars(text, &cells, screen_char_t(), screen_char_t(), &length, false,
                                    nil, &wide, .none, 9, false, nil)
                if wide.boolValue { history.mayHaveDoubleWidthCharacter = true }
            }
            history.appendLine(&cells, length: length, partial: false, width: 120,
                               metadata: metadata, continuation: continuation)
        }
        let matches = (lines / 64) * perHit + (lines - lines / 64) * perMiss
        let end = history.lastPosition()
        _ = history.numLines(withWidth: 120)
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let search = FindContext()
            var found = 0
            self.startMeasuring()
            history.prepareToSearch(for: query, startingAt: history.firstPosition(), options: .multipleResults,
                                    mode: mode, with: search)
            repeat {
                history.findSubstring(search, stopAt: end)
                found += search.results.count
            } while search.status != .NotFound
            self.stopMeasuring()
            XCTAssertEqual(found, matches)
        }
    }

    private let logLine = "10:20:30 [worker] GET /v1/documents/45 200 OK (32 ms) request completed"
    private let failureLine = "10:20:30 [worker] GET /v1/documents/45 500 FAILED (32 ms) retry in 5s"

    func testPTYSearchLiteral() {
        measureSearch(query: "FAILED", mode: .caseSensitiveSubstring, normal: logLine, hit: failureLine)
    }

    func testPTYSearchSmartCase() {
        measureSearch(query: "failed", mode: .smartCaseSensitivity, normal: logLine, hit: failureLine)
    }

    func testPTYSearchRegex() {
        measureSearch(query: "5[0-9]{2} FAILED", mode: .caseSensitiveRegex, normal: logLine, hit: failureLine)
    }

    func testPTYSearchUnicode() {
        measureSearch(query: "失败", mode: .caseSensitiveSubstring, normal: logLine + " 请求完成", hit: failureLine + " 请求失败")
    }

    func testPTYSearchWideLog() {
        measureSearch(query: "失败", mode: .smartCaseSensitivity,
                      normal: logLine + " 请求完成", hit: failureLine + " 请求失败", terminalCells: true)
    }

    func testPTYSearchAccentedLog() {
        measureSearch(query: "echec", mode: .smartCaseSensitivity,
                      normal: logLine + " terminé", hit: failureLine + " échec", terminalCells: true)
    }

    func testPTYSearchFrequent() {
        measureSearch(query: "GET", mode: .caseSensitiveSubstring, normal: logLine, hit: failureLine, perMiss: 1)
    }

    func testLongScrollbackResize() {
        let lines = 16_384
        let line = String(repeating: "abcdefghij", count: 10) + "\r\n"
        let data = Data(String(repeating: line, count: lines).utf8)
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let session = self.makeSession()
            let terminal = session.screen
            self.write([(session, data)])
            XCTAssertEqual(terminal.numberOfLines(), Int32(lines + 1))
            self.startMeasuring()
            terminal.size = VT100GridSizeMake(60, 40)
            let narrowRows = terminal.numberOfLines()
            terminal.size = VT100GridSizeMake(120, 50)
            self.stopMeasuring()
            XCTAssertEqual(narrowRows, Int32(2 * lines + 1))
            XCTAssertEqual(terminal.numberOfLines(), Int32(lines + 1))
            XCTAssertEqual(terminal.screenCharArray(forLine: 0).line[99].code, 106)
        }
    }

    // Keep the history partly filled. Unused allocation space is common
    // in the active block and should cost nothing to serialize or clone.
    private func makeHistory() -> LineBlock {
        let block = LineBlock(rawBufferSize: 32_768, absoluteBlockNumber: 0)
        var continuation = screen_char_t()
        continuation.code = UInt16(EOL_HARD)
        var cell = screen_char_t()
        for row in 0..<1024 {
            cell.code = UInt16(65 + row % 26)
            XCTAssertTrue(block.appendLine(&cell, length: 1, partial: false, width: 120,
                                           metadata: iTermImmutableMetadataDefault(), continuation: continuation))
        }
        return block
    }

    private func makeIndexedHistory() -> LineBuffer {
        let buffer = LineBuffer(blockSize: 64)
        var continuation = screen_char_t()
        continuation.code = UInt16(EOL_HARD)
        var row = [screen_char_t](repeating: screen_char_t(), count: 32)
        for i in row.indices { row[i].code = UInt16(i + 65) }
        for _ in 0..<1024 {
            buffer.appendLine(&row, length: 32, partial: false, width: 80,
                              metadata: iTermImmutableMetadataDefault(), continuation: continuation)
            buffer.appendLine(&row, length: 32, partial: false, width: 80,
                              metadata: iTermImmutableMetadataDefault(), continuation: continuation)
        }
        XCTAssertEqual(buffer.numLines(withWidth: 80), 2048)
        return buffer
    }

    func testPTYHistoryCoordinates() {
        let source = makeIndexedHistory()
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            var valid = ObjCBool(false)
            var roundTrips = 0
            self.startMeasuring()
            for index in 0..<8192 {
                let coord = VT100GridCoord(x: 7, y: Int32(index * 683 % 2048))
                guard let position = source.position(forCoordinate: coord, width: 80, offset: 0) else { continue }
                let result = source.coordinate(for: position, width: 80, extendsRight: false, ok: &valid)
                if valid.boolValue && coord.x == result.x && coord.y == result.y { roundTrips += 1 }
            }
            self.stopMeasuring()
            XCTAssertEqual(roundTrips, 8192)
        }
    }

    func testPTYHistorySeek() {
        let source = makeIndexedHistory()
        let context = FindContext()
        let position = source.firstPosition()
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            var valid = 0
            self.startMeasuring()
            for index in 0..<2048 {
                position.absolutePosition = Int64((index * 683 % 2048) * 32 + 7)
                source.prepareToSearch(for: "value", startingAt: position, options: [],
                                       mode: .caseSensitiveSubstring, with: context)
                if context.status == .Searching { valid += 1 }
            }
            self.stopMeasuring()
            XCTAssertEqual(valid, 2048)
        }
    }

    func testPTYHistorySuffix() {
        let source = makeIndexedHistory()
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            self.startMeasuring()
            let snapshots = (0..<64).map { _ in source.copy(withMinimumLines: 16, atWidth: 80) }
            self.stopMeasuring()
            for snapshot in snapshots {
                XCTAssertEqual(snapshot.numLines(withWidth: 80), 16)
                XCTAssertEqual(snapshot.firstPosition().absolutePosition, 65_024)
            }
        }
    }

    private func makeArchiveBuffer() -> LineBuffer {
        let buffer = LineBuffer()
        var continuation = screen_char_t()
        continuation.code = UInt16(EOL_HARD)
        var cell = screen_char_t()
        cell.code = 65
        for i in 0..<16_384 {
            if i > 0 && i.isMultiple(of: 1024) { buffer.forceSeal() }
            buffer.appendLine(&cell, length: 1, partial: false, width: 80,
                              metadata: iTermImmutableMetadataDefault(), continuation: continuation)
        }
        return buffer
    }

    func testPTYRestoreHistoryArchive() throws {
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        makeArchiveBuffer().encode(encoder, maxLines: .max)
        let state = try XCTUnwrap(encoder.mutableDictionary as? [AnyHashable: Any])
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            self.startMeasuring()
            let buffer = LineBuffer(dictionary: state, maintainBidiInfo: true)
            self.stopMeasuring()
            XCTAssertEqual(buffer?.numLines(withWidth: 80), 16_384)
            XCTAssertEqual(buffer?.lastPosition().absolutePosition, 16_384)
        }
    }

    func testPTYSaveHistoryArchive() {
        let source = makeArchiveBuffer()
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
            self.startMeasuring()
            source.encode(encoder, maxLines: .max)
            self.stopMeasuring()
            XCTAssertEqual((encoder.mutableDictionary["Blocks"] as? NSArray)?.count, 16)
        }
    }

    func testPTYRestoreScrollback() {
        let saved = makeHistory().dictionary()
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            self.startMeasuring()
            let blocks = (0..<16).compactMap { LineBlock(dictionary: saved, absoluteBlockNumber: Int64($0)) }
            self.stopMeasuring()
            XCTAssertEqual(blocks.count, 16)
            for block in blocks {
                XCTAssertEqual(block.numRawLines(), 1024)
                XCTAssertEqual(block.screenCharArray(forRawLine: 1023).line[0].code, 74)
            }
        }
    }

    func testPTYForkScrollback() {
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let source = self.makeHistory()
            self.startMeasuring()
            let snapshots = (0..<2048).map { _ in source.cowCopy() }
            self.stopMeasuring()
            XCTAssertTrue(snapshots.allSatisfy { $0.numRawLines() == 1024 })
        }
    }

    func testPTYMutateScrollbackSnapshots() {
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let source = self.makeHistory()
            let snapshots = (0..<64).map { _ in source.cowCopy() }
            var cell = screen_char_t()
            var end = screen_char_t()
            end.code = UInt16(EOL_HARD)
            let metadata = iTermImmutableMetadataDefault()
            var appended = 0
            self.startMeasuring()
            for (index, block) in snapshots.enumerated() {
                cell.code = UInt16(33 + index)
                if block.appendLine(&cell, length: 1, partial: false, width: 120,
                                    metadata: metadata, continuation: end) {
                    appended += 1
                }
            }
            self.stopMeasuring()
            XCTAssertEqual(appended, snapshots.count)
            XCTAssertEqual(source.numRawLines(), 1024)
            for (index, block) in snapshots.enumerated() {
                XCTAssertEqual(block.numRawLines(), 1025)
                XCTAssertEqual(block.screenCharArray(forRawLine: 1024).line[0].code, UInt16(33 + index))
            }
        }
    }

    func testScreenSynchronizationWithUnchangedTerminalModes() {
        measureScreenSynchronization { _ in }
    }

    func testScreenSynchronizationAtMultilinePrompt() {
        measureScreenSynchronization { terminal in
            terminal.performBlock(joinedThreads: { _, state, _ in
                state.terminalPromptDidStart(false, kind: .initial, freshLine: true, aid: nil)
                for _ in 0..<3 {
                    state.appendString(atCursor: String(repeating: "project-path/", count: 8))
                    state.appendCarriageReturnLineFeed()
                }
                state.appendString(atCursor: "$ ")
                state.terminalCommandDidStart()
            })
            XCTAssertEqual(terminal.immutableState.promptStateDictionary["name"] as? String, "enteringCommand")
        }
    }

    private func measureScreenSynchronization(prepare: (VT100Screen) -> Void) {
        measure(metrics: pipelineMetrics, options: sampleOptions) {
            let session = self.makeSession()
            let terminal = session.screen
            prepare(terminal)
            self.startMeasuring()
            for _ in 0..<256 {
                terminal.performLightweightBlock(joinedThreads: { state in
                    _ = terminal.synchronize(withConfig: session.configuration,
                                             expect: nil, checkTriggers: .none,
                                             resetOverflow: false, mutableState: state)
                })
            }
            self.stopMeasuring()
            XCTAssertEqual(terminal.terminalOutput?.termType, "xterm")
        }
    }

    // Both direct append paths write the same 10,000 lines into a fresh
    // terminal on each sample so accumulated scrollback cannot bias timings.
    private func measureGang(_ append: (VT100ScreenMutableState) -> Void) {
        measure(metrics: [XCTClockMetric()], options: sampleOptions) {
            let session = self.makeSession()
            self.startMeasuring()
            session.screen.performBlock(joinedThreads: { _, state, _ in
                for _ in 0..<100 {
                    append(state)
                }
            })
            self.stopMeasuring()
            XCTAssertEqual(session.screen.numberOfLines(), 10_001)
        }
    }

    private var gangLines: [String] {
        (0..<100).map { index in
            let ch = Character(UnicodeScalar(65 + index % 26)!)
            return String(repeating: ch, count: 80)
        }
    }

    func testGang_fastPathPerformance() {
        let tokens = gangLines.map { makeMixedToken($0 + "\r\n") }
        measureGang { $0.terminalAppendMixedAsciiGang(tokens) }
    }

    func testGang_charAtATimePerformance() {
        let lines = gangLines
        measureGang { state in
            for line in lines {
                state.appendString(atCursor: line)
                state.appendCarriageReturnLineFeed()
            }
        }
    }
}

// MARK: - FakeSession

class FakeSession: NSObject, VT100ScreenDelegate, iTermTriggerSideEffectExecutor {
    var triggerExecutor: iTermTriggerSideEffectExecutor { self }

    let screen = VT100Screen()
    var configuration = VT100MutableScreenConfiguration()
    var selection = iTermSelection()

    func screenConvertAbsoluteRange(_ range: VT100GridAbsCoordRange, toTextDocumentOfType type: String?, filename: String?, forceWide: Bool) {}
    func screenDidHookSSHConductor(withToken token: String, uniqueID: String, boolArgs: String, sshargs: String, dcsID: String, savedState: [AnyHashable : Any]) {}
    func screenDidReadSSHConductorLine(_ string: String, depth: Int32) {}
    func screenHandleIT2(_ string: String?, depth: Int32) {}
    func screenDidUnhookSSHConductor() {}
    func screenDidBeginSSHConductorCommand(withIdentifier identifier: String, depth: Int32) {}
    func screenDidEndSSHConductorCommand(withIdentifier identifier: String, type: String, status: UInt8, depth: Int32) {}
    func screenHandleSSHSideChannelOutput(_ string: String, pid: Int32, channel: UInt8, depth: Int32) {}
    func screenDidReadRawSSHData(_ data: Data) {}
    func screenDidTerminateSSHProcess(_ pid: Int32, code: Int32, depth: Int32) {}
    func screenEndSSH(_ uniqueID: String) -> Int { 0 }
    func screenSSHLocation() -> String { "localhost" }
    func screenBeginFramerRecovery(_ parentDepth: Int32) {}
    func screenHandleFramerRecoveryString(_ string: String) -> ConductorRecovery? { nil }
    func screenFramerRecoveryDidFinish() {}
    func screenDidResynchronizeSSH() {}
    func screenEnsureDefaultMode() {}
    func screenWillSynchronize() {}
    func screenDidSynchronize() {}
    func screenOpen(_ url: URL?, completion: @escaping () -> Void) { completion() }
    func screenReportIconTitle() {}
    func screenReportWindowTitle() {}
    func screenSetPointerShape(_ pointerShape: String) {}
    func screenFold(_ range: NSRange) {}
    func screenStatPath(_ path: String, queue: dispatch_queue_t, completion: @escaping (Int32, UnsafePointer<stat>) -> Void) {
        var s = stat()
        completion(0, &s)
    }
    func screenStartWrappedCommand(_ command: String, channel uid: String) {}
    func screenSync(_ mutableState: VT100ScreenMutableState) {}
    func screenUpdateCommandUse(withGuid screenmarkGuid: String, onHost lastRemoteHost: (any VT100RemoteHostReading)?, toReferToMark screenMark: any VT100ScreenMarkReading) {}
    var onExecutorUpdate: ((VT100ScreenTokenExecutorUpdate) -> Void)?
    func screenExecutorDidUpdate(_ update: VT100ScreenTokenExecutorUpdate) {
        onExecutorUpdate?(update)
    }
    func screenSwitchToSharedState() -> VT100ScreenState { screen.switchToSharedState() }
    func screenRestore(_ state: VT100ScreenState) { screen.restore(state) }
    func screenConfiguration() -> VT100MutableScreenConfiguration { configuration }
    func screenSyncExpect(_ mutableState: VT100ScreenMutableState) {}
    func screenOfferToDisableTriggersInInteractiveApps() {}
    func screenDidUpdateReturnCode(forMark mark: any VT100ScreenMarkReading, remoteHost: (any VT100RemoteHostReading)?) {}
    func screenCopyString(toPasteboard string: String) {}
    func screenReportPasteboard(_ pasteboard: String, completion: @escaping () -> Void) { completion() }
    func screenPostUserNotification(_ string: String, rich: Bool) {}
    func screenRestoreColors(from slot: SavedColorsSlot) {}
    func screenStringForKeypress(withCode keycode: UInt16, flags: NSEvent.ModifierFlags, characters: String, charactersIgnoringModifiers: String) -> String? { characters }
    func screenDidAppendImageData(_ data: Data) {}
    func screenAppend(_ array: ScreenCharArray, metadata: iTermImmutableMetadata, lineBufferGeneration: Int64) {}
    func screenApplicationKeypadModeDidChange(_ mode: Bool) {}
    func screenTerminalAttemptedPasteboardAccess() {}
    func screenReportFocusWillChange(to reportFocus: Bool) {}
    func screenReportPasteBracketingWillChange(to bracket: Bool) {}
    func screenDidReceiveLineFeed(atLineBufferGeneration lineBufferGeneration: Int64) {}
    func screenSoftAlternateScreenModeDidChange(to enabled: Bool, showingAltScreen showing: Bool) {}
    func screenReportKeyUpDidChange(_ reportKeyUp: Bool) {}
    func screenConfirmDownloadNamed(_ name: String, canExceedSize limit: Int) -> Bool { true }
    func screenConfirmDownloadAllowed(_ name: String, size: Int, displayInline: Bool, promptIfBig: UnsafeMutablePointer<ObjCBool>) -> Bool { true }
    func screenAskAboutClearingScrollback() {}
    func screenRangeOfVisibleLines() -> VT100GridRange { VT100GridRangeMake(0, 25) }
    func screenDidResize() {}
    func screenSuggestShellIntegrationUpgrade() {}
    func screenDidDetectShell(_ shell: String) {}
    func screenSetBackgroundImageFile(_ filename: String) {}
    func screenSetBadgeFormat(_ theFormat: String) {}
    func screenSetUserVar(_ kvp: String) {}
    func screenShouldReduceFlicker() -> Bool { false }
    func screenUnicodeVersion() -> Int { 9 }
    func screenSetUnicodeVersion(_ unicodeVersion: Int) {}
    func screenSetLabel(_ label: String, forKey keyName: String) {}
    func screenPushKeyLabels(_ value: String) {}
    func screenPopKeyLabels(_ value: String) {}
    func screenSendModifiersDidChange() {}
    func screenKeyReportingFlagsDidChange(_ wholeValueReplaced: Bool) {}
    func screenDidResetKeyReportingLocally() {}
    func screenReportVariableNamed(_ name: String) {}
    func screenReportCapabilities() {}
    func screenCommandDidChange(to command: String, atPrompt: Bool, hadCommand: Bool, haveCommand: Bool) {}
    func screenDidExecuteCommand(_ command: String?, range: VT100GridCoordRange, onHost host: (any VT100RemoteHostReading)?, inDirectory directory: String?, mark: (any VT100ScreenMarkReading)?) {}
    func screenCommandDidExit(withCode code: Int32, keyReportingFlags: VT100TerminalKeyReportingFlags, mark maybeMark: (any VT100ScreenMarkReading)?) {}
    func screenCommandDidAbort(onLine line: Int32, outputRange: VT100GridCoordRange, command: String, mark: any VT100ScreenMarkReading) {}
    func screenLogWorkingDirectory(onAbsoluteLine absLine: Int64, remoteHost: (any VT100RemoteHostReading)?, withDirectory directory: String?, pushType: VT100ScreenWorkingDirectoryPushType, accepted: Bool) {}
    func screenDidClearScrollbackBuffer() {}
    func screenMouseModeDidChange() {}
    func screenFlashImage(_ identifier: String) {}
    func screenRequestAttention(_ request: VT100AttentionRequestType) {}
    func screenDidTryToUseDECRQCRA() {}
    func screenDisinterSession() {}
    func screenGetWorkingDirectory(completion: @escaping (String?) -> Void) { completion(nil) }
    func screenSetCursorVisible(_ visible: Bool) {}
    func screenSetHighlightCursorLine(_ highlight: Bool) {}
    func screenCursorDidMove(toLine line: Int32) {}
    func screenHasView() -> Bool { true }
    func screenSaveScrollPosition() {}
    func screenDidAdd(_ mark: any iTermMarkProtocol, alert: Bool, completion: @escaping () -> Void) { completion() }
    func screenPromptDidStart(atLine line: Int32) {}
    func screenPromptOfNonInitialKindDidStart(_ kind: VT100PromptKind) {}
    func screenPromptDidEnd(withMark mark: any VT100ScreenMarkReading) {}
    func screenStealFocus() {}
    func screenSetProfile(toProfileNamed value: String) {}
    func screenSetPasteboard(_ value: String) {}
    func screenDidAddNote(_ note: any PTYAnnotationReading, focus: Bool, visible: Bool) {}
    func screenDidAdd(_ porthole: any ObjCPorthole) {}
    func screenCopyBufferToPasteboard() {}
    func screenAppendData(toPasteboard data: Data) {}
    func screenWillReceiveFileNamed(_ name: String, ofSize size: Int, preconfirmed: Bool) -> Bool { true }
    func screenDidFinishReceivingFile() {}
    func screenDidFinishReceivingInlineFile() {}
    func screenDidReceiveBase64FileData(_ data: String, confirm: (String, Int, Int) -> Void) { confirm("", 0, 1) }
    func screenFileReceiptEndedUnexpectedly() {}
    func screenRequestUpload(_ args: String, completion: @escaping () -> Void) { completion() }
    func screenSetCurrentTabColor(_ color: NSColor?) {}
    func screenSetTabColorRedComponent(to color: CGFloat) {}
    func screenSetTabColorGreenComponent(to color: CGFloat) {}
    func screenSetTabColorBlueComponent(to color: CGFloat) {}
    func screenSetColor(_ color: NSColor?, profileKey: String?) -> Bool { true }
    func screenResetColor(withColorMapKey key: Int32, profileKey: String, dark: Bool) -> [NSNumber : Any] { [:] }
    func screenSelectColorPresetNamed(_ name: String) {}
    func screenCurrentHostDidChange(_ host: any VT100RemoteHostReading, pwd workingDirectory: String?, viaSSHIntegration: Bool) {}
    func screenCurrentDirectoryDidChange(to newPath: String?, remoteHost: (any VT100RemoteHostReading)?) {}
    func screenDidReceiveCustomEscapeSequence(withParameters parameters: [String : String], payload: String) {}
    func screenMiniaturizeWindow(_ flag: Bool) {}
    func screenRaise(_ flag: Bool) {}
    func screenSetPreferredProxyIcon(_ value: String?) {}
    func screenWindowIsMiniaturized() -> Bool { false }
    func screenSendReport(_ data: Data) {}
    func screenSendTmuxOSC4Report(_ data: Data) {}
    func screenDidSendAllPendingReports() {}
    func screenWindowScreenFrame() -> NSRect { NSRect(x: 0, y: 0, width: 6000, height: 6000) }
    func screenWindowFrame() -> NSRect { NSRect(x: 0, y: 0, width: 1000, height: 1000) }
    func screenSize() -> NSSize { NSSize(width: 1000, height: 1000) }
    @objc(screenPushCurrentTitleForWindow:)
    func screenPushCurrentTitle(forWindow flag: Bool) {}
    @objc(screenPopCurrentTitleForWindow:completion:)
    func screenPopCurrentTitle(forWindow flag: Bool, completion: @escaping () -> Void) { completion() }
    func screenNumber() -> Int32 { 0 }
    func screenWindowIndex() -> Int32 { 0 }
    func screenTabIndex() -> Int32 { 0 }
    func screenViewIndex() -> Int32 { 0 }
    func screenStartTmuxMode(withDCSIdentifier dcsID: String) {}
    func screenHandleTmuxInput(_ token: VT100Token) {}
    func screenShouldTreatAmbiguousCharsAsDoubleWidth() -> Bool { false }
    func screenActivateBellAudibly(_ audibleBell: Bool, visibly flashBell: Bool, showIndicator showBellIndicator: Bool, quell: Bool) {}
    func screenPrintStringIfAllowed(_ printBuffer: String, completion: @escaping () -> Void) { completion() }
    func screenPrintVisibleAreaIfAllowed() {}
    func screenShouldSendContentsChangedNotification() -> Bool { false }
    func screenRemoveSelection() {}
    func screenMoveSelectionUp(by n: Int32, inRegion region: VT100GridRect) {}
    func screenResetTailFind() {}
    func screenSelection() -> iTermSelection { selection }
    func screenCellSize() -> NSSize { NSSize(width: 10, height: 10) }
    func screenClearHighlights() {}
    func screenNeedsRedraw() {}
    func screenScheduleRedrawSoon() {}
    func screenUpdateDisplay(_ redraw: Bool) {
        _ = screen.synchronize(withConfig: configuration, expect: nil,
                               checkTriggers: .none, resetOverflow: false,
                               mutableState: screen.mutableState)
    }
    func screenRefreshFindOnPageView() {}
    func screenSizeDidChange(withNewTopLine newTop: Int32) {}
    func screenSizeDidChangeWithNewTopLine(at newTop: Int32) {}
    func screenDidReset() {}
    func screenAllowTitleSetting() -> Bool { false }
    func screenDidAppendString(toCurrentLine string: String, isPlainText plainText: Bool, foreground fg: screen_char_t, background bg: screen_char_t, atPrompt: Bool) {}
    func screenDidAppendAsciiData(toCurrentLine asciiData: Data, foreground fg: screen_char_t, background bg: screen_char_t, atPrompt: Bool) {}
    func screenRevealComposer(withPrompt prompt: [ScreenCharArray]) {}
    func screenDismissComposer() {}
    func screenAppendString(toComposer string: String) {}
    func screenSetCursorBlinking(_ blink: Bool) {}
    func screenCursorIsBlinking() -> Bool { false }
    func screenSetCursorType(_ type: ITermCursorType) {}
    func screenGet(_ cursorTypeOut: UnsafeMutablePointer<ITermCursorType>, blinking: UnsafeMutablePointer<ObjCBool>) {}
    func screenResetCursorTypeAndBlink() {}
    func screenShouldInitiateWindowResize() -> PTYSessionResizePermission { .denied }
    func screenResize(toWidth width: Int32, height: Int32) {}
    func screenSetSize(_ proposedSize: VT100GridSize) {}
    func screenSetPointSize(_ proposedSize: NSSize) {}
    func screenSetWindowTitle(_ title: String) {}
    func screenWindowTitle() -> String? { "Window Title" }
    func screenIconTitle() -> String { "Icon Title" }
    func screenSetIconName(_ name: String) {}
    func screenSetSubtitle(_ subtitle: String) {}
    func screenName() -> String { "Name" }
    func screenWindowIsFullscreen() -> Bool { false }
    func screenMoveWindowTopLeftPoint(to point: NSPoint) {}
    let scope = iTermVariableScope()
    func triggerSideEffectVariableScope() -> iTermVariableScope { scope }
    func triggerSideEffectSetTitle(_ newName: String) {}
    func triggerSideEffectInvokeFunctionCall(_ invocation: String, withVariables temporaryVariables: [AnyHashable : Any], captures captureStringArray: [String], trigger: Trigger) {}
    func triggerSideEffectSetValue(_ value: Any?, forVariableNamed name: String) {}
    func triggerSideEffectCurrentDirectoryDidChange(_ newPath: String) {}
    func triggerWriteTextWithoutBroadcasting(_ text: String) {}
    func triggerSideEffectShowAlert(withMessage message: String, rateLimit: iTermRateLimitedUpdate, disable: @escaping () -> Void) {}
    func triggerSideEffectRunBackgroundCommand(_ command: String, pool: iTermBackgroundCommandRunnerPool) {}
    func triggerSideEffectOpenPasswordManager(toAccountName accountName: String?) {}
    func triggerSideEffectLaunchCoprocess(withCommand command: String, identifier: String?, silent: Bool, triggerTitle: String) {}
    func triggerSideEffectPostUserNotification(withMessage message: String) {}
    func triggerSideEffectStopScrolling(atLine absLine: Int64) {}
    func immutableColorMap(_ colorMap: (any iTermColorMapReading)!, didChangeColorForKey theKey: iTermColorMapKey, from before: NSColor!, to after: NSColor!) {}
    func immutableColorMap(_ colorMap: (any iTermColorMapReading)!, dimmingAmountDidChangeTo dimmingAmount: Double) {}
    func immutableColorMap(_ colorMap: (any iTermColorMapReading)!, mutingAmountDidChangeTo mutingAmount: Double) {}
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }
    func screenDidBecomeAutoComposerEligible() {}
    func screenDidExecuteCommand(_ command: String?, absRange range: VT100GridAbsCoordRange, onHost host: (any VT100RemoteHostReading)?, inDirectory directory: String?, mark: (any VT100ScreenMarkReading)?, keyReportingFlags: VT100TerminalKeyReportingFlags, paused: Bool) {}
    func screenOfferToDisableTriggers(inInteractiveApps stats: String) {}
    func screenExecDidFail() {}
    func screenSetProfileProperties(_ dict: [AnyHashable : Any]) {}
    func triggerSessionSetBufferInput(_ shouldBuffer: Bool) {}
    func screenUpdateBlock(_ blockID: String, action: iTermUpdateBlockAction) {}
    func screenPollLocalDirectoryOnly() {}
    func screenDidShiftLines(atAbsLine absLine: Int64, by delta: Int64, mark: (any iTermWidthSavingMark)?, reason: iTermLinesShiftedReason, replacedRange: NSRange, converter: @escaping (VT100GridCoord) -> VT100GridCoord) {}
    func screenDidClearFromAbsoluteLine(toEnd absY: Int64) {}
    func screenResizeResilientCoordinates(_ convert: @escaping (VT100GridAbsCoord) -> VT100GridAbsCoord) {}
    func screenResizeResilientCoordinates(forSavedTree convert: @escaping (VT100GridAbsCoord) -> VT100GridAbsCoord, guid: String) {}
    func screenSetTabStatus(_ status: VT100TabStatusUpdate) {}
    func triggerSideEffectEnterWorkgroup(withIdentifier identifier: String) {}
    func triggerSideEffectExitWorkgroupLeaderOnly(_ leaderOnly: Bool) {}
}
