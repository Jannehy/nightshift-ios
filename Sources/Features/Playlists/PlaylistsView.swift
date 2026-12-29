import SwiftUI

/// One tab for both kinds of playlists: the ones Nightshift keeps in sync, and
/// - for admins - every playlist in Navidrome. Navidrome's own web interface
/// does not save changes from Safari on iOS, which is why the manager exists.
struct PlaylistsView: View {
    @EnvironmentObject private var session: Session
    @State private var segment: Segment = .sync

    enum Segment: Hashable { case sync, navidrome }

    private var showsManager: Bool { session.isAdmin && session.navidromeEnabled }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showsManager && session.syncEnabled {
                    Picker("Playlists", selection: $segment) {
                        Text("Sync").tag(Segment.sync)
                        Text("Navidrome").tag(Segment.navidrome)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                }
                switch effective {
                case .sync: SyncView()
                case .navidrome: NavidromePlaylistsView()
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Playlists")
        }
    }

    private var effective: Segment {
        if !session.syncEnabled { return .navidrome }
        if !showsManager { return .sync }
        return segment
    }
}

// MARK: - Navidrome playlists

@MainActor
final class NDPlaylistsModel: ObservableObject {
    @Published private(set) var playlists: [NDPlaylist] = []
    @Published private(set) var users: [NDPlaylistUser] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var toast: String?

