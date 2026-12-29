import SwiftUI

/// Discover (server 2.0): the listening profile, the rules Claude follows,
/// growing the library, and the AI playlists. The same page as on the web.
struct DiscoverView: View {
    @EnvironmentObject private var session: Session
    @StateObject private var model = DiscoverModel()
    @StateObject private var runs = DiscoverRunsModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let denied = model.denied {
                        ContentUnavailableCompat(title: "Discover",
                                                 message: LocalizedStringKey(denied),
                                                 systemImage: "sparkles")
                    } else if let profile = model.profile {
                        if !profile.ai {
                            InfoBanner(text: profile.admin == true
                                ? NSLocalizedString("Claude is not set up yet. Enter an API key in the settings under “AI (Claude)” and switch it on. Until then only “Rediscovered” and “Heavy rotation” work.", comment: "")
                                : NSLocalizedString("Claude is not set up yet – ask an admin. Until then only “Rediscovered” and “Heavy rotation” work.", comment: ""))
                        }
                        if let error = model.errorMessage {
                            ErrorBanner(message: error) { model.errorMessage = nil }
                        }
                        ProfileCard(profile: profile)
                        RulesCard(rules: model.rules, save: model.saveRules)
                        ExpandCard(model: model, profile: profile)
                        DiscoverRunsCard(runs: runs.runs)
                        PlaylistsCard(model: model, profile: profile)
                        Text(String(format: NSLocalizedString("Claude costs this month: $%.2f", comment: ""),
                                    profile.usageMonth))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else if let error = model.errorMessage {
                        ErrorBanner(message: error) { model.errorMessage = nil }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    }
                }
                .padding(16)
            }
            // Pulling the page down puts the keyboard away, like in Messages.
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Discover")
            .toolbar {
                // The rules are several lines, so return cannot close the
                // keyboard there; this button can, for both text fields.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if let profile = model.profile, profile.users.count > 1 {
                        Menu {
                            Picker("Listening profile of", selection: Binding(
                                get: { model.account ?? profile.user },
                                set: { name in Task { await model.switchAccount(name, session: session) } })) {
                                ForEach(profile.users, id: \.self) { Text($0).tag($0) }
                            }
                        } label: {
                            Label(model.account ?? profile.user, systemImage: "person.crop.circle")
                        }
                    }
                }
            }
            .refreshable {
                await model.load(session: session)
                await runs.load(session: session)
            }
            .task { await model.load(session: session) }
            .task { await runs.watch(session: session) }
        }
    }
}

// MARK: - Model

@MainActor
final class RulesDraft: ObservableObject {
    @Published var text = ""
    @Published var isSaved = false
}

/// How many new songs to ask for.
@MainActor
final class SongWish: ObservableObject {
    @Published var count = 100
}

@MainActor
final class DiscoverModel: ObservableObject {
    @Published private(set) var profile: DiscoverProfile?
    @Published private(set) var expand: ExpandState?
    @Published private(set) var playlists: [DiscoverPlaylist] = []
    @Published var denied: String?
    @Published var errorMessage: String?
    @Published var playlistStatus: String?
    /// What the finger and the keyboard change is kept apart: the page does
    /// not have to be built again for every step and every letter.
    let rules = RulesDraft()
    let wish = SongWish()
    @Published private(set) var account: String?

    private var session: Session?
    private var pollTask: Task<Void, Never>?

    private var client: APIClient? { session?.client }

    func load(session: Session) async {
        self.session = session
        guard let client else { return }
        do {
            let p = try await client.discoverProfile(user: account)
            if profile?.user != p.user { rules.text = p.rules ?? "" }
            if profile != p { profile = p }
            if account != p.user { account = p.user }
            if denied != nil { denied = nil }
            let count = min(max(wish.count, 0), p.maxSongs)
            if wish.count != count { wish.count = count }
        } catch APIError.unauthorized {
            await session.handleUnauthorized()
            return
        } catch let error as APIError where error.code != nil {
            denied = error.localizedDescription
            return
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        async let first: Void = loadExpand()
        async let second: Void = loadPlaylists()
        _ = await (first, second)
    }

    func switchAccount(_ name: String, session: Session) async {
        account = name
        profile = nil
        expand = nil
        await load(session: session)
    }

    // Rules

    func saveRules() async {
        guard let client else { return }
        do {
            rules.text = try await client.saveDiscoverRules(rules.text, user: account)
            rules.isSaved = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // Growing the library

    func loadExpand() async {
        guard let client else { return }
        let state = try? await client.expandState(user: account)
        if state != expand { expand = state }
        if expand?.isRunning == true { pollExpand() }
    }

    private func pollExpand() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self, let client = self.client else { return }
                guard let state = try? await client.expandState(user: self.account) else { continue }
                if state != self.expand { self.expand = state }
                if !state.isRunning { return }
            }
        }
    }

