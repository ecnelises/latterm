import Foundation

@objc enum MultiServerReadStatus: Int {
    case pending, complete, closed, invalid, failed
}

/// One length-prefixed server response. Confined to the client's serial queue.
/// A descriptor belongs to the frame until the consumer accepts the entire
/// response. Dropping a partial, unexpected or invalid frame closes it.
@objc final class MultiServerFrame: NSObject {
    private static let maximumMessageSize = 1024 * 1024
    private var buffer = Data(count: MemoryLayout<Int>.size)
    private var offset = 0
    private var readingSize = true
    private var descriptor: Int32 = -1
    private var status = MultiServerReadStatus.pending
    private var response: UnsafeMutablePointer<iTermMultiServerServerOriginatedMessage>?

    deinit {
        if descriptor >= 0 { close(descriptor) }
        if let response {
            iTermMultiServerServerOriginatedMessageFree(response)
            response.deinitialize(count: 1)
            response.deallocate()
        }
    }

    @objc var decoded: UnsafeMutablePointer<iTermMultiServerServerOriginatedMessage>? {
        status == .complete ? response : nil
    }

    @objc func takeFileDescriptor() -> Int32 {
        guard status == .complete else { return -1 }
        defer { descriptor = -1 }
        return descriptor
    }

    /// Reads a nonblocking stream without ever consuming part of a later frame.
    @objc(receiveFrom:)
    func receive(from socket: Int32) -> MultiServerReadStatus {
        guard status == .pending else { return status }
        status = readAvailableBytes(from: socket)
        return status
    }

    private func readAvailableBytes(from socket: Int32) -> MultiServerReadStatus {
        while true {
            var incoming: Int32 = -1
            let count = buffer.withUnsafeMutableBytes { bytes in
                iTermMultiServerReceive(socket, bytes.baseAddress?.advanced(by: offset),
                                        bytes.count - offset, &incoming)
            }
            if count < 0 { return errno == EAGAIN ? .pending : .failed }
            if incoming >= 0 {
                guard !readingSize, descriptor < 0 else {
                    close(incoming)
                    return .invalid
                }
                descriptor = incoming
            }
            guard count > 0 else { return .closed }
            offset += count
            if offset < buffer.count { continue }
            if readingSize {
                let length = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int.self) }
                guard (1...Self.maximumMessageSize).contains(length) else { return .invalid }
                readingSize = false
                buffer = Data(count: length)
                offset = 0
                continue
            }
            return decode()
        }
    }

    private func decode() -> MultiServerReadStatus {
        let message = UnsafeMutablePointer<iTermMultiServerServerOriginatedMessage>.allocate(capacity: 1)
        message.initialize(to: .init())
        response = message
        let result = buffer.withUnsafeBytes { bytes in
            iTermMultiServerProtocolParseMessageFromServer(bytes.baseAddress, bytes.count, descriptor, message)
        }
        // The C decoder owns its decoded strings. Release the wire copy now.
        buffer = Data()
        return result == 0 ? .complete : .invalid
    }
}