    func load(session: Session) async {
        guard let client = session.client else { return }
        // With a list on screen nothing shows it.
        if playlists.isEmpty { isLoading = true }
        defer { if isLoading { isLoading = false } }
        do {
            let res = try await client.ndPlaylists()
            if res.playlists != playlists { playlists = res.playlists }
            if res.users != users { users = res.users }
        } catch APIError.unauthorized {
            await session.handleUnauthorized()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Every change goes out at once, like on the web page.
    @discardableResult
    func update(_ playlist: NDPlaylist, fields: [String: Any], session: Session) async -> Bool {
        guard let client = session.client else { return false }
        do {
            let updated = try await client.updateNDPlaylist(id: playlist.id, fields: fields)
            if let i = playlists.firstIndex(where: { $0.id == playlist.id }) {
                playlists[i] = updated
            }
            if fields.count == 1, fields["public"] != nil {
                toast = NSLocalizedString(updated.isPublic ? "Now public" : "Now private", comment: "")
            } else {
                toast = NSLocalizedString("Saved", comment: "")
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func delete(_ playlist: NDPlaylist, removeFile: Bool, session: Session) async -> Bool {
        guard let client = session.client else { return false }
        do {
            let res = try await client.deleteNDPlaylist(id: playlist.id, removeFile: removeFile)
            playlists.removeAll { $0.id == playlist.id }
            if let error = res.error { errorMessage = error }
            else { toast = NSLocalizedString("Playlist deleted", comment: "") }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

struct NavidromePlaylistsView: View {
    @EnvironmentObject private var session: Session
    @StateObject private var model = NDPlaylistsModel()
    @State private var query = ""
    @State private var ownerFilter = ""
    @State private var editing: NDPlaylist?

    private var shown: [NDPlaylist] {
        model.playlists.filter { pl in
            (ownerFilter.isEmpty || pl.ownerId == ownerFilter)
                && (query.isEmpty
                    || pl.name.localizedCaseInsensitiveContains(query)
                    || pl.ownerName.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Not .searchable: that puts the field into the navigation bar,
            // above the Sync | Navidrome switch, and pushes the switch down.
            SearchField(text: $query, prompt: "Search playlists")
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            list
        }
    }

    private var list: some View {
        let shown = shown
        return List {
            if let error = model.errorMessage {
                Section { ErrorBanner(message: error) { model.errorMessage = nil } }
            }
            Section {
                ForEach(shown) { pl in
                    Button { editing = pl } label: { row(pl) }
                        .buttonStyle(.plain)
                }
            } header: {
                HStack {
                    Text(String(format: NSLocalizedString("%d playlists", comment: ""), shown.count))
                    Spacer()
                    Menu {
                        Picker("Owner", selection: $ownerFilter) {
                            Text("All owners").tag("")
                            ForEach(model.users) { Text($0.userName).tag($0.id) }
                        }
                    } label: {
                        Label(ownerFilter.isEmpty
                              ? NSLocalizedString("All owners", comment: "")
                              : model.users.first { $0.id == ownerFilter }?.userName ?? "",
                              systemImage: "line.3.horizontal.decrease.circle")
                            .font(.caption)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .roundedListTop()
        .overlay {
            if model.isLoading && model.playlists.isEmpty { ProgressView() }
        }
        .refreshable { await model.load(session: session) }
        .task { await model.load(session: session) }
        .toast($model.toast)
        .sheet(item: $editing) { pl in
            NDPlaylistEditor(playlist: pl, users: model.users, model: model)
                .environmentObject(session)
        }
    }

    private func row(_ pl: NDPlaylist) -> some View {
        HStack(spacing: 12) {
            PlaylistCover(playlist: pl)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(pl.name).lineLimit(1)
                    if pl.nightshift {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.caption2).foregroundStyle(.tint)
                    }
                    if pl.smart {
                        Image(systemName: "wand.and.stars")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(verbatim: "\(pl.ownerName) · \(String(format: NSLocalizedString("%d songs", comment: ""), pl.songCount)) · \(pl.durationText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            // The state under the switch says what the switch is for.
            VStack(spacing: 3) {
                Toggle("Public", isOn: Binding(
                    get: { pl.isPublic },
                    set: { value in
                        Task { await model.update(pl, fields: ["public": value], session: session) }
                    }))
                    .labelsHidden()
                Text(pl.isPublic ? "Public" : "Private")
                    .font(.caption2)
                    .foregroundStyle(pl.isPublic ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
        }
        .contentShape(Rectangle())
    }
}

/// The list scrolls under a straight edge below the switch and the search
/// field. This rounds that edge like the sections' own corners, so a row
/// scrolled half out of view still ends in a card shape. Only the top strip is
/// cut to the section width; below it the mask is full width (scroll
/// indicator) and runs on behind the tab bar to the bottom of the screen, as
/// the list did before it had a mask.
struct ListTopCorners: Shape {
    var inset: CGFloat = 16
    var radius: CGFloat = 26

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let left = rect.minX + inset, right = rect.maxX - inset
        let top = rect.minY, r = radius
        // Past the frame as well: the list draws under the tab bar.
        let bottom = rect.maxY + 400
        p.move(to: CGPoint(x: left, y: top + r))
        p.addArc(center: CGPoint(x: left + r, y: top + r), radius: r,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.addLine(to: CGPoint(x: right - r, y: top))
        p.addArc(center: CGPoint(x: right - r, y: top + r), radius: r,
                 startAngle: .degrees(270), endAngle: .degrees(360), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: top + r))
        p.addLine(to: CGPoint(x: rect.maxX, y: bottom))
        p.addLine(to: CGPoint(x: rect.minX, y: bottom))
        p.addLine(to: CGPoint(x: rect.minX, y: top + r))
        p.closeSubpath()
        return p
    }
}

extension View {
    /// For the inset-grouped lists in the Playlists tab.
    func roundedListTop() -> some View {
        mask {
            ListTopCorners().ignoresSafeArea(edges: .bottom)
        }
    }
}

/// A search field that stays where it is put, styled like the system one.
private struct SearchField: View {
    @Binding var text: String
    let prompt: LocalizedStringKey
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = false
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(.tertiarySystemFill), in: Capsule())
    }
}

/// Navidrome's collage, fetched through Nightshift with the session cookie.
struct PlaylistCover: View {
    @EnvironmentObject private var session: Session
    let playlist: NDPlaylist
    @State private var loaded: UIImage?
    @State private var loadedName: String?

    /// Changes with the playlist, and so does its collage.
    private var name: String { "\(playlist.id) \(playlist.updatedAt)" }

    /// A cover seen before is there with the first frame, not one later.
    private var image: UIImage? {
        loadedName == name ? loaded : ImageStore.shared.remembered(name)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.08))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note.list").foregroundStyle(.secondary)
            }
        }
        .frame(width: 46, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: name) {
            guard image == nil, let client = session.client else { return }
            let playlist = playlist, name = name
            if let cover = await ImageStore.shared.image(name, pixels: 138, load: {
                try await client.ndPlaylistCover(id: playlist.id, updatedAt: playlist.updatedAt)
            }) {
                loaded = cover
                loadedName = name
            }
        }
    }
}

struct NDPlaylistEditor: View {
    @EnvironmentObject private var session: Session
    @Environment(\.dismiss) private var dismiss

    let playlist: NDPlaylist
    let users: [NDPlaylistUser]
    @ObservedObject var model: NDPlaylistsModel

    @State private var name: String
    @State private var comment: String
    @State private var ownerId: String
    @State private var isPublic: Bool
    @State private var removeFile = true
    @State private var confirmDelete = false
    @State private var isSaving = false

    init(playlist: NDPlaylist, users: [NDPlaylistUser], model: NDPlaylistsModel) {
        self.playlist = playlist
        self.users = users
        _model = ObservedObject(wrappedValue: model)
        _name = State(initialValue: playlist.name)
        _comment = State(initialValue: playlist.comment)
        _ownerId = State(initialValue: playlist.ownerId)
        _isPublic = State(initialValue: playlist.isPublic)
    }

    private var changes: [String: Any] {
        var out: [String: Any] = [:]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != playlist.name { out["name"] = trimmed }
        if comment != playlist.comment { out["comment"] = comment }
        if ownerId != playlist.ownerId { out["ownerId"] = ownerId }
        if isPublic != playlist.isPublic { out["public"] = isPublic }
        return out
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Comment", text: $comment, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section {
                    Picker("Owner", selection: $ownerId) {
                        ForEach(users) { Text($0.userName).tag($0.id) }
                    }
                    Toggle("Public", isOn: $isPublic)
                } footer: {
                    if playlist.nightshift {
                        Text("Nightshift keeps this playlist in sync; a new name and owner are stored in its sync entry as well.")
                    }
                }
                Section {
                    LabeledContent("Songs", value: "\(playlist.songCount)")
                    LabeledContent("Duration", value: playlist.durationText)
                    if !playlist.file.isEmpty {
                        LabeledContent("File", value: playlist.file)
                    }
                }
                Section {
                    if !playlist.file.isEmpty && !playlist.nightshift {
                        Toggle("Move the playlist file aside as well", isOn: $removeFile)
                    }
                    Button("Delete playlist", role: .destructive) { confirmDelete = true }
                } footer: {
                    if playlist.nightshift {
                        Text("Remove it from sync first, otherwise the nightly run creates it again.")
                    } else if !playlist.file.isEmpty {
                        Text("Without the file, the next scan would import the playlist again. It is moved into .geloeschte-playlists, which Navidrome skips.")
                    }
                }
            }
            .navigationTitle(playlist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        isSaving = true
                        let fields = changes
                        Task { @MainActor in
                            var saved = true
                            if !fields.isEmpty {
                                saved = await model.update(playlist, fields: fields, session: session)
                            }
                            isSaving = false
                            if saved { dismiss() }
                        }
                    }
                    .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog(
                String(format: NSLocalizedString("Delete playlist “%@”?", comment: ""), playlist.name),
                isPresented: $confirmDelete, titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    Task { @MainActor in
                        if await model.delete(playlist, removeFile: removeFile && !playlist.file.isEmpty,
                                              session: session) {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
