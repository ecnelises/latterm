import XCTest
@testable import iTerm2SharedARC

final class iTermExternalAttributeSerializationTests: XCTestCase {

    // MARK: - Helpers

    private func makeDualRGB(_ rl: Int32, _ gl: Int32, _ bl: Int32,
                             _ rd: Int32, _ gd: Int32, _ bd: Int32) -> iTermDualModeColor {
        var d = iTermDualModeColor()
        d.valid = ObjCBool(true)
        d.light = VT100TerminalColorValue(red: rl, green: gl, blue: bl, mode: ColorMode24bit,
                                          hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        d.dark = VT100TerminalColorValue(red: rd, green: gd, blue: bd, mode: ColorMode24bit,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        return d
    }

    private func makeDualIndexed(_ nl: Int32, _ nd: Int32) -> iTermDualModeColor {
        var d = iTermDualModeColor()
        d.valid = ObjCBool(true)
        d.light = VT100TerminalColorValue(red: nl, green: 0, blue: 0, mode: ColorModeNormal,
                                          hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        d.dark = VT100TerminalColorValue(red: nd, green: 0, blue: 0, mode: ColorModeNormal,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        return d
    }

    private func dualEqual(_ a: iTermDualModeColor, _ b: iTermDualModeColor) -> Bool {
        if a.valid.boolValue != b.valid.boolValue { return false }
        if !a.valid.boolValue { return true }
        return a.light.red == b.light.red && a.light.green == b.light.green &&
               a.light.blue == b.light.blue && a.light.mode == b.light.mode &&
               a.dark.red == b.dark.red && a.dark.green == b.dark.green &&
               a.dark.blue == b.dark.blue && a.dark.mode == b.dark.mode
    }

    private func makeAttribute(hasUC: Bool = false,
                               uc: VT100TerminalColorValue = VT100TerminalColorValue(),
                               url: iTermURL? = nil,
                               blockIDList: String? = nil,
                               controlCode: NSNumber? = nil,
                               dualFg: iTermDualModeColor = iTermDualModeColor(),
                               dualBg: iTermDualModeColor = iTermDualModeColor()) -> iTermExternalAttribute? {
        return iTermExternalAttribute(havingUnderlineColor: hasUC,
                                      underlineColor: uc,
                                      url: url,
                                      blockIDList: blockIDList,
                                      controlCode: controlCode,
                                      dualModeForeground: dualFg,
                                      dualModeBackground: dualBg)
    }

    func testBoundedRunSurvivesSlicingEditingAndBothArchiveFormats() throws {
        let attr = try XCTUnwrap(makeAttribute(blockIDList: "build"))
        let index = iTermExternalAttributeIndex()
        index.copy(from: iTermUniformExternalAttributes.withAttribute(attr), source: 1, destination: 4, count: 80)
        index.setAttributes(attr, at: 84, count: 4)
        XCTAssertNil(index.attribute(at: 3))
        XCTAssertNil(index.attribute(at: 88))
        XCTAssertEqual(index.attributes.count, 84)
        let clipped = index.subAttributes(in: NSRange(location: 6, length: 5))
        XCTAssertEqual(clipped.attribute(at: 4)?.blockIDList, "build")
        XCTAssertNil(clipped.attribute(at: 5))
        let encoded = index.data()
        let decoded = try XCTUnwrap(iTermExternalAttributeIndex.fromData(encoded))
        let legacy = try XCTUnwrap(iTermExternalAttributeIndex(dictionary: index.dictionaryValue))
        XCTAssertTrue(iTermExternalAttributeIndex.externalAttributeIndex(index, isEqualToIndex: decoded))
        XCTAssertTrue(iTermExternalAttributeIndex.externalAttributeIndex(legacy, isEqualToIndex: index))
        XCTAssertEqual(legacy.data(), encoded)
        let snapshot = index.copy()
        index.erase(in: VT100GridRange(location: 0, length: 8))
        index.erase(in: VT100GridRange(location: 86, length: 10))
        XCTAssertEqual(index.attributes.count, 78)
        index.setAttributes(nil, at: 42, count: 1)
        XCTAssertNil(index.attribute(at: 42))
        XCTAssertTrue(index.attribute(at: 41) === attr)
        XCTAssertTrue(index.attribute(at: 43) === attr)
        XCTAssertEqual(snapshot.data(), encoded)
        XCTAssertTrue(snapshot.attribute(at: 42) === attr)
        XCTAssertFalse(iTermExternalAttributeIndex.externalAttributeIndex(index, isEqualToIndex: snapshot))
    }

    func testOverlappingCopiesPreserveGapsAndDoNotChangeSnapshots() throws {
        let a = try XCTUnwrap(makeAttribute(blockIDList: "A"))
        let b = try XCTUnwrap(makeAttribute(blockIDList: "B"))
        let index = iTermExternalAttributeIndex()
        index.setAttributes(a, at: 1, count: 3)
        let snapshot = index.copy()
        index.copy(from: index, source: 0, destination: 2, count: 4)
        func cells() -> [String] {
            (0..<7).map { index.attribute(at: $0)?.blockIDList ?? "-" }
        }
        XCTAssertEqual(cells(), ["-", "A", "-", "A", "A", "A", "-"])
        index.copy(from: index, source: 2, destination: 0, count: 5)
        XCTAssertEqual(cells(), ["-", "A", "A", "A", "-", "A", "-"])
        index.setAttributes(b, at: 1, count: 3)
        XCTAssertEqual(cells(), ["-", "B", "B", "B", "-", "A", "-"])
        XCTAssertFalse(iTermExternalAttributeIndex.externalAttributeIndex(
            index.subAttributes(in: NSRange(location: 0, length: 4)), isEqualToIndex: snapshot))
        snapshot.copy(into: index)
        XCTAssertEqual(cells(), ["-", "A", "A", "A", "-", "-", "-"])
        index.copy(from: nil, source: 0, destination: 1, count: 3)
        XCTAssertTrue(index.isEmpty)
        XCTAssertFalse(snapshot.isEmpty)
    }

    func testEditsMatchADenseLineIncludingHolesAndOverlappingSources() throws {
        let palette = try ["A", "B", "C"].map { try XCTUnwrap(makeAttribute(blockIDList: $0)) }
        var seed: UInt64 = 0x5eed
        func draw(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % limit
        }
        var cells = [iTermExternalAttribute?](repeating: nil, count: 64)
        let index = iTermExternalAttributeIndex()
        for step in 0..<600 {
            let count = draw(10) + 1
            let start = draw(cells.count - count + 1)
            let target = start..<(start + count)
            let source = draw(cells.count - count + 1)
            let selection = source..<(source + count)
            let snapshot = index.copy()
            let original = cells
            switch draw(7) {
            case 0, 1:
                let value = draw(3) == 0 ? nil : palette[draw(palette.count)]
                index.setAttributes(value, at: Int32(start), count: Int32(count))
                cells.replaceSubrange(target, with: repeatElement(value, count: count))
            case 2:
                index.copy(from: index, source: Int32(source), destination: Int32(start), count: Int32(count))
                cells.replaceSubrange(target, with: original[selection])
            case 3 where cells.count > 30:
                index.delete(NSRange(target))
                cells.removeSubrange(target)
            case 4 where cells.count < 90:
                index.insert(from: index, sourceRange: NSRange(selection), at: Int32(start))
                cells.insert(contentsOf: original[selection], at: start)
            case 5:
                let sub = index.subAttributes(in: NSRange(selection))
                sub.copyPrefix(ofLength: Int32(count), to: index, at: Int32(start))
                for (offset, value) in original[selection].enumerated() where value != nil {
                    cells[start + offset] = value
                }
            default:
                index.copy(from: index, startOffset: Int32(source))
                for (offset, value) in original[source...].enumerated() where value != nil {
                    cells[offset] = value
                }
            }
            let actual = (0..<cells.count).map { index.attribute(at: Int32($0))?.blockIDList }
            XCTAssertEqual(actual, cells.map { $0?.blockIDList }, "step \(step)")
            XCTAssertNil(index.attribute(at: Int32(cells.count)))
            XCTAssertEqual((0..<original.count).map { snapshot.attribute(at: Int32($0))?.blockIDList },
                           original.map { $0?.blockIDList }, "snapshot at step \(step)")
            if step.isMultiple(of: 20) {
                let decoded = try XCTUnwrap(iTermExternalAttributeIndex.fromData(index.data()))
                XCTAssertTrue(iTermExternalAttributeIndex.externalAttributeIndex(index, isEqualToIndex: decoded))
                if !index.isEmpty {
                    let legacy = try XCTUnwrap(iTermExternalAttributeIndex(dictionary: index.dictionaryValue))
                    XCTAssertEqual(legacy.data(), index.data())
                }
            }
        }
    }

    func testEqualAdjacentValuesUseOneArchiveRecordAndKeepGaps() throws {
        let first = try XCTUnwrap(makeAttribute(blockIDList: "one"))
        let second = try XCTUnwrap(iTermExternalAttribute(dictionary: first.dictionaryValue))
        let third = try XCTUnwrap(makeAttribute(blockIDList: "two"))
        let index = iTermExternalAttributeIndex()
        index.setAttributes(first, at: 2, count: 4)
        index.setAttributes(third, at: 17, count: 2)
        index.setAttributes(second, at: 6, count: 9)
        let encoder = iTermTLVEncoder()
        encoder.encode(NSRange(location: 2, length: 13))
        encoder.encodeData(first.data())
        encoder.encode(NSRange(location: 17, length: 2))
        encoder.encodeData(third.data())
        XCTAssertEqual(index.data(), encoder.data)
        let fromCells = iTermExternalAttributeIndex()
        fromCells.attributes = index.attributes
        XCTAssertEqual(fromCells.data(), encoder.data)
    }

    func testLargeDisjointRunsAndSmallEditsStayBoundedInTheBinaryArchive() throws {
        let a = try XCTUnwrap(makeAttribute(blockIDList: "A"))
        let b = try XCTUnwrap(makeAttribute(blockIDList: "B"))
        let index = iTermExternalAttributeIndex()
        index.setAttributes(a, at: 0, count: 20_000_000)
        index.setAttributes(b, at: 30_000_000, count: 20_000_000)
        let original = index.copy()
        index.setAttributes(nil, at: 40_000_000, count: 2)
        index.copy(from: index, source: 10_000_000, destination: 0, count: 35_000_000)
        XCTAssertLessThan(index.data().count, 1024)
        let decoded = try XCTUnwrap(iTermExternalAttributeIndex.fromData(index.data()))
        XCTAssertTrue(iTermExternalAttributeIndex.externalAttributeIndex(index, isEqualToIndex: decoded))
        XCTAssertEqual(decoded.attribute(at: 9_999_999), a)
        XCTAssertNil(decoded.attribute(at: 10_000_000))
        XCTAssertEqual(decoded.attribute(at: 20_000_000), b)
        XCTAssertNil(decoded.attribute(at: 30_000_001))
        XCTAssertEqual(decoded.attribute(at: 30_000_002), b)
        XCTAssertNil(decoded.attribute(at: 40_000_000))
        XCTAssertEqual(original.attribute(at: 40_000_000), b)
    }

    func testUnlinkedRecordCannotInheritThePreviousInlineURL() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/log"))
        let linked = try XCTUnwrap(makeAttribute(url: iTermURL(url: url, identifier: nil, target: nil)))
        let plain = try XCTUnwrap(makeAttribute(blockIDList: "plain"))
        let index = iTermExternalAttributeIndex()
        index.setAttributes(linked, at: 0, count: 4)
        index.setAttributes(plain, at: 4, count: 4)
        let restored = try XCTUnwrap(iTermExternalAttributeIndex.fromData(index.data()))
        XCTAssertEqual(restored.attribute(at: 3)?.url?.url, url)
        XCTAssertEqual(restored.attribute(at: 4)?.blockIDList, "plain")
        XCTAssertNil(restored.attribute(at: 4)?.url)
        XCTAssertNil(restored.attribute(at: 7)?.url)
    }

    func testBulkFormattingMapsRunsAndHolesWithoutExpandingTheRow() throws {
        let width = 20_000_000
        let all = NSRange(location: 0, length: width)
        let mid = NSRange(location: 2, length: width - 4)
        let link = iTermURL(url: try XCTUnwrap(URL(string: "https://example.org/log")), identifier: "a", target: "b")
        let original = try XCTUnwrap(makeAttribute(controlCode: 9, dualFg: makeDualIndexed(4, 6)))
        let row = iTermExternalAttributeIndex()
        row.setAttributes(original, at: 1, count: 3)
        row.setAttributes(original, at: Int32(width - 4), count: 3)
        let snapshot = row.copy()
        var visited = [Bool]()
        row.transformRuns(in: all) { value in
            visited.append(value != nil)
            return value
        }
        XCTAssertEqual(visited, [false, true, false, true, false])
        row.setLineAttribute(.doubleHeightTop, in: all)
        row.setLink(link, in: mid)
        row.setBlockIDList("trace", in: all)
        XCTAssertLessThan(row.data().count, 1024)
        XCTAssertEqual(row.uniformLineAttribute(), .doubleHeightTop)
        XCTAssertNil(row.attribute(at: 1)?.url)
        XCTAssertEqual(row.attribute(at: 2)?.url, link)
        XCTAssertEqual(row.attribute(at: 2)?.controlCodeNumber, 9)
        XCTAssertEqual(row.attribute(at: 2)?.dualModeForeground, original.dualModeForeground)
        XCTAssertEqual(row.attribute(at: 4)?.url, link)
        XCTAssertNil(row.attribute(at: 4)?.controlCodeNumber)
        XCTAssertEqual(row.attribute(at: Int32(width - 2))?.lineAttribute, .doubleHeightTop)
        XCTAssertNil(row.attribute(at: Int32(width - 2))?.url)
        XCTAssertEqual(row.attribute(at: Int32(width - 1))?.blockIDList, "trace")
        XCTAssertNil(row.attribute(at: Int32(width)))
        row.setBlockIDList(nil, in: all)
        row.setLink(nil, in: mid)
        row.setLineAttribute(.singleWidth, in: all)
        XCTAssertEqual(row.data(), snapshot.data())
        XCTAssertEqual(snapshot.attribute(at: 2)?.lineAttribute, .singleWidth)
        XCTAssertNil(snapshot.attribute(at: 4))
    }

    func testUniformBinaryArchiveIsOneRecordAndCannotBeMixedWithBoundedRuns() throws {
        let value = try XCTUnwrap(makeAttribute(blockIDList: "same"))
        let uniform = iTermUniformExternalAttributes.withAttribute(value)
        let bytes = uniform.data()
        let decoded = try XCTUnwrap(iTermExternalAttributeIndex.fromData(bytes))
        XCTAssertTrue(decoded is iTermUniformExternalAttributes)
        XCTAssertEqual(decoded.attribute(at: Int32.max), value)
        XCTAssertEqual(decoded.data(), bytes)
        XCTAssertNil(iTermExternalAttributeIndex.fromData(bytes + bytes))
        let encoder = iTermTLVEncoder()
        encoder.encode(NSRange(location: Int(Int32.max), length: 4))
        encoder.encodeData(value.data())
        XCTAssertNil(iTermExternalAttributeIndex.fromData(encoder.data))
        let prefix = iTermExternalAttributeIndex()
        prefix.setAttributes(value, at: 1, count: 3)
        XCTAssertNil(iTermExternalAttributeIndex.fromData(prefix.data() + bytes))
        let line = iTermExternalAttributeIndex()
        line.insert(from: decoded, sourceRange: NSRange(location: 10, length: 4), at: 2)
        XCTAssertEqual(line.attributes.count, 4)
        XCTAssertNil(line.attribute(at: 1))
        XCTAssertEqual(line.attribute(at: 5), value)
        XCTAssertNil(line.attribute(at: 6))
    }

    func testChangingLineWidthDoesNotMutateSharedAttributes() throws {
        let value = try XCTUnwrap(makeAttribute(blockIDList: "row", controlCode: 65,
                                                dualFg: makeDualIndexed(3, 4)))
        let original = value.data()
        let wide = try XCTUnwrap(value.copy(with: iTermLineAttribute.doubleWidth))
        XCTAssertEqual(value.lineAttribute, .singleWidth)
        XCTAssertEqual(value.data(), original)
        XCTAssertEqual(wide.lineAttribute, .doubleWidth)
        XCTAssertEqual(wide.blockIDList, "row")
        XCTAssertEqual(wide.controlCodeNumber, 65)
        XCTAssertTrue(dualEqual(wide.dualModeForeground, value.dualModeForeground))
        let onlyWidth = try XCTUnwrap(iTermExternalAttribute(lineAttribute: .doubleWidth))
        XCTAssertNil(onlyWidth.copy(with: iTermLineAttribute.singleWidth))
        XCTAssertEqual(onlyWidth.lineAttribute, .doubleWidth)
    }

    func testBoundedWritesMatchPerCellValuesAcrossEveryOverlap() throws {
        let first = try XCTUnwrap(makeAttribute(blockIDList: "A"))
        let other = try XCTUnwrap(makeAttribute(blockIDList: "B"))
        let replacements: [iTermExternalAttribute?] = [nil, first, other]
        for start in 0...8 {
            for end in start...8 {
                for replacement in replacements {
                    let index = iTermExternalAttributeIndex()
                    index.setAttributes(first, at: 2, count: 4)
                    index.setAttributes(replacement, at: Int32(start), count: Int32(end - start))
                    for x in 0..<8 {
                        let original = (2..<6).contains(x) ? first : nil
                        let expected = (start..<end).contains(x) ? replacement : original
                        XCTAssertTrue(index.attribute(at: Int32(x)) === expected)
                    }
                    let roundTrip = try XCTUnwrap(iTermExternalAttributeIndex.fromData(index.data()))
                    XCTAssertTrue(iTermExternalAttributeIndex.externalAttributeIndex(index, isEqualToIndex: roundTrip))
                }
            }
        }
    }

    // MARK: - TLV round-trip

    func testControlCodeAloneSurvivesBothArchiveFormats() throws {
        for code in [0, 7, 27, 127, 255] {
            let value = try XCTUnwrap(makeAttribute(controlCode: NSNumber(value: code)))
            let raw = try XCTUnwrap(iTermExternalAttribute.fromData(value.data()))
            XCTAssertEqual(raw.controlCodeNumber?.intValue, code)
            let legacy = try XCTUnwrap(iTermExternalAttribute(dictionary: raw.dictionaryValue))
            XCTAssertEqual(legacy.controlCodeNumber?.intValue, code)
            XCTAssertEqual(legacy.data(), value.data())
        }
    }

    func testDarkVariantChangesPreventMergingDistinctAttributes() throws {
        var color = VT100TerminalColorValue(red: 40, green: 23, blue: 4, mode: ColorMode24bit,
                                            hasDarkVariant: true, redDark: 1, greenDark: 2, blueDark: 3)
        let first = try XCTUnwrap(makeAttribute(hasUC: true, uc: color))
        color.blueDark = 4
        let second = try XCTUnwrap(makeAttribute(hasUC: true, uc: color))
        XCTAssertNotEqual(first.underlineColor, second.underlineColor)
        XCTAssertNotEqual(first, second)
        let line = iTermExternalAttributeIndex()
        line.setAttributes(first, at: 2, count: 2)
        line.setAttributes(second, at: 4, count: 2)
        let result = try XCTUnwrap(iTermExternalAttributeIndex.fromData(line.data()))
        XCTAssertEqual(result.attribute(at: 3)?.underlineColor.blueDark, 3)
        XCTAssertEqual(result.attribute(at: 4)?.underlineColor.blueDark, 4)
    }

    func testEveryCombinationOfArchivedAttributeFields() throws {
        let link = iTermURL(url: try XCTUnwrap(URL(string: "https://example.org/path")), identifier: "id", target: "t")
        let uc = VT100TerminalColorValue(red: 3, green: 5, blue: 10, mode: ColorMode24bit,
                                         hasDarkVariant: true, redDark: 12, greenDark: 15, blueDark: 21)
        for mask in 1..<128 {
            let base = makeAttribute(hasUC: mask & 1 != 0, uc: uc,
                                     url: mask & 2 != 0 ? link : nil,
                                     blockIDList: mask & 4 != 0 ? "α,β" : nil,
                                     controlCode: mask & 8 != 0 ? 27 : nil,
                                     dualFg: mask & 16 != 0 ? makeDualIndexed(4, 11) : iTermDualModeColor(),
                                     dualBg: mask & 32 != 0 ? makeDualRGB(1, 3, 5, 7, 9, 11) : iTermDualModeColor())
            let value = try XCTUnwrap(mask & 64 == 0 ? base : (base ?? iTermExternalAttribute()).copy(with: .doubleWidth))
            let binary = try XCTUnwrap(iTermExternalAttribute.fromData(value.data()))
            let legacy = try XCTUnwrap(iTermExternalAttribute(dictionary: value.dictionaryValue))
            for restored in [binary, legacy] {
                XCTAssertEqual(value, restored, "fields \(mask)")
                XCTAssertEqual(value.hash, restored.hash, "fields \(mask)")
                XCTAssertEqual(value.data(), restored.data(), "fields \(mask)")
            }
        }
    }

    func testEarlyWritersMayOmitEntireFieldsButNotTruncateThem() throws {
        let encoder = iTermTLVEncoder()
        encoder.encode(true)
        encoder.encode(Int32(1))
        encoder.encode(Int32(2))
        encoder.encode(Int32(3))
        encoder.encode(Int32(ColorMode24bit.rawValue))
        func checkBoundary(file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertNotNil(iTermExternalAttribute.fromData(encoder.data), file: file, line: line)
            XCTAssertNil(iTermExternalAttribute.fromData(encoder.data.dropLast()), file: file, line: line)
        }
        checkBoundary()
        encoder.encodeUnsignedInt(UInt32.max)
        checkBoundary()
        encoder.encodeData(Data("build".utf8))
        checkBoundary()
        encoder.encode(Int32(0x1b))
        checkBoundary()
        encoder.encodeData(Data())
        checkBoundary()
        encoder.encode(iTermLineAttribute.doubleWidth.rawValue)
        checkBoundary()
        encoder.encode(true)
        XCTAssertNil(iTermExternalAttribute.fromData(encoder.data))
        XCTAssertNil(iTermExternalAttribute(dictionary: ["uc": [1, "bad", 3, 4] as [Any]]))
    }

    func testTLVRoundTripDefaultIsNil() {
        XCTAssertNil(makeAttribute())
    }

    func testTLVRoundTripUnderlineColorOnly() {
        let uc = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        guard let ea = makeAttribute(hasUC: true, uc: uc) else {
            XCTFail("expected non-nil attribute"); return
        }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else {
            XCTFail("expected decode to succeed"); return
        }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertEqual(decoded.underlineColor.green, 22)
        XCTAssertEqual(decoded.underlineColor.blue, 33)
        XCTAssertEqual(decoded.underlineColor.mode, ColorMode24bit)
        XCTAssertFalse(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertFalse(decoded.dualModeForeground.valid.boolValue)
        XCTAssertFalse(decoded.dualModeBackground.valid.boolValue)
    }

    func testTLVRoundTripDualModeUnderlineRGB() {
        let uc = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                         hasDarkVariant: true, redDark: 44, greenDark: 55, blueDark: 66)
        guard let ea = makeAttribute(hasUC: true, uc: uc) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else { XCTFail(); return }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertEqual(decoded.underlineColor.green, 22)
        XCTAssertEqual(decoded.underlineColor.blue, 33)
        XCTAssertEqual(decoded.underlineColor.mode, ColorMode24bit)
        XCTAssertTrue(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(decoded.underlineColor.redDark, 44)
        XCTAssertEqual(decoded.underlineColor.greenDark, 55)
        XCTAssertEqual(decoded.underlineColor.blueDark, 66)
    }

    func testTLVRoundTripDualModeUnderlineIndexed() {
        let uc = VT100TerminalColorValue(red: 208, green: 0, blue: 0, mode: ColorModeNormal,
                                         hasDarkVariant: true, redDark: 120, greenDark: 0, blueDark: 0)
        guard let ea = makeAttribute(hasUC: true, uc: uc) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else { XCTFail(); return }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 208)
        XCTAssertEqual(decoded.underlineColor.mode, ColorModeNormal)
        XCTAssertTrue(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(decoded.underlineColor.redDark, 120)
    }

    // Dual-mode underline must round-trip cleanly even when fg/bg dual mode
    // is also set — the v5 trailer comes after v4, so if v4 elision is wrong
    // the underline dark variant gets misread.
    func testTLVRoundTripDualUnderlineWithDualFgBg() {
        let uc = VT100TerminalColorValue(red: 1, green: 2, blue: 3, mode: ColorMode24bit,
                                         hasDarkVariant: true, redDark: 4, greenDark: 5, blueDark: 6)
        let fg = makeDualRGB(10, 20, 30, 40, 50, 60)
        let bg = makeDualIndexed(70, 80)
        guard let ea = makeAttribute(hasUC: true, uc: uc, dualFg: fg, dualBg: bg) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else { XCTFail(); return }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertTrue(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(decoded.underlineColor.redDark, 4)
        XCTAssertEqual(decoded.underlineColor.greenDark, 5)
        XCTAssertEqual(decoded.underlineColor.blueDark, 6)
        XCTAssertTrue(dualEqual(decoded.dualModeForeground, fg))
        XCTAssertTrue(dualEqual(decoded.dualModeBackground, bg))
    }

    func testTLVRoundTripDualModeFgRGBOnly() {
        let fg = makeDualRGB(1, 2, 3, 4, 5, 6)
        guard let ea = makeAttribute(dualFg: fg) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else { XCTFail(); return }
        XCTAssertFalse(decoded.hasUnderlineColor)
        XCTAssertTrue(dualEqual(decoded.dualModeForeground, fg))
        XCTAssertFalse(decoded.dualModeBackground.valid.boolValue)
    }

    func testTLVRoundTripDualModeFgIndexedOnly() {
        let fg = makeDualIndexed(208, 120)
        guard let ea = makeAttribute(dualFg: fg) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else { XCTFail(); return }
        XCTAssertTrue(dualEqual(decoded.dualModeForeground, fg))
        XCTAssertEqual(decoded.dualModeForeground.light.mode, ColorModeNormal)
        XCTAssertEqual(decoded.dualModeForeground.dark.mode, ColorModeNormal)
    }

    func testTLVRoundTripDualModeBgOnly() {
        let bg = makeDualRGB(10, 20, 30, 40, 50, 60)
        guard let ea = makeAttribute(dualBg: bg) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else { XCTFail(); return }
        XCTAssertFalse(decoded.dualModeForeground.valid.boolValue)
        XCTAssertTrue(dualEqual(decoded.dualModeBackground, bg))
    }

    func testTLVRoundTripAllFields() {
        let uc = VT100TerminalColorValue(red: 9, green: 8, blue: 7, mode: ColorMode24bit,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        let fg = makeDualRGB(1, 2, 3, 4, 5, 6)
        let bg = makeDualIndexed(13, 14)
        guard let ea = makeAttribute(hasUC: true, uc: uc, blockIDList: "id1,id2",
                                     controlCode: 0x42, dualFg: fg, dualBg: bg) else {
            XCTFail(); return
        }
        guard let decoded = iTermExternalAttribute.fromData(ea.data()) else { XCTFail(); return }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 9)
        XCTAssertEqual(decoded.underlineColor.green, 8)
        XCTAssertEqual(decoded.underlineColor.blue, 7)
        XCTAssertEqual(decoded.blockIDList, "id1,id2")
        XCTAssertEqual(decoded.controlCodeNumber, 0x42)
        XCTAssertTrue(dualEqual(decoded.dualModeForeground, fg))
        XCTAssertTrue(dualEqual(decoded.dualModeBackground, bg))
    }

    // MARK: - TLV tail elision

    // Adding dual-mode trailing bytes only happens when the data is non-default.
    // Verify the without-dual form encodes to a strictly shorter blob.
    func testTLVTailElidedWhenNoDualMode() {
        let uc = VT100TerminalColorValue(red: 1, green: 0, blue: 0, mode: ColorMode24bit,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        let withoutDual = makeAttribute(hasUC: true, uc: uc)!
        let withDual = makeAttribute(hasUC: true, uc: uc, dualFg: makeDualRGB(1,2,3,4,5,6))!
        XCTAssertLessThan(withoutDual.data().count, withDual.data().count)
    }

    // Underline color without a dark variant must be byte-identical to what
    // pre-dual-underline iTerm2 wrote. This pins the "rarely used, no bloat"
    // invariant — a regression here would expand every saved scrollback EA.
    func testTLVUnderlineWithoutDarkVariantIsByteIdenticalToLegacyForm() {
        let uc = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                         hasDarkVariant: false, redDark: 0, greenDark: 0, blueDark: 0)
        guard let ea = makeAttribute(hasUC: true, uc: uc) else { XCTFail(); return }
        let actual = ea.data()

        // Hand-encode what pre-dual-underline iTerm2 would have written for
        // the same EA: the v1 underline block, then the deprecated urlCode
        // and v3 placeholders, with no v4 / v5 trailers.
        let expected = iTermTLVEncoder()
        expected.encode(true)                              // hasUnderlineColor
        expected.encode(Int32(11))
        expected.encode(Int32(22))
        expected.encode(Int32(33))
        expected.encode(Int32(ColorMode24bit.rawValue))
        expected.encodeUnsignedInt(UInt32.max)             // deprecated urlCode
        expected.encodeData(Data())                        // blockIDList
        expected.encode(Int32(-1))                         // controlCode

        XCTAssertEqual(actual, expected.data)
    }

    // MARK: - TLV backward compat

    // A blob produced by the pre-dual-mode encoder must still decode correctly.
    // This guards against a future change breaking saved scrollback.
    func testTLVDecodesPreDualModeBlob() {
        let encoder = iTermTLVEncoder()
        encoder.encode(true)                              // hasUnderlineColor
        encoder.encode(Int32(11))                         // red
        encoder.encode(Int32(22))                         // green
        encoder.encode(Int32(33))                         // blue
        encoder.encode(Int32(ColorMode24bit.rawValue))    // mode
        encoder.encodeUnsignedInt(UInt32.max)             // deprecated urlCode
        encoder.encodeData("block-1".data(using: .utf8)!)
        encoder.encode(Int32(0x07))                       // controlCode

        guard let decoded = iTermExternalAttribute.fromData(encoder.data) else {
            XCTFail("expected pre-dual-mode blob to decode"); return
        }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertEqual(decoded.underlineColor.green, 22)
        XCTAssertEqual(decoded.underlineColor.blue, 33)
        XCTAssertEqual(decoded.blockIDList, "block-1")
        XCTAssertEqual(decoded.controlCodeNumber, 7)
        XCTAssertFalse(decoded.dualModeForeground.valid.boolValue)
        XCTAssertFalse(decoded.dualModeBackground.valid.boolValue)
    }

    // The minimal pre-dual-mode shape (everything default) decodes to nil.
    func testTLVDecodesPreDualModeMinimalReturnsNil() {
        let encoder = iTermTLVEncoder()
        encoder.encode(false)
        encoder.encodeUnsignedInt(UInt32.max)
        encoder.encodeData(Data())
        encoder.encode(Int32(-1))
        XCTAssertNil(iTermExternalAttribute.fromData(encoder.data))
    }

    // A blob produced by the post-dual-fg/bg encoder but BEFORE we added
    // dual-mode underline support must still decode without claiming a dark
    // variant. The v5 trailer is append-at-end and missing trailing bytes
    // mean "no dual underline".
    func testTLVDecodesPreDualUnderlineBlob() {
        // Mirror the pre-dual-underline encoder: hasUnderlineColor=YES, the 4
        // underline ints, deprecated urlCode, blockData, controlCode, lineAttr,
        // and a v4 dual-fg block. Stop there — no v5 trailer.
        let encoder = iTermTLVEncoder()
        encoder.encode(true)                              // hasUnderlineColor
        encoder.encode(Int32(11))                         // red
        encoder.encode(Int32(22))                         // green
        encoder.encode(Int32(33))                         // blue
        encoder.encode(Int32(ColorMode24bit.rawValue))    // mode
        encoder.encodeUnsignedInt(UInt32.max)             // deprecated urlCode
        encoder.encodeData(Data())                        // blockIDList
        encoder.encode(Int32(-1))                         // controlCode
        encoder.encodeData(Data())                        // url
        encoder.encode(Int32(0))                          // lineAttribute
        encoder.encode(true)                              // hasDualFg
        // dual fg light + dark (8 ints)
        encoder.encode(Int32(1)); encoder.encode(Int32(2)); encoder.encode(Int32(3)); encoder.encode(Int32(ColorMode24bit.rawValue))
        encoder.encode(Int32(4)); encoder.encode(Int32(5)); encoder.encode(Int32(6)); encoder.encode(Int32(ColorMode24bit.rawValue))
        encoder.encode(false)                             // hasDualBg
        // No v5 trailer.

        guard let decoded = iTermExternalAttribute.fromData(encoder.data) else {
            XCTFail("expected pre-v5 blob to decode"); return
        }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertFalse(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertTrue(decoded.dualModeForeground.valid.boolValue)
        XCTAssertFalse(decoded.dualModeBackground.valid.boolValue)
    }

    // MARK: - Dictionary form

    func testDictionaryRoundTripDualModeFg() {
        let fg = makeDualRGB(7, 8, 9, 70, 80, 90)
        guard let ea = makeAttribute(dualFg: fg) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute(dictionary: ea.dictionaryValue) else {
            XCTFail(); return
        }
        XCTAssertTrue(dualEqual(decoded.dualModeForeground, fg))
        XCTAssertFalse(decoded.dualModeBackground.valid.boolValue)
    }

    func testDictionaryRoundTripDualModeUnderlineRGB() {
        let uc = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                         hasDarkVariant: true, redDark: 44, greenDark: 55, blueDark: 66)
        guard let ea = makeAttribute(hasUC: true, uc: uc) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute(dictionary: ea.dictionaryValue) else {
            XCTFail(); return
        }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertTrue(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(decoded.underlineColor.redDark, 44)
        XCTAssertEqual(decoded.underlineColor.greenDark, 55)
        XCTAssertEqual(decoded.underlineColor.blueDark, 66)
    }

    func testDictionaryRoundTripDualModeUnderlineIndexed() {
        let uc = VT100TerminalColorValue(red: 208, green: 0, blue: 0, mode: ColorModeNormal,
                                         hasDarkVariant: true, redDark: 120, greenDark: 0, blueDark: 0)
        guard let ea = makeAttribute(hasUC: true, uc: uc) else { XCTFail(); return }
        guard let decoded = iTermExternalAttribute(dictionary: ea.dictionaryValue) else {
            XCTFail(); return
        }
        XCTAssertTrue(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(decoded.underlineColor.red, 208)
        XCTAssertEqual(decoded.underlineColor.redDark, 120)
        XCTAssertEqual(decoded.underlineColor.mode, ColorModeNormal)
    }

    // A pre-dual-mode dict (no "dmf"/"dmb" keys) decodes correctly.
    func testDictionaryDecodesPreDualMode() {
        let dict: [String: Any] = [
            "uc": [Int(ColorMode24bit.rawValue), 11, 22, 33],
            "b": "block-2",
            "cc": 5,
        ]
        guard let decoded = iTermExternalAttribute(dictionary: dict) else {
            XCTFail("expected pre-dual-mode dict to decode"); return
        }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertFalse(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(decoded.blockIDList, "block-2")
        XCTAssertEqual(decoded.controlCodeNumber, 5)
        XCTAssertFalse(decoded.dualModeForeground.valid.boolValue)
        XCTAssertFalse(decoded.dualModeBackground.valid.boolValue)
    }

    // Old-form 4-element underline arrays must continue to decode without
    // claiming a dark variant, alongside the new 7-element form.
    func testDictionaryDecodesPreDualUnderlineArray() {
        let dict: [String: Any] = [
            "uc": [Int(ColorMode24bit.rawValue), 11, 22, 33],  // 4-element legacy form
        ]
        guard let decoded = iTermExternalAttribute(dictionary: dict) else {
            XCTFail("expected legacy underline dict to decode"); return
        }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertEqual(decoded.underlineColor.green, 22)
        XCTAssertEqual(decoded.underlineColor.blue, 33)
        XCTAssertFalse(decoded.underlineColor.hasDarkVariant.boolValue)
    }

    // A new EA constructed with a dark-variant underline color, then
    // round-tripped through a 4-element legacy dict, must come back
    // single-color — the legacy decoder path must NOT preserve stale dark
    // variant state. Pins the defensive clear in iTermDecodeColorValueArray.
    func testDictionaryLegacyArrayClearsDarkVariantState() {
        let withDark = VT100TerminalColorValue(red: 11, green: 22, blue: 33, mode: ColorMode24bit,
                                               hasDarkVariant: true, redDark: 44, greenDark: 55, blueDark: 66)
        guard let ea = makeAttribute(hasUC: true, uc: withDark) else { XCTFail(); return }
        // Build a dict that uses the legacy 4-element form (simulating data
        // from a version of iTerm2 without dual underline).
        var dict = ea.dictionaryValue
        dict["uc"] = [Int(ColorMode24bit.rawValue), 11, 22, 33]
        guard let decoded = iTermExternalAttribute(dictionary: dict) else {
            XCTFail(); return
        }
        XCTAssertTrue(decoded.hasUnderlineColor)
        XCTAssertEqual(decoded.underlineColor.red, 11)
        XCTAssertFalse(decoded.underlineColor.hasDarkVariant.boolValue)
        XCTAssertEqual(decoded.underlineColor.redDark, 0)
        XCTAssertEqual(decoded.underlineColor.greenDark, 0)
        XCTAssertEqual(decoded.underlineColor.blueDark, 0)
    }

    func testDictionaryEmptyReturnsNil() {
        XCTAssertNil(iTermExternalAttribute(dictionary: [:]))
    }

    func testLegacyBinaryLayoutAndUnalignedFields() {
        let encoder = iTermTLVEncoder()
        encoder.encode(true)
        encoder.encode(Int32(-2))
        encoder.encodeUnsignedInt(0x01020304)
        encoder.encode(1.0)
        encoder.encode(NSRange(location: 5, length: 6))
        encoder.encodeData(Data([7, 8]))
        let bytes = Data([1, 254, 255, 255, 255, 4, 3, 2, 1,
                          0, 0, 0, 0, 0, 0, 240, 63,
                          5, 0, 0, 0, 0, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0,
                          2, 0, 0, 0, 7, 8])
        XCTAssertEqual(encoder.data, bytes)
        let decoder = iTermTLVDecoder(data: (Data([0]) + bytes).dropFirst())
        var flag = ObjCBool(false)
        var signed: Int32 = 0
        var unsigned: UInt32 = 0
        var double = 0.0
        var range = NSRange()
        XCTAssertTrue(decoder.decodeBool(&flag))
        XCTAssertTrue(flag.boolValue)
        XCTAssertTrue(decoder.decodeInt(&signed))
        XCTAssertEqual(signed, -2)
        XCTAssertTrue(decoder.decodeUnsignedInt(&unsigned))
        XCTAssertEqual(unsigned, 0x01020304)
        XCTAssertTrue(decoder.decodeDouble(&double))
        XCTAssertEqual(double, 1)
        XCTAssertTrue(decoder.decodeRange(&range))
        XCTAssertEqual(range, NSRange(location: 5, length: 6))
        XCTAssertEqual(decoder.decodeData(), Data([7, 8]))
        XCTAssertTrue(decoder.finished)
        XCTAssertFalse(decoder.decodeInt(&signed))
        XCTAssertEqual(signed, -2)
    }

    func testInvalidLengthsAndLegacyMetadataWithoutTrailers() {
        for bytes in [Data([1]), Data([255, 255, 255, 255]), Data([255, 255, 255, 127]), Data([2, 0, 0, 0, 1])] {
            XCTAssertNil(iTermTLVDecoder(data: bytes).decodeData())
        }
        let encoder = iTermTLVEncoder()
        encoder.encode(12.5)
        encoder.encodeData(Data())
        XCTAssertNotNil(iTermMetadataArrayFromData(encoder.data))
        let metadata = iTermMetadataDecodedFromData(encoder.data)
        defer { iTermMetadataRelease(metadata) }
        XCTAssertEqual(metadata.timestamp, 12.5)
        XCTAssertNil(iTermMetadataArrayFromData(encoder.data.dropLast()))
    }
}
