import Foundation

// MARK: - Identity

struct NightshiftUser: Codable, Hashable, Identifiable {
    let username: String
    let role: String
    /// The Navidrome account an admin picked for this login (server 2.0);
    /// empty means "the one with the same name".
    var navidromeUser: String? = nil

    var id: String { username }
    var isAdmin: Bool { role == "admin" }

    enum CodingKeys: String, CodingKey {
        case username, role
        case navidromeUser = "navidrome_user"
    }
}

/// `/api/me` – everything the UI needs to decide what to show.
struct MeInfo: Codable, Equatable {
    let user: NightshiftUser
    let isAdmin: Bool
    let syncEnabled: Bool
    let navidromeEnabled: Bool
    /// Nightshift 2.0: admins always, users when an admin allowed it. Older
    /// servers do not send it and have no Discover page.
    let discoverAllowed: Bool?
    let nightlySchedule: String?
    let language: String?
    let theme: String?

    enum CodingKeys: String, CodingKey {
        case user
        case isAdmin = "is_admin"
        case syncEnabled = "sync_enabled"
        case navidromeEnabled = "navidrome_enabled"
        case discoverAllowed = "discover_allowed"
        case nightlySchedule = "nightly_schedule"
        case language, theme
    }
}

struct HealthInfo: Codable {
    let status: String
    let configured: Bool
    let version: String?
}

/// `/api/version` – open, so the app can identify a server before signing in.
struct VersionInfo: Codable {
    let name: String?
    let version: String

    /// The oldest server this build understands. Older ones still work, but
    /// share one download log between all users (fixed server-side in 1.3).
    static let minimumSupported = "1.3"

    var isSupported: Bool { Self.compare(version, Self.minimumSupported) >= 0 }

    /// Numeric compare of dot-separated versions: -1, 0 or 1.
    static func compare(_ lhs: String, _ rhs: String) -> Int {
        let l = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let r = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(l.count, r.count) {
            let a = i < l.count ? l[i] : 0
            let b = i < r.count ? r[i] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }
}

struct LoginResponse: Codable {
    let ok: Bool
    let user: NightshiftUser
}

// MARK: - Jobs

/// Every download endpoint answers with a job id and its queue position.
struct JobRef: Codable {
    let jobID: String
    let position: Int
    let trackCount: Int?

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
        case position
        case trackCount = "track_count"
    }
}

/// One server-sent event from `/stream/<job_id>`.
struct JobEvent: Codable {
    let type: String          // status | log | progress | done | error
    let message: String?
    let line: String?
    let progress: Int?
    let current: Int?
    let total: Int?
    let track: String?
    let totalTracks: Int?
    /// A finished Discover playlist names itself, so the app can say it in
    /// its own language instead of showing the server's English message.
    let title: String?
    let count: Int?

    enum CodingKeys: String, CodingKey {
        case type, message, line, progress, current, total, track, title, count
        case totalTracks = "total_tracks"
    }

    var isTerminal: Bool { type == "done" || type == "error" }

    /// The text this event contributes to the visible log, if any.
    var logLine: String? {
        if let line, !line.isEmpty { return line }
        if type == "progress", let track, !track.isEmpty { return "♪ \(track)" }
        if let message, !message.isEmpty { return message }
        return nil
    }
}

/// `/download-log` and `/nightly-log` – lets the UI restore after a cold start.
struct LogState: Codable {
    let log: String
    let mtime: Double
    let finished: Bool
    let failed: Bool
    let running: Bool?

    var isRunning: Bool { running ?? false }
    var lines: [String] {
        log.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }
}

extension LogState {
    /// Track counts read out of the log text.
    ///
    /// While the app polls the log – after a cold start, or when a job was
    /// begun elsewhere – no progress events arrive, so the percentage is
    /// derived the same way the web UI derives it.
    struct Counts {
        let done: Int
        let total: Int

        /// The same 5 … 95 % window the web UI uses, so both agree.
        var fraction: Double { min(0.95, 0.05 + Double(done) / Double(total) * 0.90) }
    }

    var counts: Counts? {
        var total = LogState.number(in: log, pattern: #"\((\d+) tracks\)"#) ?? 0
        if let found = LogState.number(in: log, pattern: #"(\d+) tracks found"#) {
            total = max(total, found)
        }
        guard total > 0 else { return nil }
        let done = LogState.matchCount(in: log, pattern: #"^(✓ |Downloaded |Skipping )"#)
        return Counts(done: min(done, total), total: total)
    }

    private static func number(in text: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let group = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[group])
    }

    private static func matchCount(in text: String, pattern: String) -> Int {
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.anchorsMatchLines]) else { return 0 }
        return regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }
}