    func startExpand() async {
        guard let client else { return }
        do {
            try await client.startExpand(count: wish.count, user: account)
            await loadExpand()
            pollExpand()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func drop(_ index: Int) async {
        guard let client else { return }
        try? await client.dropPick(index: index, user: account)
        await loadExpand()
    }

    func confirm() async {
        guard let client else { return }
        do {
            try await client.confirmExpand(user: account)
            await loadExpand()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // Playlists

    func loadPlaylists() async {
        guard let client else { return }
        if let res = try? await client.discoverPlaylists(user: account), res.playlists != playlists {
            playlists = res.playlists
        }
    }

    func create(kind: DiscoverKind, genre: String, prompt: String, size: Int, schedule: String) async {
        guard let client else { return }
        // Title and description land in Navidrome in this language.
        let lang = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        do {
            let res = try await client.createDiscoverPlaylist(
                kind: kind.rawValue, genre: genre, prompt: prompt, size: size,
                schedule: schedule, user: account, lang: lang)
            playlistStatus = NSLocalizedString("Building …", comment: "")
            await loadPlaylists()
            if let job = res.jobID { await follow(job) }
        } catch {
            playlistStatus = "⚠ " + error.localizedDescription
        }
    }

    func rebuild(_ playlist: DiscoverPlaylist) async {
        guard let client else { return }
        do {
            let job = try await client.rebuildDiscoverPlaylist(id: playlist.id)
            playlistStatus = NSLocalizedString("Building …", comment: "")
            await follow(job.jobID)
        } catch {
            playlistStatus = "⚠ " + error.localizedDescription
        }
    }

    func setSchedule(_ playlist: DiscoverPlaylist, _ schedule: String) async {
        try? await client?.updateDiscoverPlaylist(id: playlist.id, schedule: schedule)
        await loadPlaylists()
    }

    func delete(_ playlist: DiscoverPlaylist) async {
        try? await client?.deleteDiscoverPlaylist(id: playlist.id)
        await loadPlaylists()
    }

    /// The playlist is built in the queue; its events say when it is done.
    private func follow(_ jobID: String) async {
        guard let client else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let res = try? await client.discoverJob(jobID) else { continue }
            for event in res.events {
                if event.type == "done" {
                    if let title = event.title {
                        playlistStatus = "✓ " + String(
                            format: NSLocalizedString("“%@”: %d songs", comment: ""),
                            title, event.count ?? 0)
                    } else {
                        playlistStatus = "✓ " + (event.message ?? "")
                    }
                    await loadPlaylists()
                    return
                }
                if event.type == "error" {
                    playlistStatus = "⚠ " + (event.message ?? "")
                    await loadPlaylists()
                    return
                }
            }
            if res.gone == true {
                await loadPlaylists()
                return
            }
        }
    }
}

// MARK: - Cards

private struct Card<Content: View>: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct InfoBanner: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(.tint)
            Text(text).font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct ProfileCard: View {
    let profile: DiscoverProfile

    var body: some View {
        Card(title: "Your listening profile") {
            let top = Array(profile.profile.prefix(12))
            let maxShare = top.first?.share ?? 1
            VStack(alignment: .leading, spacing: 10) {
                ForEach(top) { fam in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(fam.displayName).font(.subheadline)
                            Spacer()
                            Text(String(format: "%.1f %%", fam.share * 100))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ZStack {
                            Capsule().fill(Color.primary.opacity(0.08))
                            ShareBar(share: fam.share / max(maxShare, 0.0001)).fill(Color.accentColor)
                        }
                        .frame(height: 6)
                        if !fam.artists.isEmpty {
                            Text(fam.artists.prefix(5).joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            Text(String(format: NSLocalizedString("Plays per genre family · %d songs in the library, %d of them still without a genre", comment: ""),
                        profile.songs, profile.untagged))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct RulesCard: View {
    @ObservedObject var rules: RulesDraft
    let save: () async -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Card(title: "Your rules",
             subtitle: "Claude follows them for every selection: new songs for the library and every playlist Claude puts together.") {
            ZStack(alignment: .topLeading) {
                if rules.text.isEmpty {
                    Text("e.g. no carnival or schlager songs, German songs only now and then")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                }
                TextEditor(text: $rules.text)
                    .focused($focused)
                    .frame(minHeight: 80)
                    .scrollContentBackground(.hidden)
                    .onChange(of: rules.text) { _ in if rules.isSaved { rules.isSaved = false } }
            }
            .padding(6)
            .background(Color(.tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                Button("Save") {
                    focused = false
                    Task { await save() }
                }
                .buttonStyle(.borderedProminent)
                if rules.isSaved {
                    Label("Saved", systemImage: "checkmark")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
    }
}

private struct ExpandCard: View {
    @ObservedObject var model: DiscoverModel
    let profile: DiscoverProfile

    var body: some View {
        Card(title: "Grow the library",
             subtitle: "Choose how many new songs to add. They are split by your genre shares, download in the background and stay in the library for good.") {
            WishPicker(wish: model.wish, profile: profile,
                       isRunning: model.expand?.isRunning == true, start: model.startExpand)

            if let state = model.expand {
                ExpandStatus(model: model, state: state)
            }
        }
    }
}

/// The slider and what follows it.
private struct WishPicker: View {
    @ObservedObject var wish: SongWish
    let profile: DiscoverProfile
    let isRunning: Bool
    let start: () async -> Void

    private var step: Int { profile.maxSongs > 1000 ? 50 : 10 }

    var body: some View {
        HStack {
            Slider(value: Binding(get: { Double(wish.count) },
                                  // The slider reports every move, also within a step.
                                  set: { if Int($0) != wish.count { wish.count = Int($0) } }),
                   in: 0...Double(max(profile.maxSongs, step)),
                   step: Double(step))
            Text("\(wish.count)")
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.tint)
                .frame(minWidth: 60, alignment: .trailing)
        }

        FlowLayout(spacing: 6) {
            ForEach(profile.split(wish.count)) { entry in
                (Text("\(entry.count) ").bold() + Text(entry.family.displayName))
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }
        }

        Button {
            Task { await start() }
        } label: {
            Label("Get new songs", systemImage: "sparkle.magnifyingglass")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .disabled(wish.count == 0 || !profile.ai || isRunning)
    }
}

private struct ExpandStatus: View {
    @ObservedObject var model: DiscoverModel
    let state: ExpandState

    var body: some View {
        if state.isRunning {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Searching – Deezer suggests, Claude chooses …")
                        .font(.subheadline)
                    Spacer()
                    Text("\(Int(((state.progress ?? 0) * 100).rounded())) %")
                        .font(.caption.monospacedDigit())
                }
                ProgressView(value: state.progress ?? 0)
                log
            }
        } else if let error = state.error, !error.isEmpty {
            ErrorBanner(message: error)
        } else if let picks = state.picks, !picks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(format: NSLocalizedString("%d suggestions (Claude: $%.2f). Remove what you don't want, then load.", comment: ""),
                            picks.count, state.cost ?? 0))
                    .font(.subheadline)
                Button {
                    Task { await model.confirm() }
                } label: {
                    Label("Load all", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(picks.enumerated()), id: \.offset) { index, pick in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(pick.artist) – \(pick.title)")
                                    .font(.footnote)
                                    .lineLimit(1)
                                if let fam = pick.family {
                                    Text(FamilyShare.display(fam))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button {
                                Task { await model.drop(index) }
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Remove"))
                        }
                        .padding(.vertical, 6)
                        Divider()
                    }
                }
            }
        } else if let queued = state.queued, queued > 0 {
            Text(String(format: NSLocalizedString("%d songs are in the download queue – see “Downloads” for progress.", comment: ""),
                        queued))
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if !state.logLines.isEmpty {
            log
        }
    }

    private var log: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(state.logLines.suffix(8).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlaylistsCard: View {
    @ObservedObject var model: DiscoverModel
    let profile: DiscoverProfile

    @State private var kind: DiscoverKind?
    @State private var genre = ""
    @State private var prompt = ""
    @FocusState private var promptFocused: Bool
    @State private var size = 50
    @State private var schedule = "once"
    @State private var deleting: DiscoverPlaylist?

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        Card(title: "AI playlists") {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(DiscoverKind.allCases) { k in
                    Button {
                        kind = k
                        schedule = k.defaultSchedule
                        if genre.isEmpty { genre = profile.splitFamilies.first?.family ?? "" }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(k.title, systemImage: k.symbol)
                                .font(.subheadline.weight(.semibold))
                            Text(k.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                        .padding(10)
                        .background(Color(.tertiarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(kind == k ? Color.accentColor : .clear, lineWidth: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .opacity(!profile.ai && k.needsAI ? 0.5 : 1)
                }
            }

            if let kind {
                form(kind)
            }

            if let status = model.playlistStatus {
                Text(status).font(.footnote).foregroundStyle(.secondary)
            }

            if !model.playlists.isEmpty {
                Divider()
                ForEach(model.playlists) { pl in
                    row(pl)
                    Divider()
                }
            }
        }
        .confirmationDialog(
            String(format: NSLocalizedString("Delete playlist “%@”?", comment: ""), deleting?.displayTitle ?? ""),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let pl = deleting { Task { await model.delete(pl) } }
                deleting = nil
            }
        }
    }

    @ViewBuilder private func form(_ kind: DiscoverKind) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if kind == .genre {
                Picker("Genre", selection: $genre) {
                    ForEach(profile.splitFamilies) { Text($0.displayName).tag($0.family) }
                }
            }
            if kind == .prompt {
                TextField("e.g. Sunday morning, calm, a bit of jazz", text: $prompt, axis: .vertical)
                    .lineLimit(1...3)
                    .focused($promptFocused)
                    .submitLabel(.done)
                    // A field that wraps takes return as a new line; the
                    // description is one sentence, so return closes it instead.
                    .onChange(of: prompt) { text in
                        guard text.contains("\n") else { return }
                        prompt = text.replacingOccurrences(of: "\n", with: "")
                        promptFocused = false
                    }
                    .padding(10)
                    .background(Color(.tertiarySystemFill))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Stepper(value: $size, in: 10...300, step: 10) {
                Text(String(format: NSLocalizedString("%d songs", comment: ""), size))
            }
            Picker("Refresh", selection: $schedule) {
                Text("Once").tag("once")
                Text("Every week").tag("weekly")
                Text("Every month").tag("monthly")
            }
            Button {
                promptFocused = false
                let k = kind, g = genre, p = prompt, n = size, s = schedule
                Task { await model.create(kind: k, genre: g, prompt: p, size: n, schedule: s) }
            } label: {
                Label("Create playlist", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .disabled((kind.needsAI && !profile.ai)
                      || (kind == .prompt && prompt.trimmingCharacters(in: .whitespaces).isEmpty))
        }
    }

    private func row(_ pl: DiscoverPlaylist) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pl.displayTitle).font(.subheadline.weight(.medium))
                    Text(info(pl))
                        .font(.caption)
                        .foregroundStyle(pl.lastError == nil ? Color.secondary : Color.red)
                    if let note = pl.lastNote, !note.isEmpty, pl.lastError == nil {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
                Spacer()
            }
            HStack {
                Menu {
                    ForEach(["once", "weekly", "monthly"], id: \.self) { value in
                        Button {
                            Task { await model.setSchedule(pl, value) }
                        } label: {
                            if pl.schedule == value {
                                Label(scheduleName(value), systemImage: "checkmark")
                            } else {
                                Text(scheduleName(value))
                            }
                        }
                    }
                } label: {
                    Label(scheduleName(pl.schedule ?? "once"), systemImage: "calendar")
                        .font(.caption)
                }
                Spacer()
                Button {
                    Task { await model.rebuild(pl) }
                } label: {
                    Label("Rebuild", systemImage: "arrow.clockwise").font(.caption)
                }
                .buttonStyle(.bordered)
                .disabled(!profile.ai && (DiscoverKind(rawValue: pl.kind)?.needsAI ?? true))
                Button(role: .destructive) {
                    deleting = pl
                } label: {
                    Image(systemName: "trash").font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 4)
    }

    private func info(_ pl: DiscoverPlaylist) -> String {
        if let error = pl.lastError, !error.isEmpty { return "⚠ " + error }
        guard let run = pl.lastRun, run > 0 else {
            return NSLocalizedString("waiting for its first run", comment: "")
        }
        let when = Date(timeIntervalSince1970: run).formatted(date: .abbreviated, time: .shortened)
        if let n = pl.lastCount, n > 0 {
            return String(format: NSLocalizedString("%d songs · %@", comment: ""), n, when)
        }
        return when
    }

    private func scheduleName(_ value: String) -> String {
        switch value {
        case "weekly": return NSLocalizedString("Every week", comment: "")
        case "monthly": return NSLocalizedString("Every month", comment: "")
        default: return NSLocalizedString("Once", comment: "")
        }
    }
}

/// Chips that wrap onto the next line – iOS 16 has no flow layout of its own.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    /// Each chip is measured once, however often the layout is asked.
    func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for size in cache {
            if x > 0 && x + size.width > width {
                y += row + spacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for (view, size) in zip(subviews, cache) {
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
