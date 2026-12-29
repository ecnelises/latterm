import Foundation

/// Immutable rows from a capture or comparison. Filtering and selecting hints
/// always refer back to the same zero-based indices, even after a new query.
struct CommandOutputModel: Sendable {
    enum Source: String, Sendable, Encodable {
        case command, scrollback
    }

    enum Scope: Int, Sendable {
        case all, errors, warnings
    }

    struct Location: Equatable, Sendable, Encodable {
        let path: String
        let line: Int
        let column: Int?
    }

    struct Line: Sendable {
        enum Change: Sendable { case added, removed }

        let number: Int
        let text: String
        let severity: Scope
        fileprivate(set) var location: Location?
        var change: Change?

        var copyText: String {
            switch change {
            case .added: return "+ " + text
            case .removed: return "- " + text
            case nil: return text
            }
        }
    }

    struct Counts: Sendable {
        var total = 0
        var errors = 0
        var warnings = 0

        mutating func include(_ severity: Scope) {
            total += 1
            switch severity {
            case .errors: errors += 1
            case .warnings: warnings += 1
            case .all: break
            }
        }
    }

    let source: Source
    let lines: [Line]
    let counts: Counts
    let additions: Counts

    init(text: String, source: Source = .command) {
        var rows = [Line]()
        // Preserve intervening blank lines. A final line terminator does
        // not start another row. Swift treats CRLF as one character.
        for part in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            where part.startIndex != text.endIndex {
            let original = String(part)
            // JSON dumps and minified assets can occupy a single huge line.
            // Bound diagnostic parsing without shortening the searchable text.
            let header = original.utf8.count <= 4096 ? original : String(decoding: original.utf8.prefix(4096), as: UTF8.self)
            let range = NSRange(location: 0, length: header.utf16.count)
            let severity = Self.severity(in: header, range: range)
            let location = Self.location(in: header, range: range)
            // rustc puts the source location on the next line. Keep the
            // diagnostic actionable even when the arrow is filtered out.
            if let location, header.drop(while: \.isWhitespace).hasPrefix("-->"),
               let previous = rows.last, previous.severity != .all, previous.location == nil {
                rows[rows.count - 1].location = location
            }
            rows.append(Line(number: rows.count + 1, text: original, severity: severity, location: location))
        }
        self.init(lines: rows, source: source)
    }

    init(lines: [Line], source: Source) {
        self.source = source
        self.lines = lines
        var all = Counts()
        var added = Counts()
        for line in lines {
            all.include(line.severity)
            if line.change == .added { added.include(line.severity) }
        }
        counts = all
        additions = added
    }

    func filtered(scope: Scope, query: String, addedOnly: Bool = false) -> [Int] {
        lines.indices.filter { index in
            let line = lines[index]
            return (!addedOnly || line.change == .added) &&
                (scope == .all || line.severity == scope) &&
                (query.isEmpty || line.text.range(of: query, options: .caseInsensitive) != nil)
        }
    }

    /// Expand matches in the original output, merging overlapping ranges in line order.
    func includingContext(_ count: Int, around indices: [Int]) -> [Int] {
        let radius = max(0, count)
        var expanded = IndexSet()
        for index in indices where lines.indices.contains(index) {
            let before = min(radius, index)
            let after = min(radius, lines.count - index - 1)
            expanded.insert(integersIn: (index - before)...(index + after))
        }
        return Array(expanded)
    }

