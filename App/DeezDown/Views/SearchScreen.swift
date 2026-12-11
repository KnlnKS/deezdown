import DeezDownKit
import SwiftUI

struct SearchScreen: View {
    @Environment(Navigator.self) private var navigator

    /// The kind of result a tab pages through; `nil` is the overview.
    @State private var tab: SearchKind?

    private static let tabs: [SearchKind?] = [nil] + SearchKind.allCases

    private var query: String { navigator.query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        if query.isEmpty {
            ContentUnavailableView {
                Label("Search Deezer", systemImage: "magnifyingglass")
            } description: {
                Text("Find artists, albums, tracks and playlists — or paste a link to queue it directly.")
            }
            .stillPage()
        } else {
            TabbedPage(selection: $tab, options: Self.tabs.map { ($0, $0?.title ?? "All") }) {
                QueryResults(query: query, tab: $tab).id(query)
            }
        }
    }
}

/// Each request first waits out a burst of typing, so a keystroke isn't one. Waiting inside the
/// load, not before showing the results, puts up the spinner or anything cached at once.
private let typingPause = Duration.milliseconds(220)

/// One query's results. A new query gets a new view, so nothing still loading for the last one
/// can land here.
private struct QueryResults: View {
    var query: String
    @Binding var tab: SearchKind?

    @State private var tracks = Page<TrackSummary>()
    @State private var albums = Page<AlbumSummary>()
    @State private var artists = Page<ArtistSummary>()
    @State private var playlists = Page<PlaylistSummary>()

    var body: some View {
        switch tab {
        case nil: overview
        case .track:
            PagedResults(query: query, page: $tracks) { tracks in
                TrackRows(tracks: tracks) { _, track in
                    TrackRow(track: track, showsArtwork: true, showsAlbum: true)
                        .padding(.horizontal, Metrics.gutter)
                }
            }
        case .album: PagedResults(query: query, page: $albums) { CardGrid(items: $0) { MediaCard($0) }.padding(Metrics.gutter) }
        case .artist: PagedResults(query: query, page: $artists) { CardGrid(items: $0) { MediaCard($0) }.padding(Metrics.gutter) }
        case .playlist:
            PagedResults(query: query, page: $playlists) { CardGrid(items: $0) { MediaCard($0) }.padding(Metrics.gutter) }
        }
    }

    private var overview: some View {
        Fetched(
            Resource(key: "search-\(query)") { library in
                try await Task.sleep(for: typingPause)
                // Only the tracks follow the limit, and the overview shows five.
                return try await library.search(query, limit: 5)
            }
        ) { found in
            if found.isEmpty {
                ContentUnavailableView.search(text: query).stillPage()
            } else {
                ScreenScroll {
                    HStack(alignment: .top, spacing: Metrics.gutter) {
                        if let top = found.top {
                            VStack(alignment: .leading, spacing: 16) {
                                SectionHeader("Top Result")
                                MediaCard(top)
                            }
                            .frame(width: 190)
                        }
                        if !found.tracks.isEmpty {
                            VStack(alignment: .leading, spacing: 16) {
                                SectionHeader("Tracks") { viewAll(.track) }
                                VStack(spacing: 0) {
                                    TrackRows(tracks: found.tracks, limit: 5) { _, track in
                                        TrackRow(track: track, showsArtwork: true, showsAlbum: found.top == nil)
                                    }
                                }
                            }
                        }
                    }
                    CardShelf("Artists", items: found.artists) { MediaCard($0) } accessory: { viewAll(.artist) }
                    CardShelf("Albums", items: found.albums) { MediaCard($0) } accessory: { viewAll(.album) }
                    CardShelf("Playlists", items: found.playlists) { MediaCard($0) } accessory: { viewAll(.playlist) }
                }
            }
        }
    }

    private func viewAll(_ kind: SearchKind) -> some View {
        Button("View All") { tab = kind }.pill()
    }
}

private struct Page<Item: Identifiable> {
    static var size: Int { 40 }

    var items: [Item] = []
    var isLoading = false
    /// Deezer's reported total overshoots what it will actually serve, so a short page —
    /// not the counter — is what marks the end.
    var isExhausted = false

    mutating func append(_ incoming: [Item], total reported: Int) {
        let seen = Set(items.map(\.id))
        let fresh = incoming.filter { !seen.contains($0.id) }
        items += fresh
        if incoming.count < Self.size || fresh.isEmpty || items.count >= reported {
            isExhausted = true
        }
        isLoading = false
    }
}

/// A tab's results, a page at a time. The stack is lazy, so the footer appears, and pulls in the
/// next page, only once scrolled to; keying its task on the item count fires it again for each page.
private struct PagedResults<Item: Searchable, Content: View>: View {
    @Environment(AppModel.self) private var model
    var query: String
    @Binding var page: Page<Item>
    @ViewBuilder var content: ([Item]) -> Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                content(page.items)
                if !page.isExhausted {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .task(id: page.items.count) { await loadMore() }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func loadMore() async {
        guard !page.isLoading else { return }
        page.isLoading = true
        do {
            if page.items.isEmpty { try await Task.sleep(for: typingPause) }
            let (items, total) = try await model.library.search(
                query, as: Item.self, start: page.items.count, limit: Page<Item>.size
            )
            page.append(items, total: total)
        } catch {
            page.isLoading = false
            // A failed page ends the run rather than spinning forever; leaving the tab only
            // pauses it.
            if !Task.isCancelled {
                page.isExhausted = true
                model.toasts.show(error.localizedDescription, .failure)
            }
        }
    }
}
