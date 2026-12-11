import DeezDownKit
import SwiftUI

struct ArtistScreen: View {
    @Environment(Navigator.self) private var navigator
    var id: String

    @State private var tab: ArtistTab = .all

    var body: some View {
        Fetched(.artist(id)) { detail in
            ScreenScroll {
                header(detail)

                if !detail.topTracks.isEmpty {
                    SectionHeader("Top Tracks") {
                        DownloadButton(link: .artistTop(id)).pill()
                    }
                    VStack(spacing: 0) {
                        TrackRows(tracks: detail.topTracks, limit: 10) { index, track in
                            TrackRow(track: track, index: index + 1, showsAlbum: true, showsArtist: false)
                                .padding(.horizontal, 14)
                        }
                    }
                    .padding(.vertical, 6)
                    .raisedCard()
                }

                UnderlineTabs(selection: $tab, options: availableTabs(detail))
                    .padding(.top, 4)

                let albums = detail.albums[tab].isEmpty ? detail.albums[.all] : detail.albums[tab]
                if !albums.isEmpty {
                    CardGrid(items: albums) { album in
                        MediaCard(album, subtitle: subtitle(for: album))
                    }
                }

                if !detail.biography.isEmpty {
                    SectionHeader("About")
                    Text(detail.biography)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 720, alignment: .leading)
                }
            }
            .scrolledTitle(detail.summary.name)
        } placeholder: {
            if let preview = navigator.preview(of: .artist(id)) {
                ScreenScroll { DetailHeader(preview) { DiscographyDownload(id: id, albums: Discography()) } }
            }
        }
        .environment(\.currentRoute, .artist(id))
    }

    private func subtitle(for album: AlbumSummary) -> String {
        [album.year, album.recordType.displayName].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func availableTabs(_ detail: ArtistDetail) -> [(value: ArtistTab, title: String)] {
        ArtistTab.allCases
            .filter { !detail.albums[$0].isEmpty }
            .map { ($0, $0.title) }
    }

    private func header(_ detail: ArtistDetail) -> some View {
        DetailHeader(
            tracks: detail.topTracks, picture: detail.summary.picture, kind: "Artist", title: detail.summary.name
        ) {
            Text("\(detail.summary.fans.formatted()) fans · \(detail.albums[.all].count) releases")
        } download: {
            DiscographyDownload(id: id, albums: detail.albums)
        }
    }
}

/// Every way of downloading an artist's releases, each with how many it stands for. A lot of
/// them at once is asked about first, as there's no taking back a queue of seventy albums.
private struct DiscographyDownload: View {
    @Environment(AppModel.self) private var model
    var id: String
    var albums: Discography

    @State private var asking: ArtistTab?

    private static let unasked = 20

    var body: some View {
        Menu("Download", systemImage: "arrow.down.circle") {
            ForEach(ArtistTab.allCases.filter { !albums[$0].isEmpty }, id: \.self) { tab in
                Button("\(tab.title) (\(albums[tab].count))") {
                    if albums[tab].count > Self.unasked { asking = tab } else { download(tab) }
                }
            }
        }
        .disabled(albums[.all].isEmpty)
        .confirmationDialog(
            "Download \(albums[asking ?? .all].count) releases?",
            isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, presenting: asking
        ) { tab in
            Button("Download") { download(tab) }
        } message: { tab in
            Text("Everything under \(tab.title) is added to the downloads at once.")
        }
    }

    private func download(_ tab: ArtistTab) { Task { await model.enqueue([.artist(id, tab: tab)]) } }
}