struct QueueEntry: Codable, Hashable, Identifiable {
    let jobID: String?
    let label: String

    var id: String { jobID ?? label }

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
        case label
    }
}

struct QueueStatus: Codable, Equatable {
    let running: QueueEntry?
    let pending: [QueueEntry]

    var isEmpty: Bool { running == nil && pending.isEmpty }
    var count: Int { (running == nil ? 0 : 1) + pending.count }
}

struct NightlyStatus: Codable {
    let running: Bool
}

// MARK: - Search

enum SearchEntity: String, CaseIterable, Identifiable {
    case song, album, musicArtist

    var id: String { rawValue }

    var label: String {
        switch self {
        case .song: return NSLocalizedString("Tracks", comment: "")
        case .album: return NSLocalizedString("Albums", comment: "")
        case .musicArtist: return NSLocalizedString("Artists", comment: "")
        }
    }
}

struct SearchResult: Codable, Identifiable, Hashable {
    let kind: String              // track | album | artist
    let itunesID: Int?
    let title: String
    let artist: String
    let album: String?
    let artwork: String?
    let preview: String?
    let durationMS: Int?
    let releaseDate: String?
    let trackCount: Int?
    let genre: String?
    let query: String

    enum CodingKeys: String, CodingKey {
        case kind, title, artist, album, artwork, preview, genre, query
        case itunesID = "id"
        case durationMS = "duration_ms"
        case releaseDate = "release_date"
        case trackCount = "track_count"
    }

    var artworkURL: URL? {
        guard let artwork, !artwork.isEmpty else { return nil }
        return URL(string: artwork)
    }

    var previewURL: URL? {
        guard let preview, !preview.isEmpty else { return nil }
        return URL(string: preview)
    }

    var durationText: String? {
        guard let ms = durationMS, ms > 0 else { return nil }
        let seconds = ms / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    var releaseYear: String? {
        guard let releaseDate, releaseDate.count >= 4 else { return nil }
        return String(releaseDate.prefix(4))
    }

    /// iTunes occasionally omits the id – fall back to the query so SwiftUI
    /// still gets a stable identity.
    var id: String { itunesID.map(String.init) ?? "\(kind):\(query)" }
}

struct SearchResponse: Codable {
    let results: [SearchResult]
    let error: String?
}

// MARK: - Sync registry

struct SyncItem: Codable, Identifiable, Hashable {
    let url: String?
    let source: String            // spotify | soundcloud | youtube
    let name: String
    let file: String?
    let owner: String?
    let isPublic: Bool
    let canRemove: Bool

    enum CodingKeys: String, CodingKey {
        case url, source, name, file, owner
        case isPublic = "public"
        case canRemove = "can_remove"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "spotify"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "?"
        file = try c.decodeIfPresent(String.self, forKey: .file)
        owner = try c.decodeIfPresent(String.self, forKey: .owner)
        isPublic = try c.decodeIfPresent(Bool.self, forKey: .isPublic) ?? true
        canRemove = try c.decodeIfPresent(Bool.self, forKey: .canRemove) ?? false
    }

    var id: String { (url?.isEmpty == false ? url! : nil) ?? file ?? name }

    var sourceLabel: String {
        switch source {
        case "spotify": return "Spotify"
        case "soundcloud": return "SoundCloud"
        case "youtube": return "YouTube"
        default: return source.capitalized
        }
    }

    var sourceSymbol: String {
        switch source {
        case "spotify": return "music.note.list"
        case "soundcloud": return "cloud"
        case "youtube": return "play.rectangle"
        default: return "music.note"
        }
    }
}

struct SyncListResponse: Codable {
    let entries: [SyncItem]
    let enabled: Bool
}

// MARK: - Navidrome

struct NavidromeUser: Codable, Identifiable, Hashable {
    let id: String
    let userName: String
    let name: String
}

struct NavidromeUsersResponse: Codable {
    let users: [NavidromeUser]
    let enabled: Bool
    let error: String?
    /// The Navidrome account belonging to whoever is signed in, when the
    /// server can place them. Nil keeps the picker on "Public".
    let defaultOwner: String?

