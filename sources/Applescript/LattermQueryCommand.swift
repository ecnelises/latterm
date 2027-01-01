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
        weak var screen: VT100Screen?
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

    static func prepare(_ query: LattermQuery, panes: [Pane], journal: TaskEventJournal? = nil) throws -> Result {
        try prepare(query, count: panes.count, journal: journal, id: { panes[$0].id }, paneAt: { panes[$0] })
    }

    /// Targeted requests only build a history cursor for one pane.
    static func prepare(_ query: LattermQuery, count: Int, journal: TaskEventJournal? = nil,
                        id: (Int) -> String, paneAt: (Int) -> Pane) throws -> Result {
        try query.validate()
        if query.operation == .sessions {
            let list = try (0..<count).map { try status(paneAt($0), index: $0 + 1, commandID: nil) }
            return .immediate(Reply(sessions: list))
        }

        if query.operation == .events, query.session == nil {
            return try events(query, offsets: 0..<count, paneAt: paneAt, journal: journal ?? .shared)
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
        if query.operation == .events {
            return try events(query, offsets: offset..<(offset + 1), paneAt: paneAt, journal: journal ?? .shared)
        }
        let pane = paneAt(offset)
        guard !pane.restricted else { throw Failure.restricted }
        guard !pane.exited else { throw Failure.sessionExited }
        if query.operation == .screen {
            guard let screen = pane.screen else { throw Failure.sessionExited }
            return .immediate(Reply(screen: try capture(screen, sessionID: pane.id)))
        }
        if query.operation == .status {
            let current = try status(pane, index: offset + 1, commandID: query.commandID)
            var reply = Reply(status: current, cursor: journal?.cursor)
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

    // Read the immutable active grid directly. No scrollback scan, redraw,
    // command mark or ongoing observer is needed, including on the alternate screen.
    private static func capture(_ screen: VT100Screen, sessionID: String) throws -> LattermQuery.Screen {
        let grid = screen.immutableState.currentGrid
        let width = Int(grid.size.width)
        let height = Int(grid.size.height)
        guard width > 0, height > 0 else { throw Failure.sessionExited }
        guard height <= LattermQuery.Screen.maxRows, width * height <= LattermQuery.Screen.maxCells else { throw Failure.screenTooLarge }
        var remaining = LattermQuery.Screen.maxBytes
        var lines = [String]()
        let capacity = grid.size.width * kMaxParts
        var units = [UInt16](repeating: 0, count: Int(capacity))
        for y in 0..<height {
            guard let row = grid.immutableScreenChars(atLineNumber: Int32(y)) else { throw Failure.sessionExited }
            let count = ScreenCharCopyVisibleRow(row, grid.size.width, &units, capacity)
            guard count >= 0 else { throw Failure.screenTooLarge }
            let line = String(decoding: units.prefix(Int(count)), as: UTF16.self)
            remaining -= line.utf8.count + 1
            guard remaining >= 0 else { throw Failure.screenTooLarge }
            lines.append(line)
        }
        return .init(formatVersion: LattermQuery.version, sessionID: sessionID, columns: width, rows: height,
                     cursor: .init(column: min(width, Int(grid.cursorX) + 1), row: Int(grid.cursorY) + 1),
                     alternateScreen: screen.showingAlternateScreen(), lines: lines)
    }

    private static func events(_ query: LattermQuery, offsets: Range<Int>, paneAt: (Int) -> Pane,
                               journal: TaskEventJournal) throws -> Result {
        let panes = offsets.map { (index: $0 + 1, pane: paneAt($0)) }
        var current: LattermQuery.Session?
        if query.session != nil, let target = panes.first {
            guard !target.pane.restricted else { throw Failure.restricted }
            guard !target.pane.exited else { throw Failure.sessionExited }
            current = try status(target.pane, index: target.index, commandID: nil)
        }
        let byID = Dictionary(panes.map { ($0.pane.id, $0) }, uniquingKeysWith: { first, _ in first })
        let watchingWorkspace = query.session == nil && query.limit == nil
        if watchingWorkspace {
            journal.observeWorkspace(byID.mapValues(\.index))
        }
        let anchor = query.cursor?.uppercased()
        let page = journal.page(after: anchor, limit: query.limit ?? LattermQuery.pageLimit) { entry in
            guard let target = byID[entry.sessionID] else {
                return watchingWorkspace && entry.state == .exited && entry.lastVisibleIndex != nil
            }
            return !target.pane.restricted || entry.state == .restricted
        }
        var events = [LattermQuery.Event]()
        if query.limit == nil && (anchor == nil || page.gap) {
            // A new watch starts at a snapshot. After a gap we cannot tell
            // which retained events a reader has already consumed.
            if page.gap && panes.isEmpty { throw Failure.cursorExpired }
            for target in panes {
                let snapshot = try current ?? status(target.pane, index: target.index, commandID: nil)
                if page.gap { events.append(.init(event: .gap, status: snapshot)) }
                var watch = LattermQuery.Watch()
                events += try watch.events(for: Reply(status: snapshot))
            }
            // Advancing before the final item could skip part of a snapshot.
            if !events.isEmpty { events[events.count - 1].cursor = page.cursor }
        } else {
            for item in page.entries {
                let timestamp = Int64(item.date.timeIntervalSince1970 * 1_000)
                guard let target = byID[item.sessionID] else {
                    // A previous index is for display only. The new occupant
                    // must never supply metadata for a closed session.
                    guard let index = item.lastVisibleIndex else { continue }
                    let final = LattermQuery.Session(index: index, sessionID: item.sessionID, state: .exited)
                    events.append(.init(event: .exited, status: final, cursor: item.cursor, timestampMs: timestamp))
                    continue
                }
                let info = LattermQuery.Session(index: target.index, sessionID: item.sessionID, state: item.state,
                                                pane: target.pane.location, commandID: item.commandID,
                                                exitCode: item.exitCode, atShellPrompt: item.atShellPrompt)
                let kind: LattermQuery.Event.Kind
                switch item.attachment {
                case .detached: kind = .detached
                case .attached: kind = .attached
                case nil: kind = info.eventKind
                }
                events.append(.init(event: kind, status: info, cursor: item.cursor,
                                    timestampMs: timestamp,
                                    durationMs: item.duration.map { Int64($0 * 1_000) }))
            }
        }
        return .immediate(Reply(status: current, gap: page.gap, events: events,
                                cursor: page.cursor, hasMore: page.hasMore))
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
            case .immediate(var response):
                if let milliseconds = query.holdMilliseconds,
                   response.status?.state == .running && query.operation == .status || response.events?.isEmpty == true {
                    // In-process sends may have no Apple event to suspend.
                    // Only the delivery thread can touch NSScriptCommand.
                    guard onMain else {
                        response.retryAfterMilliseconds = min(250, milliseconds)
                        return reply(response)
                    }
                    return MainActor.assumeIsolated { suspend(query, milliseconds: milliseconds) }
                }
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
    private func suspend(_ query: LattermQuery, milliseconds: Int) -> String? {
        let journal = TaskEventJournal.shared
        let accepted = journal.wait(sessionID: query.session.flatMap(LattermQuery.sessionGUID), milliseconds: milliseconds) {
            // Re-resolve the GUID and permissions after a close, reordering,
            // password prompt or timeout. No pane is retained by a waiter.
            let response: LattermQuery.Reply
            do {
                guard case .immediate(let fresh) = try Self.prepare(query) else {
                    throw LattermQuery.Failure.invalidRequest
                }
                response = fresh
            } catch {
                response = .init(error: error as? LattermQuery.Failure ?? .invalidRequest)
            }
            self.resumeExecution(withResult: self.reply(response))
        }
        guard accepted else { return reply(.init(error: .tooManyObservers)) }
        // Delivery is always deferred to the main queue, including timeouts.
        suspendExecution()
        return nil
    }

    @MainActor
    private static func prepare(_ query: LattermQuery) throws -> LattermQueryService.Result {
        DLog("Received read-only terminal query")
        let sessions = TaskSession.current()
        return try LattermQueryService.prepare(query, count: sessions.count, journal: .shared,
                                               id: { sessions[$0].id }) { index in
            let session = sessions[index].session
            return .init(id: session.guid, history: PTYSessionCommandOutput(session: session),
                         location: sessions[index].pane,
                         exited: session.exited, restricted: session.passwordInput,
                         screen: query.operation == .screen ? session.screen : nil)
        }
    }

    private func reply(_ value: LattermQuery.Reply) -> String? {
        try? LattermQuery.jsonString(value)
    }
}
