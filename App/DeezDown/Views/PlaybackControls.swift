import DeezDownKit
import SwiftUI

struct TransportControls: View {
    @Environment(AppModel.self) private var model
    var scale: CGFloat = 1

    var body: some View {
        let player = model.player
        let queue = player.queue
        HStack(spacing: 0) {
            Button("Shuffle", systemImage: "shuffle") { player.queue.shuffles.toggle() }
                .foregroundStyle(queue.shuffles ? Color.brand : .primary.opacity(0.7))
                .font(.system(size: 13 * scale))
                .help(queue.shuffles ? "Stop shuffling" : "Shuffle")
            Button("Previous", systemImage: "backward.fill", action: player.previous)
            Button(action: player.togglePlayback) {
                ZStack {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .opacity(player.isBuffering ? 0 : 1)
                    if player.isBuffering { ProgressView().controlSize(.small) }
                }
                .font(.system(size: 20 * scale))
                .frame(width: 22 * scale)
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Button("Next", systemImage: "forward.fill", action: player.next)
            Button("Repeat", systemImage: queue.repeatMode == .one ? "repeat.1" : "repeat") {
                player.queue.repeatMode = queue.repeatMode.next
            }
            .foregroundStyle(queue.repeatMode == .off ? .primary.opacity(0.7) : Color.brand)
            .font(.system(size: 13 * scale))
            .help("Repeat: \(queue.repeatMode.rawValue)")
        }
        .font(.system(size: 14 * scale))
        .labelStyle(.iconOnly)
        .fixedSize()
    }
}

/// The artist and album, each a link to its page that shows as one under the pointer.
struct TrackLinks: View {
    @Environment(Navigator.self) private var navigator
    var track: TrackSummary

    var body: some View {
        HStack(spacing: 4) {
            LinkText(title: track.artist) { navigator.open(.artist(track.artistID)) }
            Text("·")
            LinkText(title: track.album) { navigator.open(.album(track.albumID), preview: PagePreview(albumOf: track)) }
        }
        .lineLimit(1)
    }
}

private struct LinkText: View {
    var title: String
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .underline(hovering)
            .onHover { hovering = $0 }
            .pointerStyle(.link)
    }
}

struct PreviewBadge: View {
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

/// A hairline that swells and shows its thumb as the pointer comes near. It follows a press or a
/// drag, a step at a time, and says when the pointer lets go.
struct LineSlider: View {
    var label: String
    /// From 0 to 1.
    var value: Double
    var isNear: Bool
    var onDrag: (Double) -> Void
    var onEnd: () -> Void = {}

    @State private var isDragging = false

    private static let thumb: CGFloat = 11

    var body: some View {
        let isActive = isNear || isDragging
        // Measured where it's drawn rather than kept in state, so a line that's resizing doesn't
        // update twice a frame.
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let filled = width * min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.18))
                Capsule().fill(Color.brand).frame(width: filled)
            }
            .frame(height: isActive ? 5 : 3)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .offset(x: min(max(filled - Self.thumb / 2, 0), width - Self.thumb))
                    .opacity(isActive ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged {
                        isDragging = true
                        onDrag(min(max(0, $0.location.x / width), 1))
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEnd()
                    }
            )
            .animation(Motion.quick, value: isActive)
        }
        .frame(height: 12)
        .accessibilityRepresentation {
            Slider(
                value: Binding(get: { value }) {
                    onDrag($0)
                    onEnd()
                }
            ) { Text(label) }
        }
    }
}

/// The line of progress between the time gone and the time left, seeking where it's let go.
/// It reads the time on its own, so the ticks redraw only this.
struct Scrubber: View {
    @Environment(AppModel.self) private var model
    var isNear: Bool

    @AppStorage("showsRemainingTime") private var showsRemaining = true
    /// Where a drag has got to.
    @State private var dragged: Double?

    var body: some View {
        let player = model.player
        let length = max(player.duration, 1)
        let time = dragged ?? player.time
        HStack(spacing: 8) {
            Text(Int(time).timecode).frame(minWidth: 34, alignment: .trailing)
            LineSlider(label: "Position", value: time / length, isNear: isNear) {
                dragged = $0 * length
            } onEnd: {
                if let dragged { player.seek(to: dragged) }
                dragged = nil
            }
            Button(showsRemaining ? "-\(Int(length - time).timecode)" : Int(length).timecode) { showsRemaining.toggle() }
                .buttonStyle(.plain)
                .frame(minWidth: 34, alignment: .leading)
                .help(showsRemaining ? "Show the track's length" : "Show the time remaining")
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

/// A slider where there's room for one, and behind its glyph where there isn't.
struct VolumeControl: View {
    @Environment(AppModel.self) private var model
    var isCompact = false

    @State private var isNear = false
    @State private var showsSlider = false

    var body: some View {
        let player = model.player
        let isSilent = player.isMuted || player.volume == 0
        HStack(spacing: 2) {
            Button {
                if isCompact { showsSlider.toggle() } else { player.isMuted.toggle() }
            } label: {
                Label {
                    Text("Volume")
                } icon: {
                    // One symbol filling with the volume, so the glyph keeps its width.
                    Image(systemName: isSilent ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: player.volume)
                        .frame(width: 22)
                }
            }
            .help(isCompact ? "Volume" : player.isMuted ? "Unmute" : "Mute")
            .popover(isPresented: $showsSlider, arrowEdge: .top) {
                slider(isNear: true).frame(width: 140).padding(14)
            }
            if !isCompact { slider(isNear: isNear).frame(width: 72) }
        }
        .onHover { isNear = $0 }
    }

    private func slider(isNear: Bool) -> some View {
        LineSlider(label: "Volume", value: model.player.volume, isNear: isNear) { model.player.volume = $0 }
    }
}
