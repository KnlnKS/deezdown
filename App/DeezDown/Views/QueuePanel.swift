import DeezDownKit
import SwiftUI

/// What plays after the current track, to reorder, trim or jump through.
struct QueuePanel: View {
    @Environment(AppModel.self) private var model

    @State private var selection: Set<PlayQueue.Entry.ID> = []

    var body: some View {
        let player = model.player
        let upNext = Array(player.queue.upNext)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Queue").font(.title3.weight(.bold))
                Spacer()
                if !upNext.isEmpty {
                    Button("Clear") { player.queue.remove(Set(upNext.map(\.id))) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.brand)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            if upNext.isEmpty {
                ContentUnavailableView(
                    "Nothing Queued", systemImage: "music.note.list",
                    description: Text("Play something, or add tracks to the queue from their menu.")
                )
            } else {
                List(selection: $selection) {
                    ForEach(upNext) { QueueRow(track: $0.track).listRowSeparator(.hidden) }
                        .onMove { player.queue.moveUpNext(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: PlayQueue.Entry.ID.self) { ids in
                    if !ids.isEmpty {
                        if let id = ids.first, ids.count == 1 { Button("Play") { player.queue.jump(to: id) } }
                        Button("Remove from Queue") { player.queue.remove(ids) }
                        Divider()
                        MediaMenu(subject: .tracks(upNext.filter { ids.contains($0.id) }.map(\.track)))
                    }
                } primaryAction: { ids in
                    if let id = ids.first { player.queue.jump(to: id) }
                }
                .onDeleteCommand { player.queue.remove(selection) }
            }
        }
    }
}

private struct QueueRow: View {
    var track: TrackSummary

    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(picture: track.cover, side: 40, corner: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                Text("\(track.artist) — \(track.album)").font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
        .padding(.vertical, 4)
    }
}
