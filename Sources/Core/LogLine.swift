import Foundation

/// How a log line reads at a glance.
///
/// A track the catalogue does not have is an outcome, not a failure; counting
/// it as an error made a finished run look broken. The three cases here match
/// what the web interface shows, so the same run does not describe itself
/// differently depending on where it is watched.
enum LogKind {
    case ok, warning, error, plain

    static func of(_ line: String) -> LogKind {
        let lower = line.lowercased()
        if line.hasPrefix("=== DONE") || line.hasPrefix("✓") { return .ok }
        if lower.contains("no results found") || lower.contains("lookuperror")
            || lower.contains("could not be downloaded") { return .warning }
        if isCount(line) || isRecovery(line) { return .plain }
        // Plain "error" also hides inside words that mean nothing here:
        // a track by "Absolute Terror" turned a clean run red, and the
        // server then repeated the invented entry in its closing summary,
        // so one line was counted three times. The word boundary rules
        // those out; the second test puts back the compound exception
        // names it would otherwise lose (HTTPError, ConnectionError).
        if line.hasPrefix("=== FAILED") || line.contains("✗") || line.contains("⚠") { return .error }
        if lower.contains("error") || lower.contains("failed"),
           problemWord.matches(line) || compoundError.matches(line) { return .error }
        if lower.contains("downloaded") { return .ok }
        return .plain
    }

    private static let problemWord = Pattern(#"\b(?:error|failed)"#, ignoringCase: true)
    private static let compoundError = Pattern(#"[A-Za-z]Error\b"#)
    private static let retrying = Pattern(#"retrying (those )?with(out)? cookies"#, ignoringCase: true)
    private static let attempt = Pattern(#"attempt \d+ (failed|/)"#, ignoringCase: true)

    /// A run repairing itself is not a failure: the cookie fallback
    /// ("⚠ 40 track(s) refused while signed in – retrying without cookies",
    /// since 2.0 "↻ … retrying those with cookies"), an attempt that is about
    /// to be retried, and the framed traceback spotDL passes through from a
    /// failed child. The server leaves these out of its error count; counting
    /// them here made a run that fetched every track say "1 error" on the
    /// phone but not in the browser.
    private static func isRecovery(_ line: String) -> Bool {
        let body = LogLine.body(line)
        if let first = body.first, "|│╰╭┌└─❱".contains(first) { return true }
        let text = String(body)
        return text.hasPrefix("↻") || retrying.matches(text) || attempt.matches(text)
    }

    /// `[2026-08-29 03:11:28]   Playlists failed:     0` — a closing statistic.
    ///
    /// The word "failed" makes such a line look like a failure while it is
    /// only a count, so it is recognised by its shape instead: a short label,
    /// a colon, a number, nothing else. The timestamp the server writes in
    /// front carries colons of its own and has to go first, or the shape never
    /// matches.
    private static func isCount(_ line: String) -> Bool {
        let body = LogLine.body(line, skipping: " \t•-")
        guard let colon = body.firstIndex(of: ":") else { return false }
        let label = body[..<colon]
        guard !label.isEmpty, label.count <= 40 else { return false }
        let value = body[body.index(after: colon)...]
            .trimmingCharacters(in: .whitespaces)
        return !value.isEmpty && value.allSatisfy(\.isNumber)
    }
}

/// A regular expression that is only built once.
private struct Pattern {
    private let regex: NSRegularExpression?

    init(_ pattern: String, ignoringCase: Bool = false) {
        regex = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? .caseInsensitive : [])
    }

    func matches(_ text: String) -> Bool {
        regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// A line of a log, read once when it arrives instead of every time it is
/// drawn or counted.
struct LogLine: Identifiable {
    /// Counts up over the whole log, so a line keeps its place on screen when
    /// the oldest ones are dropped.
    let id: Int
    let text: String
    let kind: LogKind
    /// A headline of the server's own ("=== DONE", "━━━"), quieter than the rest.
    let isRule: Bool
    /// Repeats what was said before, so it is not counted again.
    fileprivate let isSummary: Bool
    /// The number the server itself states, where this line does.
    fileprivate let statedErrors: Int?
    fileprivate let statedMissing: Int?

    init(id: Int, text: String) {
        self.id = id
        self.text = text
        kind = LogKind.of(text)
        isRule = text.hasPrefix("===") || text.hasPrefix("━")
        isSummary = Self.body(text).first == "\u{2022}"
            || text.contains("Errors in this run") || text.contains("Not found (")
        statedErrors = Self.total(text, after: "Errors in this run")
        statedMissing = Self.total(text, after: "Not found")
    }

    /// The line without the timestamp the server writes in front.
    fileprivate static func body(_ line: String, skipping: String = " \t") -> Substring {
        let body = Substring(line).drop { skipping.contains($0) }
        guard body.first == "[", let close = body.firstIndex(of: "]") else { return body }
        return body[body.index(after: close)...].drop { $0 == " " }
    }

    /// "Errors in this run (N):" – N.
    private static func total(_ line: String, after marker: String) -> Int? {
        guard let found = line.range(of: marker) else { return nil }
        let rest = line[found.upperBound...]
        guard let open = rest.firstIndex(of: "("),
              let close = rest.firstIndex(of: ")"), open < close else { return nil }
        return Int(rest[rest.index(after: open)..<close])
    }
}

/// What went wrong in a run.
///
/// A run closes with "Errors in this run (N):" and repeats every entry as a
/// bullet underneath. Counting coloured lines therefore counts one failure
/// three times – where it happened, in the heading, in the bullet. Where the
/// server states a number, that number wins; the tally is only a fallback for
/// a run still in progress.
struct LogTally: Equatable {
    var errors = 0
    var missing = 0

    init() {}

    init(_ lines: [LogLine]) {
        var statedErrors: Int?, statedMissing: Int?
        for line in lines {
            if !line.isSummary {
                if line.kind == .error { errors += 1 }
                if line.kind == .warning { missing += 1 }
            }
            statedErrors = line.statedErrors ?? statedErrors
            statedMissing = line.statedMissing ?? statedMissing
        }
        errors = statedErrors ?? errors
        missing = statedMissing ?? missing
    }
}
