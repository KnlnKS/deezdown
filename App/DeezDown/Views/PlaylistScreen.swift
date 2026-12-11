import DeezDownKit
import SwiftUI

struct PlaylistScreen: View {
    @Environment(Navigator.self) private var navigator
    var id: String

    var body: some View {
        Fetched(.playlist(id)) { detail in
            TrackList(tracks: detail.tracks) {
                header(detail).trackListHeader()
                ForEach(detail.tracks) { track in
                    TrackRow(track: track, showsArtwork: true, showsAlbum: true).tag(track.id)
                }
            }
            .scrolledTitle(detail.summary.title)
        } placeholder: {
            if let preview = navigator.preview(of: .playlist(id)) {
                TrackList(tracks: []) { DetailHeader(preview) { download }.trackListHeader() }
            }
        }
        .environment(\.currentRoute, .playlist(id))
    }

    private func header(_ detail: PlaylistDetail) -> some View {
        DetailHeader(
            tracks: detail.tracks, picture: detail.summary.picture, kind: "Playlist", title: detail.summary.title
        ) {
            if !detail.summary.description.isEmpty {
                Text(detail.summary.description.strippingHTML)
                    .lineLimit(2)
                    .frame(maxWidth: 520, alignment: .leading)
            }
            Text(metadata(detail))
        } download: {
            download
        }
    }

    private var download: some View { DownloadButton(title: "Download Playlist", link: .playlist(id)) }

    private func metadata(_ detail: PlaylistDetail) -> String {
        let owner = detail.summary.owner.isEmpty ? [] : ["By \(detail.summary.owner)"]
        return (owner + [detail.tracks.count.tracksLabel, detail.duration.formattedDuration]).joined(separator: " · ")
    }
}
