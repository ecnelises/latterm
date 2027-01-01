import Foundation
import Carbon

/// Shared by the application and the bundled executable. All operations are read-only.
struct LattermQuery: Codable {
    static let eventClass: UInt32 = 0x4974726d  // Itrm
    static let eventID: UInt32 = 0x4c517279     // LQry
    static let version = 1
    static let contextLimit = 20

    static let pageLimit = 128
    static let heartbeatMilliseconds = 8_000

    enum Operation: String, Codable { case sessions, screen, output, status, events }
    enum Filter: String, Codable { case all, errors, warnings }
    enum State: String, Codable { case unavailable, idle, running, completed, exited, restricted }
    enum Failure: String, Codable, Error {
        case invalidRequest, missingSession, incompatibleVersion, sessionNotFound, commandNotFound, noCommandMarks
        case noCompletedCommand, noFailedCommand, restricted, sessionExited
        case tooManyObservers, cursorExpired, screenTooLarge, invalidSnapshot
        case appNotRunning, ambiguousApp, automationRequired, automationDenied, transportError, timeout, selfWait
    }

    struct Session: Codable {
        let index: Int
        let sessionID: String
        let state: State
        var pane: String?
        var commandID: String?
        var exitCode: Int?
        var atShellPrompt: Bool?

        var eventKind: Event.Kind {
            switch state {
            case .running: return .running
            case .completed: return exitCode.map { $0 == 0 ? .succeeded : .failed } ?? .completed
            case .idle: return atShellPrompt == true ? .waitingForInput : .idle
            case .unavailable: return .unavailable
            case .restricted: return .restricted
            case .exited: return .exited
            }
        }
    }

    struct Screen: Codable {
        static let maxRows = 4096
        static let maxCells = 131072
        static let maxBytes = 1_048_576

        struct Cursor: Codable, Equatable {
            let column: Int
            let row: Int
        }

        let formatVersion: Int
        let sessionID: String
        let columns: Int
        let rows: Int
        let cursor: Cursor
        let alternateScreen: Bool
        let lines: [String]

        var plainText: String { lines.joined(separator: "\n") + "\n" }
    }

    struct Reply: Codable {
        var formatVersion = LattermQuery.version
        var sessions: [Session]?
        var screen: Screen?
        var status: Session?
        var updates: [Session]?
        var gap: Bool?
        var events: [Event]?
        var cursor: String?
        var hasMore: Bool?
        var retryAfterMilliseconds: Int?
        /// Formatted once by the shared output model, including its byte budget.
        var output: String?
        var error: Failure?
    }

    var formatVersion = LattermQuery.version
    let operation: Operation
    var session: String?
    var commandID: String?
    /// A previous observation, or the empty string for a pane with no commands.
    var changesSince: String?
    /// A stream checkpoint is independent of the last command. One command
    /// may produce several transitions, even within a single screen update.
    var cursor: String?
    var limit: Int?
    var holdMilliseconds: Int?
    var lastFailed = false
    var filter: Filter = .all
    var context = 0
    var includeCommand = false
    var json = false

    func validate() throws {
        guard formatVersion == Self.version else { throw Failure.incompatibleVersion }
        if let session {
            guard operation != .sessions, !session.isEmpty, session.utf8.count <= 128 else { throw Failure.invalidRequest }
        } else if operation != .sessions && operation != .events {
            throw Failure.invalidRequest
        }
        if operation == .sessions || operation == .events || operation == .screen {
            guard commandID == nil else { throw Failure.invalidRequest }
        }
        if let cursor {
            guard operation == .events, UUID(uuidString: cursor) != nil else { throw Failure.invalidRequest }
        }
        if let limit {
            guard operation == .events, (1...Self.pageLimit).contains(limit) else { throw Failure.invalidRequest }
        }
        if let holdMilliseconds {
            guard (1...Self.heartbeatMilliseconds).contains(holdMilliseconds),
                  (operation == .status && commandID != nil || operation == .events && cursor != nil && limit == nil),
                  session == nil || session.flatMap(Self.sessionGUID) != nil else { throw Failure.invalidRequest }
        }
        if let commandID, lastFailed || UUID(uuidString: commandID) == nil { throw Failure.invalidRequest }
        if let changesSince {
            guard operation == .status, commandID == nil,
                  changesSince.isEmpty || UUID(uuidString: changesSince) != nil else { throw Failure.invalidRequest }
        }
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

    private struct Observation {
        let deadline: ContinuousClock.Instant

        init(timeout: TimeInterval) {
            deadline = ContinuousClock.now.advanced(by: .seconds(timeout))
        }

        func remainingTime() throws -> TimeInterval {
            try Task.checkCancellation()
            let duration = ContinuousClock.now.duration(to: deadline).components
            let remaining = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
            guard remaining > 0 else { throw Failure.timeout }
            return remaining
        }

        func hold() throws -> Int {
            // Reserve some of the transport timeout for delivery of the reply.
            min(LattermQuery.heartbeatMilliseconds, max(1, Int((try remainingTime() - 0.1) * 1_000)))
        }

        func pause(_ interval: TimeInterval) async throws {
            let delay = min(interval, try remainingTime())
            await withCheckedContinuation { continuation in
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    continuation.resume()
                }
            }
        }
    }

