import Darwin
import Foundation

/// The helper is local to this Mac. Match its native-endian C fields,
/// including size_t lengths, with the original tag numbers from the header.
/// No C string or pointer escapes a launch, even on connection failure.
private struct RequestBuilder {
    private static let header = MemoryLayout<Int>.size
    private static let limit = Int(iTermMultiServerMaximumMessageSize) + header
    private var data = Data(count: header)

    init(_ type: iTermMultiServerRPCType) {
        integer(iTermMultiServerTagType, type.rawValue)
    }

    private mutating func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }

    mutating func integer<T: FixedWidthInteger>(_ tag: iTermMultiServerTagLaunch, _ value: T) {
        append(tag.rawValue)
        append(MemoryLayout<T>.size)
        append(value)
    }

    mutating func string(_ tag: iTermMultiServerTagLaunch, _ value: String) -> Bool {
        let bytes = value.utf8
        append(tag.rawValue)
        append(bytes.count)
        guard bytes.count <= Self.limit - data.count, !bytes.contains(0) else { return false }
        data.append(contentsOf: bytes)
        return true
    }

    mutating func strings(_ tag: iTermMultiServerTagLaunch, _ values: [String]) -> Bool {
        guard let count = Int32(exactly: values.count) else { return false }
        append(tag.rawValue)
        append(count)
        for value in values {
            guard string(tag, value) else { return false }
        }
        return true
    }

    mutating func finish() -> Data? {
        guard data.count <= Self.limit else { return nil }
        let length = data.count - Self.header
        withUnsafeBytes(of: length) { data.replaceSubrange(0..<Self.header, with: $0) }
        return data
    }
}

/// A launch crosses three serial queues. Carry just the immutable wire bytes
/// and the identity used to correlate replies. Only the callback has to stay
/// registered once those bytes have reached the control pipe.
@objc final class MultiServerLaunch: NSObject {
    @objc let launchID: UInt64
    @objc let data: Data

    @objc(initWithExecutable:arguments:environment:directory:ttyState:)
    init?(executable: String, arguments: [String], environment: [String],
          directory: String, ttyState: iTermTTYState) {
        guard !executable.isEmpty, !arguments.isEmpty else { return nil }
        let id = UInt64.random(in: 1...UInt64.max)
        var builder = RequestBuilder(iTermMultiServerRPCTypeLaunch)
        guard builder.string(iTermMultiServerTagLaunchRequestPath, executable),
              builder.strings(iTermMultiServerTagLaunchRequestArgv, arguments),
              builder.strings(iTermMultiServerTagLaunchRequestEnvironment, environment) else { return nil }
        let size = ttyState.win
        builder.integer(iTermMultiServerTagLaunchRequestColumns, Int32(size.ws_col))
        builder.integer(iTermMultiServerTagLaunchRequestRows, Int32(size.ws_row))
        builder.integer(iTermMultiServerTagLaunchRequestPixelWidth, Int32(size.ws_xpixel))
        builder.integer(iTermMultiServerTagLaunchRequestPixelHeight, Int32(size.ws_ypixel))
        let utf8 = (ttyState.term.c_iflag & tcflag_t(IUTF8)) != 0
        builder.integer(iTermMultiServerTagLaunchRequestIsUTF8, Int32(utf8 ? 1 : 0))
        guard builder.string(iTermMultiServerTagLaunchRequestPwd, directory) else { return nil }
        builder.integer(iTermMultiServerTagLaunchRequestUniqueId, id)
        guard let data = builder.finish() else { return nil }
        self.data = data
        launchID = id
    }
}

@objc final class MultiServerRequest: NSObject {
    @objc(handshakeWithMaximumVersion:)
    static func handshake(maximumVersion: Int32) -> Data? {
        var builder = RequestBuilder(iTermMultiServerRPCTypeHandshake)
        builder.integer(iTermMultiServerTagHandshakeRequestClientMaximumProtocolVersion, maximumVersion)
        return builder.finish()
    }

    @objc(waitForProcess:launchID:removePreemptively:)
    static func wait(for pid: pid_t, launchID: UInt64, removePreemptively: Bool) -> Data? {
        var builder = RequestBuilder(iTermMultiServerRPCTypeWait)
        builder.integer(iTermMultiServerTagWaitRequestPid, pid)
        builder.integer(iTermMultiServerTagWaitRequestRemovePreemptively, Int32(removePreemptively ? 1 : 0))
        if launchID != 0 { builder.integer(iTermMultiServerTagJobID, launchID) }
        return builder.finish()
    }

    @objc(handoffProcess:launchID:consumed:keepReading:)
    static func handoff(pid: pid_t, launchID: UInt64, consumed: Int, keepReading: Bool) -> Data? {
        guard pid > 0, launchID != 0,
              (0...Int(iTermMultiServerMaximumOutputPerJob)).contains(consumed) else { return nil }
        var builder = RequestBuilder(iTermMultiServerRPCTypeHandoff)
        builder.integer(iTermMultiServerTagHandoffPID, pid)
        builder.integer(iTermMultiServerTagJobID, launchID)
        builder.integer(iTermMultiServerTagHandoffConsumed, Int32(consumed))
        builder.integer(iTermMultiServerTagHandoffKeepReading, Int32(keepReading ? 1 : 0))
        return builder.finish()
    }
}
