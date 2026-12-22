import XCTest
@testable import iTerm2SharedARC

final class EfficientCodecTests: XCTestCase {
    private enum Tag: Int32, TLVTag {
        case title = 1
        case count = 2
    }

    func testUnknownTagConsumesItsWholePayloadBeforeReadingTheNextField() throws {
        var output = EfficientEncoder()
        output.putScalar(Int32(99))
        output.putData(Data([1, 0, 0, 0, 0xff, 0xff, 0xff]))
        output.putScalar(Tag.count.rawValue)
        output.putData(Data([7]))
        var fields = EfficientTLVDecoder<Tag>(output.data)
        var field = try XCTUnwrap(fields.next())
        XCTAssertEqual(field.tag, .count)
        let value: UInt8 = try field.decoder.getScalar()
        XCTAssertEqual(value, 7)
        XCTAssertNil(try fields.next())
    }

    func testRejectsInvalidLengthsWithoutConsumingFollowingBytes() {
        for length: Int32 in [-1, .min, 2, .max] {
            var bytes = EfficientEncoder()
            bytes.putScalar(length)
            bytes.putScalar(UInt8(65))
            var input = EfficientDecoder(bytes.data)
            XCTAssertThrowsError(try input.getData())
            XCTAssertEqual(input.bytesRemaining, 1)
        }
    }

    func testSlicesWithUnalignedScalarsAndNestedRecords() throws {
        var bytes = EfficientEncoder()
        bytes.putScalar(UInt8(0))
        bytes.putScalar(UInt16(513))
        bytes.putData(Data([3, 2, 1]))
        bytes.putData(Data())
        var input = EfficientDecoder(bytes.data.dropFirst())
        let value: UInt16 = try input.getScalar()
        XCTAssertEqual(value, 513)
        XCTAssertEqual(try input.getData(), Data([3, 2, 1]))
        XCTAssertEqual(try input.getData(), Data())
        XCTAssertTrue(input.finished)
        XCTAssertThrowsError(try input.getScalar() as Int32)
    }
}
