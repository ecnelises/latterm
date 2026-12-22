//
//  EfficientCodec.swift
//  iTerm2
//
//  Created by George Nachman on 5/3/25.
//

import Foundation

struct EfficientDecoderError: LocalizedError {
    let errorDescription: String?

    init(_ reason: String = "An error occurred while decoding an object") {
        errorDescription = reason
    }
}

// These are the plain, native-layout scalars in the historical codec.
// screen_char_t is a C struct with bit fields, imported without a
// BitwiseCopyable conformance.
protocol EfficientScalar {}
extension Int: EfficientScalar {}
extension Int32: EfficientScalar {}
extension UInt8: EfficientScalar {}
extension UInt16: EfficientScalar {}
extension screen_char_t: EfficientScalar {}

struct EfficientDecoder {
    private let data: Data
    private var offset = 0

    var bytesRemaining: Int { data.count - offset }
    var finished: Bool { bytesRemaining == 0 }

    init(_ data: Data) {
        self.data = data
    }

    mutating func getScalar<T: EfficientScalar>() throws -> T {
        let size = MemoryLayout<T>.size
        guard size <= bytesRemaining else { throw EfficientDecoderError() }
        defer { offset += size }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
    }

    mutating func getBytes(count: Int) throws -> Data {
        guard count >= 0, count <= bytesRemaining else { throw EfficientDecoderError() }
        let start = data.startIndex + offset
        offset += count
        return data.subdata(in: start..<(start + count))
    }

    mutating func getData() throws -> Data {
        let length: Int32 = try getScalar()
        return try getBytes(count: Int(length))
    }

    mutating func getRawBytes() throws -> Data {
        guard !finished else { throw EfficientDecoderError() }
        return try getBytes(count: bytesRemaining)
    }
}

struct EfficientEncoder {
    private(set) var data = Data()

    mutating func putScalar<T: EfficientScalar>(_ value: T) {
        withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }

    mutating func putData(_ data: Data) {
        putScalar(Int32(data.count))
        self.data.append(data)
    }

    mutating func putRawBytes(_ data: Data) {
        self.data.append(data)
    }
}

protocol EfficientEncodable {
    func encodeEfficiently(encoder: inout EfficientEncoder)
}

protocol TLVTag: RawRepresentable, Hashable where RawValue == Int32 {}

struct EfficientTLVEncoder<Tag: TLVTag> {
    private var encoder = EfficientEncoder()

    mutating func put<T>(tag: Tag, value: T) where T: EfficientEncodable {
        var temp = EfficientEncoder()
        value.encodeEfficiently(encoder: &temp)
        let data = temp.data

        encoder.putScalar(tag.rawValue)
        encoder.putData(data)
    }

    var data: Data {
        encoder.data
    }
}

struct EfficientTLVDecoder<Tag: TLVTag> {
    private var decoder: EfficientDecoder

    init(_ data: Data) {
        decoder = EfficientDecoder(data)
    }

    struct EncodedBlob {
        var tag: Tag
        var decoder: EfficientDecoder
    }

    mutating func next() throws -> EncodedBlob? {
        while !decoder.finished {
            let rawTag: Int32 = try decoder.getScalar()
            let data = try decoder.getData()
            guard let tag = Tag(rawValue: rawTag) else { continue }
            return EncodedBlob(tag: tag, decoder: EfficientDecoder(data))
        }
        return nil
    }

    mutating func decodeAll(required: Set<Tag>) throws -> [Tag: EfficientDecoder] {
        var missing = required
        var result = [Tag: EfficientDecoder]()
        while let blob = try next() {
            result[blob.tag] = blob.decoder
            missing.remove(blob.tag)
        }
        if !missing.isEmpty {
            throw EfficientDecoderError("Missing keys \(Array(missing).map { "\($0)" }.joined(separator: ", "))")
        }
        return result
    }
}

extension Bool: EfficientEncodable {
    func encodeEfficiently(encoder: inout EfficientEncoder) {
        encoder.putScalar(self ? UInt8(1) : UInt8(0))
    }
}

extension Int: EfficientEncodable {
    func encodeEfficiently(encoder: inout EfficientEncoder) {
        encoder.putScalar(self)
    }
}

extension Int32: EfficientEncodable {
    func encodeEfficiently(encoder: inout EfficientEncoder) {
        encoder.putScalar(self)
    }
}

extension UInt16: EfficientEncodable {
    func encodeEfficiently(encoder: inout EfficientEncoder) {
        encoder.putScalar(self)
    }
}

extension Array: EfficientEncodable where Element: EfficientEncodable {
    func encodeEfficiently(encoder: inout EfficientEncoder) {
        for element in self {
            var temp = EfficientEncoder()
            element.encodeEfficiently(encoder: &temp)
            encoder.putData(temp.data)
        }
    }
}

extension Array: EfficientDecodable where Element: EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> Array<Element> {
        var result = [Element]()
        while !decoder.finished {
            let data = try decoder.getData()
            var temp = EfficientDecoder(data)
            result.append(try Element.create(efficientDecoder: &temp))
        }
        return result
    }
}

extension Data: EfficientEncodable {
    func encodeEfficiently(encoder: inout EfficientEncoder) {
        encoder.putRawBytes(self)
    }
}

extension Data: EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> Data {
        return try decoder.getRawBytes()
    }
}


protocol EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> Self
}

extension Bool: EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> Bool {
        let byte: UInt8 = try decoder.getScalar()
        return byte != 0
    }
}

extension Int: EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> Int {
        return try decoder.getScalar()
    }
}

extension Int32: EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> Int32 {
        return try decoder.getScalar()
    }
}

extension UInt16: EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> UInt16 {
        return try decoder.getScalar()
    }
}

extension EfficientEncoder {
    func tlvEncoder<Tag: TLVTag>() -> EfficientTLVEncoder<Tag> {
        return EfficientTLVEncoder<Tag>()
    }
}

extension EfficientDecoder {
    mutating func tlvDecoder<Tag: TLVTag>() -> EfficientTLVDecoder<Tag> {
        return EfficientTLVDecoder<Tag>(data)
    }
}

extension screen_char_t: EfficientDecodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> screen_char_t {
        return try decoder.getScalar()
    }
}


extension Dictionary: EfficientDecodable & EfficientEncodable
where Key: EfficientDecodable & EfficientEncodable, Value: EfficientDecodable & EfficientEncodable {
    static func create(efficientDecoder decoder: inout EfficientDecoder) throws -> Dictionary<Key, Value> {
        var result = [Key: Value]()
        while !decoder.finished {
            let keyData = try decoder.getData()
            let valueData = try decoder.getData()

            var keyDecoder = EfficientDecoder(keyData)
            let key = try Key.create(efficientDecoder: &keyDecoder)

            var valueDecoder = EfficientDecoder(valueData)
            let value = try Value.create(efficientDecoder: &valueDecoder)

            result[key] = value
        }
        return result

    }

    func encodeEfficiently(encoder: inout EfficientEncoder) {
        for (key, value) in self {
            var temp = EfficientEncoder()
            key.encodeEfficiently(encoder: &temp)
            encoder.putData(temp.data)

            temp = EfficientEncoder()
            value.encodeEfficiently(encoder: &temp)
            encoder.putData(temp.data)
        }
    }
}
