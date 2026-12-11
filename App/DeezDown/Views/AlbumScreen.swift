import DeezDownKit
import SwiftUI

struct AlbumScreen: View {
    @Environment(Navigator.self) private var navigator
    var id: String

    var body: some View {
        Fetched(.album(id)) { detail in
            TrackList(tracks: detail.tracks) {
                header(detail).trackListHeader()
                ForEach(rows(detail)) { row in
                    switch row.kind {
                    case .disc(let number):
                        Label("Disc \(number)", systemImage: "opticaldisc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                            .selectionDisabled()
                    case .track(let track, let index):
                        TrackRow(track: track, index: index, showsArtist: false).tag(track.id)
                    }
                }
            }
            .scrolledTitle(detail.summary.title)
        } placeholder: {
            if let preview = navigator.preview(of: .album(id)) {
                TrackList(tracks: []) { DetailHeader(preview) { download }.trackListHeader() }
            }
        }
        .environment(\.currentRoute, .album(id))
    }

    private struct Row: Identifiable {
        enum Kind {
            case disc(Int)
            case track(TrackSummary, Int)
        }
        var id: String
        var kind: Kind
    }

    private func rows(_ detail: AlbumDetail) -> [Row] {
        var rows: [Row] = []
        var lastDisc = 0
        let hasDiscs = detail.discTotal > 1
        for track in detail.tracks {
            if hasDiscs, track.discNumber != lastDisc {
                lastDisc = track.discNumber
                rows.append(Row(id: "disc-\(lastDisc)", kind: .disc(lastDisc)))
            }
            rows.append(Row(id: track.id, kind: .track(track, track.position ?? 0)))
        }
        return rows
    }

    private func header(_ detail: AlbumDetail) -> some View {
        DetailHeader(
            tracks: detail.tracks, picture: detail.summary.cover, kind: detail.summary.recordType.displayName,
            title: detail.summary.title, explicit: detail.summary.explicit
        ) {
            Button {
                navigator.open(.artist(detail.summary.artistID))
            } label: {
                HStack(spacing: 7) {
                    ArtworkView(picture: Artwork(md5: detail.artistPicture, kind: .artist), side: 22)
                    Text(detail.summary.artist).font(.title3.weight(.medium))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .hoverHighlight()

            Text(metadata(detail))
        } download: {
            download
        }
    }

    private var download: some View { DownloadButton(title: "Download Album", link: .album(id)) }

    private func metadata(_ detail: AlbumDetail) -> String {
        [
            detail.summary.year, detail.tracks.count.tracksLabel, detail.duration.formattedDuration,
            detail.genres.first ?? "", detail.label,
        ].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
