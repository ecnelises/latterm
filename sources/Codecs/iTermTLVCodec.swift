import Foundation

// Saved scrollback and DVR metadata use native-width NSRange, 32-bit lengths,
// and single-byte flags. Keep the original Objective-C wire format.
@objc(iTermTLVEncoder)
final class iTermTLVEncoder: NSObject {
    @objc private(set) var data = Data()

    private func append<T: BitwiseCopyable>(_ value: T) {
        withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }

    @objc(encodeInt:) func encode(_ value: Int32) { append(value) }
    @objc func encodeUnsignedInt(_ value: UInt32) { append(value) }
    @objc(encodeRange:) func encode(_ range: NSRange) { append(range) }
    @objc(encodeBool:) func encode(_ value: Bool) { append(UInt8(value ? 1 : 0)) }
    @objc(encodeDouble:) func encode(_ value: Double) { append(value) }

    @objc func encodeData(_ bytes: Data) {
        guard let length = Int32(exactly: bytes.count) else {
            it_fatalError("TLV payload exceeds the signed 32-bit length field")
        }
        append(length)
        data.append(bytes)
    }
}

@objc(iTermTLVDecoder)
final class iTermTLVDecoder: NSObject {
    @objc let data: Data
    private var offset: Data.Index

    @objc(initWithData:)
    init(data: Data?) {
        let data = data ?? Data()
        self.data = data
        offset = data.startIndex
    }

    @objc var finished: Bool { offset == data.endIndex }

    private func read<T: BitwiseCopyable>(_ result: UnsafeMutablePointer<T>) -> Bool {
        let width = MemoryLayout<T>.size
        guard width <= data.endIndex - offset else { return false }
        result.pointee = data.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: offset - data.startIndex, as: T.self)
        }
        offset += width
        return true
    }

    @objc func decodeInt(_ value: UnsafeMutablePointer<Int32>) -> Bool { read(value) }
    @objc func decodeUnsignedInt(_ value: UnsafeMutablePointer<UInt32>) -> Bool { read(value) }
    @objc func decodeRange(_ range: UnsafeMutablePointer<NSRange>) -> Bool { read(range) }
    @objc func decodeDouble(_ value: UnsafeMutablePointer<Double>) -> Bool { read(value) }

    @objc func decodeBool(_ value: UnsafeMutablePointer<ObjCBool>) -> Bool {
        var byte: UInt8 = 0
        guard read(&byte) else { return false }
        value.pointee = ObjCBool(byte != 0)
        return true
    }

    @objc func decodeData() -> Data? {
        var length: Int32 = 0
        guard read(&length), length >= 0, length <= data.endIndex - offset else { return nil }
        let start = offset
        offset += Int(length)
        return data.subdata(in: start..<offset)
    }
}
