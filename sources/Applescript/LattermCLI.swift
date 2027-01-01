import AppKit
import Carbon

private typealias Failure = LattermQuery.Failure

/// Compare physical rows locally. Never send a saved snapshot to the app or
/// replay terminal controls from files on standard output.
private struct ScreenDiff: Encodable {
    typealias Screen = LattermQuery.Screen

    struct Layout: Encodable, Equatable {
        let columns: Int
        let rows: Int
        let cursor: Screen.Cursor
        let alternateScreen: Bool

        init(_ screen: Screen) {
            columns = screen.columns
            rows = screen.rows
            cursor = screen.cursor
            alternateScreen = screen.alternateScreen
        }

        var description: String {
            let buffer = alternateScreen ? "alternate" : "main"
            return "\(buffer) \(columns)x\(rows) cursor \(cursor.column),\(cursor.row)"
        }
    }

    struct Change: Encodable {
        let row: Int
        let before: String?
        let after: String?
    }

    let formatVersion = LattermQuery.version
    let sessionID: String
    let before: Layout
    let after: Layout
    let changes: [Change]

    init(_ old: Screen, _ new: Screen) throws {
        guard old.sessionID == new.sessionID else { throw Failure.invalidSnapshot }
        sessionID = old.sessionID
        before = Layout(old)
        after = Layout(new)
        changes = (0..<max(old.rows, new.rows)).compactMap { index in
            let left = index < old.rows ? old.lines[index] : nil
            let right = index < new.rows ? new.lines[index] : nil
            if let left, let right, left.utf8.elementsEqual(right.utf8) { return nil }
            return Change(row: index + 1, before: left, after: right)
        }
    }

    static func read(_ path: String) throws -> Screen {
        guard let file = path == "-" ? FileHandle.standardInput : FileHandle(forReadingAtPath: path)
        else { throw Failure.invalidSnapshot }
        defer { if path != "-" { try? file.close() } }
        // JSON escaping can expand a byte to six characters. Bound input
        // before decoding, including when the snapshot arrives through a pipe.
        let limit = 7 * Screen.maxBytes
        var data = Data()
        do {
            while let chunk = try file.read(upToCount: min(65536, limit + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
                if data.count > limit { throw Failure.invalidSnapshot }
            }
        } catch { throw Failure.invalidSnapshot }
        guard let screen = try? JSONDecoder().decode(Screen.self, from: data),
              screen.formatVersion == LattermQuery.version,
              UUID(uuidString: screen.sessionID) != nil,
              (1...Screen.maxRows).contains(screen.rows), screen.lines.count == screen.rows,
              (1...(Screen.maxCells / screen.rows)).contains(screen.columns),
              (1...screen.columns).contains(screen.cursor.column),
              (1...screen.rows).contains(screen.cursor.row) else { throw Failure.invalidSnapshot }
        var remaining = Screen.maxBytes
        for line in screen.lines {
            remaining -= line.utf8.count + 1
            guard remaining >= 0, !line.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
                throw Failure.invalidSnapshot
            }
        }
        return screen
    }

    func write(json: Bool) throws {
        if json {
            print(try LattermQuery.jsonString(self))
            return
        }
        if before != after { print("@@ \(before.description) -> \(after.description) @@") }
        for change in changes {
            if let text = change.before { print("- \(change.row) | \(text)") }
            if let text = change.after { print("+ \(change.row) | \(text)") }
        }
    }
}

private struct Invocation {
    var query: LattermQuery
    let caller: String?
    let watching: Bool
    var timeout: TimeInterval = 60

