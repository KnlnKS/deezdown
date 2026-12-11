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

            if !showsArtwork, showsArtist { column(track.artist) }
            if showsAlbum { column(track.album) }

            Text(track.duration.formattedDuration)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)

            DownloadButton(link: track.link, idleOpacity: hovering ? 1 : 0.35)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .contentShape(.rect)
        }
        .frame(height: showsArtwork ? 44 : 32)
        .padding(.vertical, 2)
        // The wash reaches past the text into the gutter, so the text itself stays on the page's edge.
        .padding(.horizontal, 8)
        .hoverHighlight(hovering)
        .padding(.horizontal, -8)
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }

    /// Takes a share of the row rather than a fixed width, so a wide window shows whole names.
    private func column(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(minWidth: 90, maxWidth: 260, alignment: .leading)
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
            if isCurrent { player.togglePlayback() } else { player.play([track], within: context) }
        } label: {
            ZStack {
                if showsArtwork {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.black.opacity(hovering || isCurrent ? 0.45 : 0))
                }
                Image(systemName: symbol)
                    .font(.system(size: showsArtwork ? 14 : 12))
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

/// Rows for the first `limit` of `tracks`, each playing on into all of them. With no list to
/// select them in, each plays on a double-click and has its own menu.
struct TrackRows<Row: View>: View {
    @Environment(AppModel.self) private var model
    var tracks: [TrackSummary]
    var limit = Int.max
    @ViewBuilder var row: (_ index: Int, _ track: TrackSummary) -> Row

    var body: some View {
        ForEach(tracks.prefix(limit).enumerated(), id: \.element.id) { index, track in
            row(index, track)
                .onTapGesture(count: 2) { model.player.play([track], within: tracks) }
                .mediaContextMenu(.track(track))
        }
        .environment(\.playContext, tracks)
    }
}

/// A list of tracks. A double-click or Return plays what's selected, and picking out several
/// offers them to queue or download together.
struct TrackList<Rows: View>: View {
    var tracks: [TrackSummary]
    @ViewBuilder var rows: () -> Rows

    @Environment(AppModel.self) private var model
    @State private var selection: Set<TrackSummary.ID> = []

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                rows().clearsPanel(.listRow)
            }
            .listStyle(.inset)
            // The page's own ground rather than the table's grey.
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: TrackSummary.ID.self) { ids in
                if !ids.isEmpty { MediaMenu(subject: .tracks(chosen(ids))) }
            } primaryAction: { ids in
                model.player.play(chosen(ids), within: tracks)
            }
            .environment(\.playContext, tracks)
            .onExitCommand { selection = [] }
            if selection.count > 1 { SelectionFooter(chosen: chosen(selection)) { selection = [] } }
        }
        .animation(Motion.standard, value: selection.count > 1)
    }

    private func chosen(_ ids: Set<TrackSummary.ID>) -> [TrackSummary] {
        tracks.filter { ids.contains($0.id) }
    }
}

extension View {
    /// Heads a track list as a row of it: the table backs a section header with a band of grey.
    func trackListHeader() -> some View {
        padding(.vertical, 18).listRowSeparator(.hidden).selectionDisabled()
    }
}

/// Shown for several tracks at once; one alone is played by a double-click and has its own menu.
private struct SelectionFooter: View {
    @Environment(AppModel.self) private var model
    var chosen: [TrackSummary]
    var clear: () -> Void

    var body: some View {
        HStack {
            Button("Deselect", systemImage: "xmark", action: clear)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .keyboardShortcut(.cancelAction)
                .help("Deselect")
            Text("\(chosen.count) selected")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Play Next") { model.player.place(chosen, .next) }
            Button("Add to Queue") { model.player.place(chosen, .last) }
            Button("Download") { Task { await model.enqueue(chosen.map(\.link)) } }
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
