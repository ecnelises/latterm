import Foundation

/// All access to the live screen stays on the main thread. Only immutable,
/// bounded snapshots are handed to the background diagnostic parser.
@MainActor
enum LattermQueryService {
    typealias Reply = LattermQuery.Reply
    typealias Failure = LattermQuery.Failure

    struct Pane {
        let id: String
        let history: PTYSessionCommandOutput
        var location: String?
        var exited = false
        var restricted = false
    }

    struct Excerpt: Sendable {
        let sessionID: String
        let commandID: String
        let snapshot: CommandOutputSnapshot
        let query: LattermQuery

        func render() -> Reply {
            let model = CommandOutputModel(text: snapshot.text)
            let scope: CommandOutputModel.Scope
            switch query.filter {
            case .all: scope = .all
            case .errors: scope = .errors
            case .warnings: scope = .warnings
            }
            let filtered = model.filtered(scope: scope, query: "")
            let rows = query.context == 0 ? filtered : model.includingContext(query.context, around: filtered)
            if query.json {
                return Reply(output: model.jsonExcerpt(indices: rows, command: snapshot.command,
                                                       exitCode: snapshot.exitCode, truncated: snapshot.truncated,
                                                       sessionID: sessionID, commandID: commandID))
            }
            return Reply(output: model.excerpt(indices: rows, command: snapshot.command,
                                               exitCode: snapshot.exitCode, truncated: snapshot.truncated))
        }
    }

    enum Result {
        case immediate(Reply)
        case excerpt(Excerpt)
    }

    static func prepare(_ query: LattermQuery, panes: [Pane]) throws -> Result {
        try prepare(query, count: panes.count, id: { panes[$0].id }, paneAt: { panes[$0] })
    }

    /// Polling a single pane should only build one history cursor.
    static func prepare(_ query: LattermQuery, count: Int,
                        id: (Int) -> String, paneAt: (Int) -> Pane) throws -> Result {
        try query.validate()
        if query.operation == .sessions {
            let list = try (0..<count).map { try status(paneAt($0), index: $0 + 1, commandID: nil) }
            return .immediate(Reply(sessions: list))
        }

        guard let target = query.session else { throw Failure.invalidRequest }
        let offset: Int
        if let number = Int(target), number > 0, number <= count, String(number) == target {
            offset = number - 1
        } else if let guid = LattermQuery.sessionGUID(target),
                  let match = (0..<count).first(where: { id($0).caseInsensitiveCompare(guid) == .orderedSame }) {
            offset = match
        } else {
            throw Failure.sessionNotFound
        }
        let pane = paneAt(offset)
        guard !pane.restricted else { throw Failure.restricted }
        guard !pane.exited else { throw Failure.sessionExited }
        if query.operation == .status {
            let current = try status(pane, index: offset + 1, commandID: query.commandID)
            var reply = Reply(status: current)
            if let cursor = query.changesSince, cursor != (current.commandID ?? "") {
                let batch = pane.history.recentStatuses(since: cursor)
                reply.gap = batch.gap
                // A lost cursor cannot establish which marks are newer than
                // the last sample. Report the gap and restart from current.
                if !batch.gap {
                    reply.updates = try batch.updates.dropLast().map {
                        try sessionInfo($0, pane: pane, index: offset + 1)
                    }
                }
            }
            return .immediate(reply)
        }
        guard let (id, snapshot) = pane.history.markedOutput(commandID: query.commandID,
                                                             failuresOnly: query.lastFailed,
                                                             includeCommand: query.includeCommand) else {
            if let commandID = query.commandID {
                if case .running = pane.history.status(commandID: commandID) { throw Failure.noCompletedCommand }
                throw Failure.commandNotFound
            }
            if pane.history.status() == .unavailable { throw Failure.noCommandMarks }
            throw query.lastFailed ? Failure.noFailedCommand : Failure.noCompletedCommand
        }
        return .excerpt(Excerpt(sessionID: pane.id, commandID: id, snapshot: snapshot, query: query))
    }

    private static func status(_ pane: Pane, index: Int, commandID: String?) throws -> LattermQuery.Session {
        if pane.restricted { return .init(index: index, sessionID: pane.id, state: .restricted, pane: pane.location) }
        if pane.exited { return .init(index: index, sessionID: pane.id, state: .exited, pane: pane.location) }
        var result = try sessionInfo(pane.history.status(commandID: commandID), pane: pane, index: index)
        if commandID == nil { result.atShellPrompt = pane.history.atShellPrompt }
        return result
    }

    private static func sessionInfo(_ status: PTYSessionCommandOutput.Status,
                                    pane: Pane, index: Int) throws -> LattermQuery.Session {
        func info(_ state: LattermQuery.State, id: String? = nil, code: Int? = nil) -> LattermQuery.Session {
            .init(index: index, sessionID: pane.id, state: state, pane: pane.location, commandID: id, exitCode: code)
        }
        switch status {
        case .idle: return info(.idle)
        case .unavailable: return info(.unavailable)
        case .running(let id): return info(.running, id: id)
        case .completed(let id, let code): return info(.completed, id: id, code: code)
        case .notRetained: throw Failure.commandNotFound
        }
    }
}

@objc(LattermQueryCommand)
final class LattermQueryCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        guard let text = directParameter as? String, text.utf8.count <= 4096,
              let query = try? JSONDecoder().decode(LattermQuery.self, from: Data(text.utf8)) else {
            return reply(.init(error: .invalidRequest))
        }
        do {
            // In-process Apple events can arrive on the calling thread.
            // Keep NSScriptCommand on its delivery thread and only transfer
            // the value query and immutable snapshot across the boundary.
            let onMain = Thread.isMainThread
            let prepared = try onMain
                ? MainActor.assumeIsolated { try Self.prepare(query) }
                : DispatchQueue.main.sync { try Self.prepare(query) }
            switch prepared {
            case .immediate(let response):
                return reply(response)
            case .excerpt(let excerpt):
                guard onMain else { return reply(excerpt.render()) }
                suspendExecution()
                DispatchQueue.global(qos: .userInitiated).async {
                    let response = excerpt.render()
                    DispatchQueue.main.async { self.resumeExecution(withResult: self.reply(response)) }
                }
                return nil
            }
        } catch {
            return reply(.init(error: error as? LattermQuery.Failure ?? .invalidRequest))
        }
    }

    @MainActor
    private static func prepare(_ query: LattermQuery) throws -> LattermQueryService.Result {
        DLog("Received read-only terminal query")
        let sessions = iTermController.sharedInstance()?.allSessions() ?? []
        return try LattermQueryService.prepare(query, count: sessions.count, id: { sessions[$0].guid }) { index in
            let session = sessions[index]
            return .init(id: session.guid, history: PTYSessionCommandOutput(session: session),
                         location: String(session.sessionId.prefix(while: { $0 != ":" })),
                         exited: session.exited, restricted: session.passwordInput)
        }
    }

    private func reply(_ value: LattermQuery.Reply) -> String? {
        try? LattermQuery.jsonString(value)
    }
}
