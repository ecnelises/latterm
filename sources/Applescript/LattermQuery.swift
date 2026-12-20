import Foundation
import Carbon

/// Shared by the application and the bundled executable. Only the three
/// read operations below cross the Apple event boundary.
struct LattermQuery: Codable {
    static let eventClass: UInt32 = 0x4974726d  // Itrm
    static let eventID: UInt32 = 0x4c517279     // LQry
    static let version = 1
    static let contextLimit = 20

    enum Operation: String, Codable { case sessions, output, status }
    enum Filter: String, Codable { case all, errors, warnings }
    enum State: String, Codable { case unavailable, idle, running, completed, exited, restricted }
    enum Failure: String, Codable, Error {
        case invalidRequest, missingSession, incompatibleVersion, sessionNotFound, commandNotFound, noCommandMarks
        case noCompletedCommand, noFailedCommand, restricted, sessionExited
        case appNotRunning, ambiguousApp, automationRequired, automationDenied, transportError, timeout, selfWait
    }

    struct Session: Codable {
        let index: Int
        let sessionID: String
        let state: State
        var pane: String?
        var commandID: String?
        var exitCode: Int?
    }

    struct Reply: Codable {
        var formatVersion = LattermQuery.version
        var sessions: [Session]?
        var status: Session?
        /// Formatted once by the shared output model, including its byte budget.
        var output: String?
        var error: Failure?
    }

    var formatVersion = LattermQuery.version
    let operation: Operation
    var session: String?
    var commandID: String?
    var lastFailed = false
    var filter: Filter = .all
    var context = 0
    var includeCommand = false
    var json = false

    func validate() throws {
        guard formatVersion == Self.version else { throw Failure.incompatibleVersion }
        if operation == .sessions {
            guard session == nil, commandID == nil else { throw Failure.invalidRequest }
        } else {
            guard let session, !session.isEmpty, session.utf8.count <= 128 else { throw Failure.invalidRequest }
        }
        if let commandID, lastFailed || UUID(uuidString: commandID) == nil { throw Failure.invalidRequest }
        guard (0...Self.contextLimit).contains(context),
              operation == .output || (!lastFailed && filter == .all && context == 0 && !includeCommand)
        else { throw Failure.invalidRequest }
    }

    /// Session locations can change after moving a tab. Only the GUID portion
    /// of the shell's w…t…p…:GUID identifies the original shell instance.
    static func sessionGUID(_ identifier: String) -> String? {
        guard identifier.utf8.count <= 128 else { return nil }
        let suffix = identifier.split(separator: ":", omittingEmptySubsequences: false)
        guard suffix.count == 1 || (suffix.count == 2 && suffix[0].wholeMatch(of: #/w-?[0-9]+t-?[0-9]+p[0-9]+/#) != nil),
              let last = suffix.last else { return nil }
        return UUID(uuidString: String(last))?.uuidString
    }

    static func jsonString(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    func send(to pid: pid_t, timeout: TimeInterval) throws -> Reply {
        let event = NSAppleEventDescriptor(eventClass: LattermQuery.eventClass, eventID: LattermQuery.eventID,
                                           targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: try Self.jsonString(self)),
                       forKeyword: AEKeyword(keyDirectObject))
        let reply: NSAppleEventDescriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, .dontRecord, .neverInteract], timeout: timeout)
        } catch {
            throw Self.eventError((error as NSError).code)
        }
        if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
            throw Self.eventError(Int(number))
        }
        guard let text = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let value = try? JSONDecoder().decode(LattermQuery.Reply.self, from: Data(text.utf8)) else {
            throw Failure.transportError
        }
        guard value.formatVersion == LattermQuery.version else { throw Failure.incompatibleVersion }
        if let error = value.error { throw error }
        return value
    }

    static func eventError(_ code: Int) -> Failure {
        switch code {
        case Int(errAEEventWouldRequireUserConsent): return .automationRequired
        case Int(errAEEventNotPermitted), Int(errAEPrivilegeError): return .automationDenied
        case Int(errAETimeout): return .timeout
        case Int(errAEEventNotHandled): return .incompatibleVersion
        case Int(procNotFound): return .appNotRunning
        default: return .transportError
        }
    }

    /// Follow a single command, even if the active session or pane index changes.
    /// A pending wait retains no Apple event or screen contents in the app.
    func waitForCompletion(caller: String?, timeout: TimeInterval,
                           send: (LattermQuery, TimeInterval) throws -> Reply) async throws -> Reply {
        let deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        func remainingTime() throws -> TimeInterval {
            let duration = ContinuousClock.now.duration(to: deadline).components
            let remaining = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
            guard remaining > 0 else { throw Failure.timeout }
            return remaining
        }
        var next = self
        while true {
            let reply = try send(next, min(remainingTime(), 10))
            let remaining = try remainingTime()
            guard let status = reply.status else { throw Failure.transportError }
            if let expected = next.commandID, status.commandID != expected { throw Failure.commandNotFound }
            if let id = next.session.flatMap(Self.sessionGUID), id != status.sessionID { throw Failure.sessionNotFound }
            switch status.state {
            case .exited: throw Failure.sessionExited
            case .restricted: throw Failure.restricted
            case .unavailable: throw Failure.noCommandMarks
            case .idle: throw Failure.noCompletedCommand
            case .completed: return reply
            case .running:
                guard let mark = status.commandID else { throw Failure.transportError }
                guard caller != status.sessionID || commandID != nil else { throw Failure.selfWait }
                next.session = status.sessionID
                next.commandID = mark
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + min(remaining, 0.25)) {
                        continuation.resume()
                    }
                }
            }
        }
    }
}
