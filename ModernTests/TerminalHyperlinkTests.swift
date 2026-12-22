import XCTest
@testable import iTerm2SharedARC

final class TerminalHyperlinkTests: XCTestCase {
    private func link(_ address: String, id: String? = "run", target: String? = "_blank") throws -> iTermURL {
        iTermURL(url: try XCTUnwrap(URL(string: address)), identifier: id, target: target)
    }

    private func attribute(_ link: iTermURL) throws -> iTermExternalAttribute {
        try XCTUnwrap(iTermExternalAttribute(havingUnderlineColor: false, underlineColor: VT100TerminalColorValue(),
                                             url: link, blockIDList: nil, controlCode: nil,
                                             dualModeForeground: iTermDualModeColor(), dualModeBackground: iTermDualModeColor()))
    }

    func testInterleavedLinkObjectsCompareByAllFieldsAndSurviveReflow() throws {
        let file = "https://example.org/src?file=main.swift#L10"
        let first = try link(file)
        let other = try link("https://example.org/build")
        let same = try link(file)
        let differentID = try link(file, id: "new")
        let differentTarget = try link(file, target: "window")
        XCTAssertEqual(first, same)
        XCTAssertEqual(first.hash, same.hash)
        XCTAssertNotEqual(first, differentID)
        XCTAssertNotEqual(first, differentTarget)
        let index = iTermExternalAttributeIndex()
        for (column, value) in [first, same, other, differentID, differentTarget].enumerated() {
            index.setAttributes(try attribute(value), at: Int32(column * 6), count: 6)
        }
        let restored = try XCTUnwrap(iTermExternalAttributeIndex.fromData(index.data()))
        let legacy = try XCTUnwrap(iTermExternalAttributeIndex(dictionary: index.dictionaryValue))
        for row in [restored, legacy] {
            XCTAssertTrue(iTermExternalAttributeIndex.externalAttributeIndex(index, isEqualToIndex: row))
            XCTAssertEqual(row.data(), index.data())
            let slice = row.subAttributes(in: NSRange(location: 10, length: 19))
            XCTAssertEqual(slice.attribute(at: 1)?.url, first)
            XCTAssertEqual(slice.attribute(at: 2)?.url, other)
            XCTAssertEqual(slice.attribute(at: 8)?.url, differentID)
            XCTAssertEqual(slice.attribute(at: 14)?.url, differentTarget)
            XCTAssertNil(slice.attribute(at: 19))
        }
    }

    func testNativeLinkEncodingAllowsMissingOptionalFields() throws {
        let address = "file:///tmp/Example%20File.swift"
        let value = try link(address, id: nil, target: nil)
        let bytes = iTermTLVEncoder()
        bytes.encodeData(Data(address.utf8))
        let old = try XCTUnwrap(iTermURL(data: bytes.data, code: 0))
        XCTAssertEqual(old, value)
        bytes.encodeData(Data())
        bytes.encodeData(Data())
        XCTAssertEqual(value.data, bytes.data)
        XCTAssertEqual(iTermURL(data: bytes.data, code: 0), value)
        XCTAssertNil(iTermURL(data: nil, code: 0))
        XCTAssertNil(iTermURL(data: Data([1, 0, 0]), code: 0))
    }

    func testConcurrentLinkCreationAndDecodeDoNotShareMutableState() {
        DispatchQueue.concurrentPerform(iterations: 256) { i in
            let address = "https://example.org/build/\(i % 9)"
            let identifier = "id-\(i)"
            let target = "target-\(i % 3)"
            do {
                let url = try self.link(address, id: identifier, target: target)
                let value = try self.attribute(url)
                let restored = try XCTUnwrap(iTermExternalAttribute.fromData(value.data()))
                XCTAssertEqual(restored.url?.url.absoluteString, address)
                XCTAssertEqual(restored.url?.identifier, identifier)
                XCTAssertEqual(restored.url?.target, target)
                XCTAssertEqual(restored, value)
            } catch {
                XCTFail("Link \(i) failed to round trip: \(error)")
            }
        }
    }
}