    init(arguments: [String], environment: [String: String]) throws {
        caller = environment["ITERM_SESSION_ID"].flatMap(LattermQuery.sessionGUID)
        watching = arguments.first == "watch"
        switch arguments.first {
        case "sessions": query = LattermQuery(operation: .sessions)
        case "screen": query = LattermQuery(operation: .screen)
        case "output": query = LattermQuery(operation: .output)
        case "wait": query = LattermQuery(operation: .status)
        case "watch": query = LattermQuery(operation: .events)
        case "timeline": query = LattermQuery(operation: .events, limit: 50)
        default: throw Failure.invalidRequest
        }

        var seen = Set<String>()
        var args = arguments.dropFirst().makeIterator()
        while let option = args.next() {
            guard seen.insert(option).inserted else { throw Failure.invalidRequest }
            switch option {
            case "--json":
                query.json = true
            case "--session" where query.operation != .sessions:
                guard let target = args.next() else { throw Failure.invalidRequest }
                if let guid = LattermQuery.sessionGUID(target) {
                    query.session = guid
                } else if let index = Int(target), index > 0, String(index) == target {
                    query.session = target
                } else {
                    throw Failure.invalidRequest
                }
            case "--all" where query.operation == .events:
                break
            case "--since" where query.operation == .events:
                guard let value = args.next(), let cursor = UUID(uuidString: value) else { throw Failure.invalidRequest }
                query.cursor = cursor.uuidString
            case "--limit" where query.operation == .events && !watching:
                guard let value = args.next(), let count = Int(value) else { throw Failure.invalidRequest }
                query.limit = count
            case "--command" where query.operation == .output || query.operation == .status:
                guard let value = args.next(), let id = UUID(uuidString: value) else { throw Failure.invalidRequest }
                query.commandID = id.uuidString
            case "--last-failed" where query.operation == .output:
                query.lastFailed = true
            case "--include-command" where query.operation == .output:
                query.includeCommand = true
            case "--errors", "--warnings":
                guard query.operation == .output, query.filter == .all else { throw Failure.invalidRequest }
                query.filter = option == "--errors" ? .errors : .warnings
            case "--context" where query.operation == .output:
                guard let value = args.next(), let count = Int(value),
                      (0...LattermQuery.contextLimit).contains(count) else { throw Failure.invalidRequest }
                query.context = count
            case "--timeout" where query.operation == .status || watching:
                guard let value = args.next(), let seconds = Double(value), seconds.isFinite,
                      seconds > 0, seconds <= 86_400 else { throw Failure.invalidRequest }
                timeout = seconds
            default: throw Failure.invalidRequest
            }
        }
        if seen.contains("--all") {
            guard query.session == nil else { throw Failure.invalidRequest }
        } else if query.operation != .sessions, query.limit == nil, query.session == nil {
            guard let caller else { throw Failure.missingSession }
            query.session = caller
        }
        try query.validate()
    }
}

/// Address one running process by PID. Never launch an application, change
/// focus, or switch to another instance during a wait.
private struct Connection {
    let application: NSRunningApplication

    init(requestAccess: Bool = false) throws {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.ecnelises.latterm")
        // A CLI embedded in a development or test build must not fall back
        // to the user's regular copy of Latterm.
        let bundle = Bundle.main.executableURL?.resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates: [NSRunningApplication]
        if let bundle, bundle.pathExtension == "app" {
            candidates = apps.filter { $0.bundleURL?.resolvingSymlinksInPath().path == bundle.path }
        } else {
            candidates = apps
        }
        guard let app = candidates.first else { throw Failure.appNotRunning }
        guard candidates.count == 1 else { throw Failure.ambiguousApp }
        application = app
        let target = NSAppleEventDescriptor(processIdentifier: app.processIdentifier)
        let access = AEDeterminePermissionToAutomateTarget(target.aeDesc, LattermQuery.eventClass,
                                                          LattermQuery.eventID, requestAccess)
        guard access == noErr else { throw LattermQuery.eventError(Int(access)) }
    }

    func send(_ query: LattermQuery, timeout: TimeInterval) throws -> LattermQuery.Reply {
        guard !application.isTerminated else { throw Failure.appNotRunning }
        return try query.send(to: application.processIdentifier, timeout: timeout)
    }
}

