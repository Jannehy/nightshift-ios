import SwiftUI

/// Five tabs, like the web navigation with two pages folded in: the nightly
/// sync is a card on the download page, and Sync and the Navidrome playlist
/// manager share the Playlists tab.
struct MainTabView: View {
    @EnvironmentObject private var session: Session
    @StateObject private var downloads: JobMonitor
    @StateObject private var nightly: JobMonitor
    @State private var selection = Tab.downloads

    enum Tab: Hashable {
        case downloads, search, discover, playlists, settings
    }

    @MainActor init() {
        // The monitors need the session; RootView only builds this view once the
        // session is ready, so reaching for the shared instance here is safe.
        let session = Session.shared
        _downloads = StateObject(wrappedValue: JobMonitor(source: .download, session: session))
        _nightly = StateObject(wrappedValue: JobMonitor(source: .nightly, session: session))
    }

    private var showsPlaylists: Bool {
        session.syncEnabled || (session.isAdmin && session.navidromeEnabled)
    }

    var body: some View {
        TabView(selection: $selection) {
            DownloadsView(monitor: downloads, nightly: nightly)
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }
                .tag(Tab.downloads)

            SearchView(monitor: downloads, onQueued: { selection = .downloads })
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(Tab.search)

            if session.discoverAllowed {
                DiscoverView()
                    .tabItem { Label("Discover", systemImage: "sparkles") }
                    .tag(Tab.discover)
            }

            if showsPlaylists {
                PlaylistsView()
                    .tabItem { Label("Playlists", systemImage: "music.note.list") }
                    .tag(Tab.playlists)
            }

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        .task {
            async let first: Void = downloads.restore()
            async let second: Void = nightly.restore()
            _ = await (first, second)
        }
    }
}
