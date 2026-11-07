import DeezDownKit
import SwiftUI

/// Floats over the foot of the page while anything is queued, a capsule of glass the page
/// scrolls beneath, laid out as Music's is.
struct NowPlayingBar: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator

    var body: some View {
        // The animation sits outside the condition so the bar's arrival and exit animate too.
        ZStack {
            if let track = model.player.queue.current?.track {
                HStack(spacing: 10) {
                    TransportControls()
                    NowPlayingTrack(track: track)
                    HStack(spacing: 2) {
                        Button("Download", systemImage: "arrow.down.circle") { Task { await model.enqueue([track.link]) } }
                            .help("Download")
                        // Kept usable while its panel is open, so it can still close it.
                        panelButton("Lyrics", systemImage: "quote.bubble", .lyrics)
                            .disabled(!model.lyrics.phase.hasContent && navigator.panel != .lyrics)
                        panelButton("Queue", systemImage: "list.bullet", .queue)
                    }
                    .font(.system(size: 15))
                }
                // Sized for the pointer rather than the glyph, which is a dozen points across.
                .pressable(hitSide: 32)
                .labelStyle(.iconOnly)
                .padding(.leading, 8)
                .padding(.trailing, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: 860)
                .glassEffect(.regular, in: .capsule)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: model.player.currentTrackID == nil)
    }

    private func panelButton(_ title: String, systemImage: String, _ panel: Navigator.Panel) -> some View {
        let isOpen = navigator.panel == panel
        return Button(title, systemImage: systemImage) { navigator.toggle(panel) }
            .foregroundStyle(isOpen ? Color.brand : .primary)
            .help("\(isOpen ? "Hide" : "Show") \(title.lowercased())")
    }
}

private struct TransportControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        let queue = player.queue
        HStack(spacing: 0) {
            Button("Shuffle", systemImage: "shuffle") { player.queue.shuffles.toggle() }
                .foregroundStyle(queue.shuffles ? Color.brand : .secondary)
                .font(.system(size: 12))
                .help(queue.shuffles ? "Stop shuffling" : "Shuffle")
            Button("Previous", systemImage: "backward.fill", action: player.previous)
            Button(action: player.togglePlayback) {
                ZStack {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .opacity(player.isBuffering ? 0 : 1)
                    if player.isBuffering { ProgressView().controlSize(.small) }
                }
                .font(.system(size: 20))
                .frame(width: 22)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button("Next", systemImage: "forward.fill", action: player.next)
            Button("Repeat", systemImage: queue.repeatMode == .one ? "repeat.1" : "repeat") {
                player.queue.repeatMode = queue.repeatMode.next
            }
            .foregroundStyle(queue.repeatMode == .off ? .secondary : Color.brand)
            .font(.system(size: 12))
            .help("Repeat: \(queue.repeatMode.rawValue)")
        }
        .font(.system(size: 14))
        .fixedSize()
    }
}

/// The artwork and names over a hairline of progress, which swells into a scrubber with the
/// times beside it as the pointer comes near.
private struct NowPlayingTrack: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var track: TrackSummary

    @State private var isNear = false

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 10) {
                ArtworkView(picture: track.cover, side: 34, corner: 5)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Button(track.title) { navigator.open(.album(track.albumID)) }
                            .font(.callout.weight(.semibold))
                        if track.explicit { ExplicitBadge() }
                        if model.player.isPreview { PreviewBadge() }
                    }
                    Button("\(track.artist) — \(track.album)") { navigator.open(.artist(track.artistID)) }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if isNear { Times().transition(.opacity) }
            }
            ProgressLine(isNear: isNear)
        }
        .contentShape(.rect)
        .onHover { isNear = $0 }
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0), value: isNear)
        .mediaContextMenu(.track(track))
    }
}

private struct PreviewBadge: View {
    var body: some View {
        Text("PREVIEW")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.warning)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Color.warning.opacity(0.15), in: Capsule())
            .help("Deezer wouldn't stream the whole track, so this is its 30-second preview")
    }
}

/// Reads the time on its own, so the ticks redraw only this.
private struct Times: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        Text("\(Int(player.time).formattedDuration) / \(Int(player.duration).formattedDuration)")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}

/// Seeks wherever it's pressed and follows a drag, landing on release. It also reads the time
/// on its own, so the ticks redraw only this.
private struct ProgressLine: View {
    @Environment(AppModel.self) private var model
    var isNear: Bool

    /// Where a drag has got to.
    @State private var dragged: Double?

    var body: some View {
        let player = model.player
        let length = max(player.duration, 1)
        // Measured where it's drawn rather than kept in state, so a bar that's resizing doesn't
        // update twice a frame.
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.18))
                Capsule().fill(.primary.opacity(0.85)).frame(width: width * min(1, (dragged ?? player.time) / length))
            }
            .frame(height: isNear || dragged != nil ? 6 : 3)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { dragged = min(max(0, $0.location.x / width), 1) * length }
                    .onEnded { _ in
                        if let dragged { player.seek(to: dragged) }
                        dragged = nil
                    }
            )
        }
        .frame(height: 8)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { player.time }, set: player.seek), in: 0...length) { Text("Position") }
        }
    }
}