@main
enum LattermCLI {
    private static let usage = """
    Read command results from a running Latterm.

      latterm authorize
      latterm sessions [--json]
      latterm screen [--session ID] [--json]
      latterm screen-diff BEFORE.json AFTER.json [--json]
      latterm output [--session ID] [--last-failed | --command UUID]
                     [--errors | --warnings] [--context N] [--include-command] [--json]
      latterm wait [--session ID] [--command UUID] [--timeout SECONDS] [--json]
      latterm timeline [--session ID | --all] [--since CURSOR] [--limit N] [--json]
      latterm watch [--session ID | --all] [--since CURSOR] [--timeout SECONDS] [--json]

    First use: run latterm authorize to request macOS Automation permission.
    Other commands check permission without prompting and report errors on stderr.
    ID is a session UUID or a 1-based index from sessions. Use UUIDs in scripts.
    PANE shows the window, tab and split numbers. COMMAND_ID identifies one run.
    Inside Latterm the default is the calling pane. Outside, supply --session.
    Timeline defaults to all panes, including detached sessions and peers.
    Screen captures the active grid once, excluding scrollback. Use another pane
    to inspect a TUI. JSON includes physical rows and 1-based cursor coordinates.
    Screen-diff compares two snapshots of the same session by row number.
    Use - for one input from stdin. It runs offline and exits 0 on success.
    Output uses completed OSC 133 marks only. Context adds 0–20 lines either side.
    Excerpts are capped at 16 KiB. Review output for sensitive text before sharing.
    Wait follows the running command or reports the last completed one. Run it
    from another pane. Timeline returns the last 50 events (limit 1–128).
    Watch streams current state and changes as they happen, one JSON object
    per line in JSON mode. Use --since with a previous cursor to resume in the
    same scope. A gap signals expired history. Only the last 2048 events live
    in memory. waitingForInput means the shell reported a prompt.
    Events contain no output or command text. Ctrl-C stops a watch.
    Default wait timeout and watch duration are 60 seconds, maximum 86400.
    Examples:
      latterm screen --session 3 --json
      latterm output --last-failed --errors --context 2 --json
      latterm wait --session 3 --timeout 120 --json
      latterm timeline --limit 20 --json
      latterm watch --all --timeout 600 --json

    Exit codes: 0 success (including completion with unknown status), 1 failed
    command (wait only), 2 usage, 3 unavailable data, 4 connection, 124 timeout.
    """

    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.isEmpty || arguments == ["help"] || arguments.contains("--help") || arguments.contains("-h") {
            print(usage)
            return
        }
        do {
            exit(try await execute(arguments))
        } catch {
            fail(error, json: arguments.contains("--json"))
        }
    }

    // Permission checks can block while macOS asks the user for consent.
    private static func execute(_ arguments: [String]) async throws -> Int32 {
        if arguments == ["authorize"] {
            _ = try Connection(requestAccess: true)
            print("macOS Automation access to Latterm is enabled.")
            return 0
        }
        if arguments.first == "screen-diff" {
            let json = arguments.last == "--json"
            guard arguments.count == (json ? 4 : 3), !(arguments[1] == "-" && arguments[2] == "-"),
                  !arguments[1].hasPrefix("--"), !arguments[2].hasPrefix("--") else { throw Failure.invalidRequest }
            let old = try ScreenDiff.read(arguments[1])
            let new = try ScreenDiff.read(arguments[2])
            try ScreenDiff(old, new).write(json: json)
            return 0
        }
        let invocation = try Invocation(arguments: arguments, environment: ProcessInfo.processInfo.environment)
        let connection = try Connection()
        let query = invocation.query
        switch query.operation {
        case .sessions:
            let reply = try connection.send(query, timeout: 10)
            guard let sessions = reply.sessions else { throw Failure.transportError }
            if query.json {
                print(try LattermQuery.jsonString(reply))
            } else {
                print("INDEX\tPANE\tSESSION_ID\tSTATE\tCOMMAND_ID\tEXIT")
                for session in sessions { print(row(session)) }
            }
        case .screen:
            let reply = try connection.send(query, timeout: 10)
            guard let screen = reply.screen else { throw Failure.transportError }
            if query.json {
                print(try LattermQuery.jsonString(screen))
            } else {
                print(screen.plainText, terminator: "")
            }
        case .output:
            let reply = try connection.send(query, timeout: 10)
            guard let output = reply.output else { throw Failure.transportError }
            print(output, terminator: output.hasSuffix("\n") || output.isEmpty ? "" : "\n")
        case .events:
            if invocation.watching {
                try await query.watch(timeout: invocation.timeout, send: connection.send) { event in
                    let line = query.json ? try LattermQuery.jsonString(event) : eventRow(event)
                    try FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
                }
            } else {
                let reply = try connection.send(query, timeout: 10)
                guard let events = reply.events, let cursor = reply.cursor else { throw Failure.transportError }
                if query.json {
                    print(try LattermQuery.jsonString(reply))
                } else {
                    if reply.gap == true { print("History gap. Showing the most recent events.") }
                    print("EVENT\tINDEX\tPANE\tSESSION_ID\tSTATE\tCOMMAND_ID\tEXIT\tTIME_MS\tDURATION_MS\tCURSOR")
                    for event in events { print(eventRow(event)) }
                    print("Cursor \(cursor)" + (reply.hasMore == true ? " (more available)" : ""))
                }
            }
        case .status:
            let reply = try await query.waitForCompletion(caller: invocation.caller, timeout: invocation.timeout,
                                                          send: connection.send)
            guard let status = reply.status else { throw Failure.transportError }
            print(query.json ? try LattermQuery.jsonString(reply) : row(status))
            return (status.exitCode ?? 0) == 0 ? 0 : 1
        }
        return 0
    }

    private static func eventRow(_ event: LattermQuery.Event) -> String {
        [event.event.rawValue, row(event.status), event.timestampMs.map(String.init) ?? "-",
         event.durationMs.map(String.init) ?? "-", event.cursor ?? "-"].joined(separator: "\t")
    }

    private static func row(_ session: LattermQuery.Session) -> String {
        [String(session.index), session.pane ?? "-", session.sessionID, session.state.rawValue,
         session.commandID ?? "-", session.exitCode.map(String.init) ?? "-"].joined(separator: "\t")
    }

    private static func fail(_ error: Error, json: Bool) -> Never {
        let failure = error as? Failure ?? .transportError
        let message: String
        let code: Int32
        switch failure {
        case .invalidRequest: (code, message) = (2, "Invalid arguments. Run latterm --help.")
        case .missingSession: (code, message) = (2, "Supply --session with an ID from latterm sessions.")
        case .selfWait: (code, message) = (2, "Run wait from another pane to avoid waiting on this command.")
        case .sessionNotFound: (code, message) = (3, "The session is no longer available.")
        case .commandNotFound: (code, message) = (3, "The command is not retained in this session.")
        case .noCommandMarks: (code, message) = (3, "No OSC 133 command marks. Scrollback was not read.")
        case .noCompletedCommand: (code, message) = (3, "No completed command is available.")
        case .noFailedCommand: (code, message) = (3, "No retained command reported a nonzero exit code.")
        case .restricted: (code, message) = (3, "This session is temporarily restricted.")
        case .invalidSnapshot: (code, message) = (2, "Supply two valid screen JSON snapshots from the same session.")
        case .screenTooLarge: (code, message) = (3, "The screen is too large to capture. Resize the pane and try again.")
        case .sessionExited: (code, message) = (3, "The session has exited.")
        case .appNotRunning: (code, message) = (4, "This copy of Latterm is not running.")
        case .ambiguousApp: (code, message) = (4, "Multiple instances of Latterm match this tool.")
        case .automationRequired: (code, message) = (4, "Run latterm authorize to request macOS Automation access.")
        case .automationDenied: (code, message) = (4, "Check Latterm access in System Settings → Privacy & Security → Automation.")
        case .incompatibleVersion: (code, message) = (4, "Use the CLI bundled with a compatible Latterm.")
        case .tooManyObservers: (code, message) = (4, "Too many active observers. Try again later.")
        case .cursorExpired: (code, message) = (3, "History expired. Start a new watch without --since.")
        case .transportError: (code, message) = (4, "Latterm could not answer the query.")
        case .timeout: (code, message) = (124, "Timed out waiting for Latterm.")
        }
        struct Problem: Encodable {
            let formatVersion = LattermQuery.version
            let error: Failure
            let message: String
        }
        let text = json ? try? LattermQuery.jsonString(Problem(error: failure, message: message)) : nil
        FileHandle.standardError.write(Data(((text ?? "latterm: \(message)") + "\n").utf8))
        exit(code)
    }
}
