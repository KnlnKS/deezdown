import DeezDownKit
import SwiftUI

struct FavoritesScreen: View {
    @Environment(AppModel.self) private var model
    /// Nil until a tab is picked: the page opens on the first one with anything in it.
    @State private var picked: SearchKind?

    var body: some View {
        Fetched(Resource(key: "favorites") { try await $0.favorites() }, refreshable: true) { results in
            let tab = picked ?? SearchKind.allCases.first { !results.isEmpty($0) } ?? .track
            TabbedPage(selection: Binding { tab } set: { picked = $0 }, options: SearchKind.allCases.map { ($0, $0.title) }) {
                if results.isEmpty(tab) {
                    ContentUnavailableView {
                        Label("No Favorite \(tab.title)", systemImage: "heart")
                    } description: {
                        Text("\(tab.title) you favorite on Deezer show up here.")
                    }
                    .stillPage()
                } else {
                    switch tab {
                    case .track:
                        TrackList(tracks: results.tracks) {
                            ForEach(results.tracks) { TrackRow(track: $0, showsArtwork: true, showsAlbum: true).tag($0.id) }
                        }
                    case .album: ScreenScroll { CardGrid(items: results.albums) { MediaCard($0) } }
                    case .artist: ScreenScroll { CardGrid(items: results.artists) { MediaCard($0) } }
                    case .playlist: ScreenScroll { CardGrid(items: results.playlists) { MediaCard($0) } }
                    }
                }
            }
            .toolbar {
                ToolbarItem {
                    if tab == .track, !results.tracks.isEmpty, let lovedTracks = model.user?.lovedTracks {
                        DownloadButton(title: "Download All", link: lovedTracks)
                    }
                }
            }
        }
    }
}
