import DeezDownKit
import SwiftUI

struct TrackRow: View {
    @Environment(AppModel.self) private var model

    var track: TrackSummary
    var index: Int?
    var showsArtwork = false
    var showsAlbum = false
    var showsArtist = true

    @Environment(\.playContext) private var context
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(track.title)
                        .foregroundStyle(isCurrent ? Color.brand : .primary)
                        .lineLimit(1)
                    if track.explicit { ExplicitBadge() }
                }
                if showsArtwork {
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !showsArtwork, showsArtist {
                Text(track.artist)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 170, alignment: .leading)
            }
            if showsAlbum {
                Text(track.album)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 170, alignment: .leading)
            }

            Text(track.duration.formattedDuration)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            Button("Download", systemImage: "arrow.down.circle") { Task { await model.enqueue([track.link]) } }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .contentShape(.rect)
                .help("Download")
                .opacity(hovering ? 1 : 0.35)
        }
        .frame(height: showsArtwork ? 44 : 32)
        .padding(.vertical, 2)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: hovering)
        .mediaContextMenu(.track(track))
    }

    /// Both states occupy the same fixed box, so hovering can't reflow the rows below.
    @ViewBuilder
    private var leading: some View {
        if showsArtwork {
            ZStack {
                ArtworkView(picture: track.cover, side: 36, corner: 6)
                playButton(size: 36)
            }
            .frame(width: 36, height: 36)
        } else {
            ZStack {
                Text(index.map(String.init) ?? "—")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .opacity(hovering || isCurrent ? 0 : 1)
                playButton(size: 24)
                    .opacity(hovering || isCurrent ? 1 : 0)
            }
            .frame(width: 28, height: 24)
        }
    }

    private var player: Player { model.player }
    private var isCurrent: Bool { player.isCurrent(track) }
    /// Only the current row asks whether it's playing, so pausing redraws that row alone.
    private var isPlaying: Bool { isCurrent && player.isPlaying }

    private var symbol: String {
        if hovering || !isCurrent { return isPlaying ? "pause.fill" : "play.fill" }
        return isPlaying ? "speaker.wave.2.fill" : "speaker.fill"
    }

    private func playButton(size: CGFloat) -> some View {
        Button {
            if isCurrent {
                player.togglePlayback()
            } else if let start = context.firstIndex(where: { $0.id == track.id }) {
                player.place(context, .now, from: start)
            } else {
                player.place([track], .now)
            }
        } label: {
            ZStack {
                if showsArtwork {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.black.opacity(hovering || isCurrent ? 0.45 : 0))
                }
                Image(systemName: symbol)
                    .font(.system(size: size * 0.36))
                    .foregroundStyle(showsArtwork ? .white : Color.brand)
                    .opacity(showsArtwork ? (hovering || isCurrent ? 1 : 0) : 1)
            }
        }
        .pressable()
        .frame(width: size, height: size)
        .help(isPlaying ? "Pause" : "Play")
    }
}

extension EnvironmentValues {
    /// The tracks a row plays on into: the list it sits in.
    @Entry var playContext: [TrackSummary] = []
}

/// Rows for the first `limit` of `tracks`, each playing on into all of them.
struct TrackRows<Row: View>: View {
    var tracks: [TrackSummary]
    var limit = Int.max
    @ViewBuilder var row: (_ index: Int, _ track: TrackSummary) -> Row

    var body: some View {
        ForEach(tracks.prefix(limit).enumerated(), id: \.element.id) { row($0, $1) }
            .environment(\.playContext, tracks)
    }
}

extension View {
    /// A list draws the table's grey under its rows; the page's own ground shows instead.
    func trackListStyle() -> some View {
        listStyle(.inset).scrollContentBackground(.hidden)
    }
}

/// An album or playlist page: a header over its tracks, any of which can be picked out to download.
struct TrackList<Header: View, Rows: View>: View {
    var tracks: [TrackSummary]
    @ViewBuilder var rows: () -> Rows
    @ViewBuilder var header: () -> Header

    @State private var selection: Set<TrackSummary.ID> = []

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                Group {
                    // A row rather than a section header, which the table backs with a band of grey.
                    header()
                        .padding(.vertical, 18)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                    rows()
                }
                .clearsPanel(.listRow)
            }
            .trackListStyle()
            .environment(\.playContext, tracks)
            .onExitCommand { selection = [] }
            SelectionFooter(tracks: tracks, selection: selection)
        }
        .animation(Motion.standard, value: selection.isEmpty)
    }
}

private struct SelectionFooter: View {
    @Environment(AppModel.self) private var model
    var tracks: [TrackSummary]
    var selection: Set<TrackSummary.ID>

    private var chosen: [TrackSummary] { tracks.filter { selection.contains($0.id) } }

    var body: some View {
        if !selection.isEmpty {
            HStack {
                Text("\(selection.count) selected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Play Next") { model.player.place(chosen, .next) }
                Button("Add to Queue") { model.player.place(chosen, .last) }
                Button("Download Selection") { Task { await model.enqueue(chosen.map(\.link)) } }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, 10)
            .clearsPanel(.fixed)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