    /// Follow a single command, even if the active session or pane index changes.
    func waitForCompletion(caller: String?, timeout: TimeInterval,
                           send: (LattermQuery, TimeInterval) throws -> Reply) async throws -> Reply {
        let observation = Observation(timeout: timeout)
        var next = self
        while true {
            let reply = try send(next, min(observation.remainingTime(), 10))
            _ = try observation.remainingTime()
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
                if let retry = reply.retryAfterMilliseconds {
                    try await observation.pause(Double(retry) / 1_000)
                } else if reply.cursor != nil {
                    next.holdMilliseconds = try observation.hold()
                } else {
                    // An older application cannot suspend a read request.
                    try await observation.pause(0.25)
                }
            }
        }
    }

    struct Event: Codable {
        enum Kind: String, Codable {
            case running, succeeded, failed, completed, waitingForInput, idle, unavailable, restricted, exited, gap
            case detached, attached
        }

        var formatVersion = LattermQuery.version
        let event: Kind
        let status: Session
        var cursor: String?
        var timestampMs: Int64?
        var durationMs: Int64?
    }

    struct Watch {
        private(set) var last: Session?

        /// Compare task identity and state, ignoring presentation changes such
        /// as reordering tabs. The shell input phase is independent of the
        /// previous command's result, so both can arrive in the same sample.
        mutating func events(for reply: Reply) throws -> [Event] {
            guard let current = reply.status else { throw Failure.transportError }
            let sessionID = last?.sessionID ?? current.sessionID
            guard current.sessionID == sessionID else { throw Failure.sessionNotFound }
            var events = [Event]()
            if reply.gap == true {
                events.append(Event(event: .gap, status: current))
                last = nil
            }
            for item in (reply.updates ?? []) + [current] {
                guard item.sessionID == sessionID else { throw Failure.sessionNotFound }
                let changed = last?.commandID != item.commandID || last?.state != item.state || last?.exitCode != item.exitCode
                if changed {
                    let event = item.eventKind
                    if event != .waitingForInput {
                        events.append(Event(event: event, status: item))
                    }
                }
                if item.atShellPrompt == true && (changed || last?.atShellPrompt != true) {
                    events.append(Event(event: .waitingForInput, status: item))
                }
                last = item
            }
            return events
        }
    }

    /// Pin the first resolution of a numeric pane. Only one bounded
    /// request is outstanding, even when draining a burst of events.
    func watch(timeout: TimeInterval, send: (LattermQuery, TimeInterval) throws -> Reply,
               emit: (Event) throws -> Void) async throws {
        guard operation == .events, limit == nil else { throw Failure.invalidRequest }
        try validate()
        let observation = Observation(timeout: timeout)
        var next = self
        var previous: Session?
        var caughtUp = false
        while ContinuousClock.now < observation.deadline {
            let reply: Reply
            do {
                next.holdMilliseconds = caughtUp ? try observation.hold() : nil
                reply = try send(next, min(observation.remainingTime(), 10))
            } catch let failure as Failure {
                if failure == .timeout && ContinuousClock.now >= observation.deadline && caughtUp { return }
                guard let previous, failure == .sessionExited || failure == .sessionNotFound || failure == .restricted
                else { throw failure }
                let state: State = failure == .restricted ? .restricted : .exited
                let final = Session(index: previous.index, sessionID: previous.sessionID, state: state)
                try emit(Event(event: final.eventKind, status: final))
                return
            }
            try Task.checkCancellation()
            guard let cursor = reply.cursor, UUID(uuidString: cursor) != nil,
                  let events = reply.events else { throw Failure.transportError }
            if let target = next.session {
                guard let current = reply.status else { throw Failure.transportError }
                if let id = Self.sessionGUID(target), id != current.sessionID { throw Failure.sessionNotFound }
                guard events.allSatisfy({ $0.status.sessionID == current.sessionID }) else {
                    throw Failure.sessionNotFound
                }
                next.session = current.sessionID
                previous = current
            }
            for event in events {
                try Task.checkCancellation()
                try emit(event)
                if next.session != nil && (event.event == .restricted || event.event == .exited) { return }
            }
            try Task.checkCancellation()
            next.cursor = cursor
            caughtUp = reply.hasMore != true
            if let retry = reply.retryAfterMilliseconds, ContinuousClock.now < observation.deadline {
                try await observation.pause(Double(retry) / 1_000)
            }
        }
    }
}