    enum CodingKeys: String, CodingKey {
        case users, enabled, error
        case defaultOwner = "default_owner"
    }
}

// MARK: - Config

struct UsersResponse: Codable {
    let users: [NightshiftUser]
    /// Navidrome accounts Discover can work with (server 2.0, admins).
    let navidromeAccounts: [String]?

    enum CodingKeys: String, CodingKey {
        case users
        case navidromeAccounts = "navidrome_accounts"
    }
}

/// The config API hands out whatever is in `config.yaml`, so the client keeps
/// it as loosely typed JSON and renders a control per value kind.
enum JSONValue: Codable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Int.self) {
            self = .int(v)
        } else if let v = try? c.decode(Double.self) {
            self = .double(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([JSONValue].self) {
            self = .array(v)
        } else if let v = try? c.decode([String: JSONValue].self) {
            self = .object(v)
        } else {
            throw DecodingError.dataCorruptedError(
                in: c, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    var boolValue: Bool? { if case .bool(let v) = self { return v }; return nil }

    /// Text for a free-form field – numbers included, so one editor covers
    /// strings, ints and doubles.
    var editableText: String {
        switch self {
        case .string(let v): return v
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        case .bool(let v): return v ? "true" : "false"
        case .null: return ""
        case .array, .object: return ""
        }
    }

    var isEditableScalar: Bool {
        switch self {
        case .string, .int, .double, .bool, .null: return true
        case .array, .object: return false
        }
    }

    /// Re-encode edited text in the kind the server originally sent, so an
    /// int stays an int in `config.yaml`.
    func withText(_ text: String) -> JSONValue {
        switch self {
        case .int: return Int(text).map(JSONValue.int) ?? .string(text)
        case .double: return Double(text).map(JSONValue.double) ?? .string(text)
        default: return .string(text)
        }
    }
}

/// How a cookie file is doing.
///
/// The expiry date in the file is a poor warning on its own: one whose login
/// cookie claimed 294 days left was already being turned away after six,
/// because the site revokes sessions long before the stamps run out. The
/// server therefore checks against the site itself and reports `signedIn`.
struct CookieStatus: Decodable, Identifiable, Equatable {
    let kind: String
    let state: String
    let daysLeft: Double?
    let signedIn: Bool?

    var id: String { kind }

    enum CodingKeys: String, CodingKey {
        case kind, state
        case daysLeft = "days_left"
        case signedIn = "signed_in"
    }

    var needsAttention: Bool {
        ["signed_out", "expired", "soon", "missing"].contains(state)
    }

    /// Something is broken now, as opposed to a date approaching.
    var isUrgent: Bool {
        ["signed_out", "expired", "missing"].contains(state)
    }
}

struct CookieStatusResponse: Decodable {
    let cookies: [CookieStatus]
}

// MARK: - Discover (server 2.0)

struct FamilyShare: Codable, Hashable, Identifiable {
    let family: String
    let plays: Int
    let share: Double
    let artists: [String]

    var id: String { family }

    /// Family names are identifiers; the two that are words get translated.
    var displayName: String { Self.display(family) }

    static func display(_ family: String) -> String {
        switch family {
        case "Classical & Film": return NSLocalizedString("Classical & Film", comment: "genre family")
        case "Other": return NSLocalizedString("Other", comment: "genre family")
        default: return family
        }
    }
}

/// `/api/discover/profile` – the listening profile plus what the page needs.
struct DiscoverProfile: Codable, Equatable {
    let user: String
    let profile: [FamilyShare]
    let songs: Int
    let untagged: Int
    let users: [String]
    let maxSongs: Int
    let ai: Bool
    let usageMonth: Double
    let rules: String?
    let admin: Bool?

    enum CodingKeys: String, CodingKey {
        case user, profile, songs, untagged, users, ai, rules, admin
        case maxSongs = "max_songs"
        case usageMonth = "usage_month"
    }

    /// The families a library search is split over: the top twelve, without
    /// the catch-all.
    var splitFamilies: [FamilyShare] {
        Array(profile.filter { $0.family != "Other" }.prefix(12))
    }

    struct SplitShare: Identifiable {
        let family: FamilyShare
        let count: Int
        var id: String { family.family }
    }

    /// Songs per family for `count` - largest remainder, like the server.
    func split(_ count: Int) -> [SplitShare] {
        let fams = splitFamilies
        let total = fams.reduce(0) { $0 + $1.share }
        guard total > 0, count > 0 else { return [] }
        let raw = fams.map { Double(count) * $0.share / total }
        var out = raw.map { Int($0) }
        var rest = count - out.reduce(0, +)
        for i in raw.indices.sorted(by: { raw[$0] - Double(out[$0]) > raw[$1] - Double(out[$1]) })
        where rest > 0 {
            out[i] += 1
            rest -= 1
        }
        return zip(fams, out).filter { $0.1 > 0 }.map { SplitShare(family: $0.0, count: $0.1) }
    }
}

struct DiscoverPick: Codable, Hashable {
    let artist: String
    let title: String
    let family: String?
}

/// The open search or preview of one Navidrome account.
struct ExpandState: Codable, Equatable {
    let running: Bool?
    let user: String?
    let count: Int?
    let picks: [DiscoverPick]?
    let cost: Double?
    let queued: Int?
    let progress: Double?
    let error: String?
    let log: [JSONValue]?

    var isRunning: Bool { running ?? false }

    /// The server logs `{k: key, ...}`; previews from before 2.0 kept text.
    var logLines: [String] {
        (log ?? []).map { entry in
            switch entry {
            case .string(let text):
                return text
            case .object(let fields):
                let key = fields["k"]?.editableText ?? ""
                func v(_ name: String) -> String { fields[name]?.editableText ?? "" }
                switch key {
                case "split":
                    return String(format: NSLocalizedString("Split: %@", comment: "discover log"), v("split"))
                case "artists":
                    return String(format: NSLocalizedString("%@: %@ artists", comment: "discover log"),
                                  FamilyShare.display(v("fam")), v("n"))
                case "none":
                    return String(format: NSLocalizedString("%@: no candidates found", comment: "discover log"),
                                  FamilyShare.display(v("fam")))
                case "chosen":
                    return String(format: NSLocalizedString("%@: %@ of %@ candidates chosen", comment: "discover log"),
                                  FamilyShare.display(v("fam")), v("n"), v("of"))
                case "done":
                    return String(format: NSLocalizedString("Done: %@ suggestions", comment: "discover log"), v("n"))
                case "queued":
                    return String(format: NSLocalizedString("%@ songs found – they are being downloaded now", comment: "discover log"), v("n"))
                default:
                    return key
                }
            default:
                return entry.editableText
            }
        }
    }
}

/// One AI playlist definition (`/api/discover/playlists`).
struct DiscoverPlaylist: Codable, Identifiable, Hashable {
    let id: String
    let kind: String
    let user: String
    let genre: String?
    let prompt: String?
    let title: String?
    let size: Int?
    let schedule: String?
    let lastRun: Double?
    let lastTitle: String?
    let lastCount: Int?
    let lastError: String?
    let lastNote: String?

    enum CodingKeys: String, CodingKey {
        case id, kind, user, genre, prompt, title, size, schedule
        case lastRun = "last_run"
        case lastNote = "last_note"
        case lastTitle = "last_title"
        case lastCount = "last_count"
        case lastError = "last_error"
    }

    var displayTitle: String {
        if let t = lastTitle, !t.isEmpty { return t }
        if let t = title, !t.isEmpty { return t }
        return DiscoverKind(rawValue: kind)?.title ?? kind
    }
}

struct DiscoverPlaylistsResponse: Codable {
    let playlists: [DiscoverPlaylist]
    let noAIKinds: [String]?

    enum CodingKeys: String, CodingKey {
        case playlists
        case noAIKinds = "no_ai_kinds"
    }
}

struct DiscoverPlaylistCreated: Codable {
    let playlist: DiscoverPlaylist
    let jobID: String?

    enum CodingKeys: String, CodingKey {
        case playlist
        case jobID = "job_id"
    }
}

enum DiscoverKind: String, CaseIterable, Identifiable {
    case genre, prompt, monthly, weekly, rediscover, rotation

    var id: String { rawValue }

    /// Built from listening data alone - these work without Claude.
    var needsAI: Bool { self != .rediscover && self != .rotation }

    var title: String {
        switch self {
        case .genre: return NSLocalizedString("Top genre", comment: "playlist kind")
        case .prompt: return NSLocalizedString("Free text", comment: "playlist kind")
        case .monthly: return NSLocalizedString("Monthly mix", comment: "playlist kind")
        case .weekly: return NSLocalizedString("Weekly discoveries", comment: "playlist kind")
        case .rediscover: return NSLocalizedString("Rediscovered", comment: "playlist kind")
        case .rotation: return NSLocalizedString("Heavy rotation", comment: "playlist kind")
        }
    }

    var detail: String {
        switch self {
        case .genre: return NSLocalizedString("Your favourite songs of a genre, plus new ones that fit", comment: "")
        case .prompt: return NSLocalizedString("Describe a mood or occasion", comment: "")
        case .monthly: return NSLocalizedString("Your sound this month, topped up with new songs", comment: "")
        case .weekly: return NSLocalizedString("Only songs you have never played", comment: "")
        case .rediscover: return NSLocalizedString("Old favourites unplayed for 90 days", comment: "")
        case .rotation: return NSLocalizedString("Your top songs of the last 30 days", comment: "")
        }
    }

    var symbol: String {
        switch self {
        case .genre: return "star"
        case .prompt: return "text.quote"
        case .monthly: return "calendar"
        case .weekly: return "sparkles"
        case .rediscover: return "clock.arrow.circlepath"
        case .rotation: return "repeat"
        }
    }

    /// What the web page preselects for the kind.
    var defaultSchedule: String {
        switch self {
        case .monthly: return "monthly"
        case .weekly, .rotation: return "weekly"
        default: return "once"
        }
    }
}

/// A library-growth run: every package of 40 adds to it.
struct DiscoverRun: Codable, Identifiable, Equatable {
    let id: String
    let user: String?
    let account: String?
    let total: Int
    let packages: Int
    let donePackages: Int
    let checked: Int
    let loaded: Int
    let missing: Int
    let finished: Double?
    let currentStarted: Double?
    let packageTimes: [Double]?
    let stalled: Bool?
    let waiting: Bool?

    enum CodingKeys: String, CodingKey {
        case id, user, account, total, packages, checked, loaded, missing, finished, stalled, waiting
        case donePackages = "done_packages"
        case currentStarted = "current_started"
        case packageTimes = "package_times"
    }

    var fraction: Double { total > 0 ? Double(checked) / Double(total) : 0 }
    var isFinished: Bool { finished != nil }
    var isStalled: Bool { stalled ?? false }
    var isWaiting: Bool { waiting ?? false }

    /// When the run should be through, from the average package time.
    var eta: Date? {
        guard !isFinished, !isStalled, !isWaiting,
              let times = packageTimes, !times.isEmpty else { return nil }
        let avg = times.reduce(0, +) / Double(times.count)
        var left = Double(packages - donePackages) * avg
        if let started = currentStarted {
            left -= min(Date().timeIntervalSince1970 - started, avg)
        }
        return Date().addingTimeInterval(max(left, 0))
    }
}

struct DiscoverRunsResponse: Codable {
    let runs: [DiscoverRun]
}

struct DiscoverJobEvents: Codable {
    let events: [JobEvent]
    let gone: Bool?
}

// MARK: - Navidrome playlists (admin, server 1.9)

struct NDPlaylist: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let comment: String
    let ownerId: String
    let ownerName: String
    let isPublic: Bool
    let file: String
    let smart: Bool
    let nightshift: Bool
    let songCount: Int
    let duration: Double
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, name, comment, ownerId, ownerName, file, smart, nightshift,
             songCount, duration, updatedAt
        case isPublic = "public"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        comment = try c.decodeIfPresent(String.self, forKey: .comment) ?? ""
        ownerId = try c.decodeIfPresent(String.self, forKey: .ownerId) ?? ""
        ownerName = try c.decodeIfPresent(String.self, forKey: .ownerName) ?? ""
        isPublic = try c.decodeIfPresent(Bool.self, forKey: .isPublic) ?? false
        file = try c.decodeIfPresent(String.self, forKey: .file) ?? ""
        smart = try c.decodeIfPresent(Bool.self, forKey: .smart) ?? false
        nightshift = try c.decodeIfPresent(Bool.self, forKey: .nightshift) ?? false
        songCount = try c.decodeIfPresent(Int.self, forKey: .songCount) ?? 0
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
    }

    var durationText: String {
        let minutes = Int(duration) / 60
        return minutes >= 60 ? String(format: "%d h %02d min", minutes / 60, minutes % 60)
                             : "\(minutes) min"
    }
}

struct NDPlaylistUser: Codable, Hashable, Identifiable {
    let id: String
    let userName: String
}

struct NDPlaylistsResponse: Codable {
    let playlists: [NDPlaylist]
    let users: [NDPlaylistUser]
}

struct NDPlaylistUpdate: Codable {
    let playlist: NDPlaylist
}

struct NDPlaylistDeleted: Codable {
    let moved: String?
    let error: String?
}