    // Match a diagnostic label, not incidental words such as “no errors”.
    // Prefer the first label when a warning discusses an error or vice versa.
    private static let diagnostic = try! NSRegularExpression(pattern: #"""
        (?:^|[\s\[(:|])(
          (?: (?i:warn(?:ing)?|err(?:or)?|fatal|panic|failed|failure|exception)
             | [a-zA-Z_][a-zA-Z_0-9]{0,63}(?:Error|Warning|Exception)
          ) (?=[:!\]\[]|\h+[A-Z]+\d+:)
          | (?:WARN(?:ING)?|ERR(?:OR)?|FATAL|FAILED|PANIC) (?=\s|$)
        )
        """#, options: .allowCommentsAndWhitespace)

    private static func severity(in text: String, range: NSRange) -> Scope {
        guard let match = diagnostic.firstMatch(in: text, range: range),
              let token = Range(match.range(at: 1), in: text) else { return .all }
        let level = text[token].lowercased()
        return level == "warn" || level.hasSuffix("warning") ? .warnings : .errors
    }

    // Compiler diagnostics, Rust source arrows, JS frames and Python tracebacks.
    // Location parsing is purely syntactic. It never probes the filesystem.
    private static let source = try! NSRegularExpression(pattern: #"""
        ^\h*+(?:(?:-->|:::|File)\h++|at\h++(?:[^()]*+\()?)?
        ["']?([^:\r\n<>|]+?)["']?(?::|,\h++line\h++)([0-9]+)(?::([0-9]+))?
        (?=$|:(?![0-9])|[\s,)\]])
        """#, options: .allowCommentsAndWhitespace)

    private static func location(in text: String, range: NSRange) -> Location? {
        guard text.contains(":") || text.contains(", line "),
              let match = source.firstMatch(in: text, range: range),
              let pathRange = Range(match.range(at: 1), in: text),
              let lineRange = Range(match.range(at: 2), in: text),
              let line = Int(text[lineRange]), line > 0 else { return nil }
        let path = String(text[pathRange])
        // Avoid interpreting timestamps and host:port pairs as file hints.
        guard path.rangeOfCharacter(from: .controlCharacters) == nil,
              !path.hasPrefix("//"), !path.hasPrefix("-"),
              path.contains("/") || path == "Makefile" ||
              (path.contains(".") && path.last?.isLetter == true) else { return nil }
        var column: Int?
        if let columnRange = Range(match.range(at: 3), in: text) {
            guard let value = Int(text[columnRange]), value > 0 else { return nil }
            column = value
        }
        return Location(path: path, line: line, column: column)
    }

    private static let excerptLimit = 16 * 1024

    /// The caller opts into including the command. Neither format adds
    /// unselected surrounding lines, even when the excerpt is very short.
    func excerpt(indices: [Int], command: String?, exitCode: Int?, truncated: Bool) -> String {
        let marker = "[truncated]"
        let limit = Self.excerptLimit - marker.utf8.count - 1
        let title = command.map { Self.prefix($0, bytes: 1024) }
        var clipped = truncated || title != command
        var output = title.map { "$ \($0)\n" } ?? ""
        if source == .scrollback { output += "Scrollback (no command marks)\n" }
        if let exitCode { output += "Exit code \(exitCode)\n" }
        for index in indices where lines.indices.contains(index) {
            let row = lines[index]
            let label = "\(row.number) | "
            let remaining = limit - output.utf8.count - label.utf8.count - 1
            guard remaining > 0 else {
                clipped = true
                break
            }
            output += label + Self.prefix(row.text, bytes: remaining) + "\n"
            if row.text.utf8.count > remaining {
                clipped = true
                break
            }
        }
        if clipped { output += marker + "\n" }
        return output
    }

    private struct JSONExcerpt: Encodable {
        struct Row: Encodable {
            let number: Int
            var text: String
            let severity: String
            let location: Location?

            init(_ line: Line) {
                number = line.number
                text = line.text
                location = line.location
                switch line.severity {
                case .all: severity = "text"
                case .errors: severity = "error"
                case .warnings: severity = "warning"
                }
            }
        }

        let formatVersion = 1
        let source: Source
        let sessionID: String?
        let commandID: String?
        // Filtering or selecting a subset is intentional. Reserve “truncated”
        // for data lost at the screen or excerpt budget limits.
        let capturedLineCount: Int
        let command: String?
        let exitCode: Int?
        var truncated: Bool
        var lines = [Row]()
    }

    func jsonExcerpt(indices: [Int], command: String?, exitCode: Int?, truncated: Bool,
                     sessionID: String? = nil, commandID: String? = nil) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let title = command.map { Self.prefix($0, bytes: 1024) }
        var payload = JSONExcerpt(source: source, sessionID: sessionID, commandID: commandID,
                                  capturedLineCount: lines.count, command: title,
                                  exitCode: exitCode, truncated: truncated || title != command)
        let fallback = #"{"formatVersion":1,"source":"\#(source.rawValue)","capturedLineCount":\#(lines.count),"truncated":true,"lines":[]}"#
        do {
            // Account for actual JSON escaping. Changing false to true saves
            // a byte, so the initial empty envelope is a safe upper bound.
            var remaining = Self.excerptLimit - (try encoder.encode(payload).count)
            guard remaining >= 0 else { return fallback }
            for index in indices where lines.indices.contains(index) {
                var row = JSONExcerpt.Row(lines[index])
                if !payload.lines.isEmpty { remaining -= 1 } // comma
                if row.text.utf8.count > remaining {
                    payload.truncated = true
                    guard payload.lines.isEmpty else { break }
                    row.text = Self.prefix(row.text, bytes: remaining)
                }
                var size = try encoder.encode(row).count
                if size > remaining {
                    payload.truncated = true
                    // Retain a preview even if the very first row is enormous.
                    if payload.lines.isEmpty {
                        while !row.text.isEmpty && size > remaining {
                            let count = row.text.utf8.count
                            row.text = Self.prefix(row.text, bytes: max(count / 2, count - (size - remaining)))
                            size = try encoder.encode(row).count
                        }
                        if size <= remaining { payload.lines.append(row) }
                    }
                    break
                }
                payload.lines.append(row)
                remaining -= size
            }
            // Prefer a readable preview when it fits without dropping lines.
            encoder.outputFormatting.insert(.prettyPrinted)
            let pretty = try encoder.encode(payload)
            if pretty.count <= Self.excerptLimit { return String(decoding: pretty, as: UTF8.self) }
            encoder.outputFormatting.remove(.prettyPrinted)
            return String(decoding: try encoder.encode(payload), as: UTF8.self)
        } catch {
            return fallback
        }
    }

    private static func prefix(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var prefix = text.utf8.prefix(max(0, bytes))
        // At most three trailing bytes can belong to an incomplete scalar.
        while !prefix.isEmpty {
            if let value = String(bytes: prefix, encoding: .utf8) { return value }
            prefix = prefix.dropLast()
        }
        return ""
    }
}
