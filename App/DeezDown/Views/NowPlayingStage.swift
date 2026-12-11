import DeezDownKit
import SwiftUI

/// The current track given the whole window: its artwork and the controls, beside its lyrics
/// when it has them, over a wash of the artwork's own colours.
struct NowPlayingStage: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The animation sits outside the condition so the stage's arrival and exit animate too.
        ZStack {
            if navigator.showsNowPlaying, let track = model.player.queue.current?.track {
                stage(track)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: navigator.showsNowPlaying)
        // With nothing left to play there's nothing to stage.
        .onChange(of: model.player.currentTrackID == nil) { navigator.showsNowPlaying = false }
    }

    private func stage(_ track: TrackSummary) -> some View {
        GeometryReader { geometry in
            // The artwork gives way before the controls under it do.
            let side = max(160, min(440, geometry.size.height - 320, geometry.size.width * 0.4))
            HStack(spacing: 56) {
                VStack(alignment: .leading, spacing: 18) {
                    ArtworkView(picture: track.cover, side: side, corner: 14)
                        .shadow(color: .black.opacity(0.4), radius: 30, y: 14)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(track.title).font(.title2.weight(.bold))
                            if track.explicit { ExplicitBadge() }
                            if model.player.isPreview { PreviewBadge() }
                        }
                        TrackLinks(track: track)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Scrubber(isNear: true)
                    HStack {
                        TransportControls(scale: 1.3)
                        Spacer()
                        VolumeControl()
                    }
                    .pressable(hitSide: 40)
                    .labelStyle(.iconOnly)
                }
                .frame(width: side)
                if case .loaded = model.lyrics.phase {
                    LyricsBody().frame(maxWidth: 520)
                }
            }
            .padding(56)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { Backdrop(picture: track.cover) }
        .background { ToolbarHider() }
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "chevron.down") { navigator.showsNowPlaying = false }
                .labelStyle(.iconOnly)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 32, height: 32)
                .glassEffect(.regular.interactive(), in: .circle)
                .pressable()
                .padding(18)
                .help("Close")
        }
        // The wash is dark whatever the cover, so what sits on it is always set for the dark.
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

/// Takes the toolbar's items away for as long as it's shown, and leaves the window its close,
/// minimise and zoom buttons, which hiding the toolbar through SwiftUI takes too.
private struct ToolbarHider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        private weak var toolbar: NSToolbar?

        override func viewDidMoveToWindow() {
            toolbar?.isVisible = true
            toolbar = window?.toolbar
            toolbar?.isVisible = false
        }
    }
}

/// The cover at its smallest, stretched across the window and blurred until only its colours
/// are left, then dimmed so type stays legible on any of them.
private struct Backdrop: View {
    var picture: Artwork

    @State private var image: NSImage?

    var body: some View {
        Color.black
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 40)
                        .transition(.opacity)
                }
            }
            .overlay(Color.black.opacity(0.45))
            .clipped()
            .animation(Motion.standard, value: image)
            .task(id: picture) { image = await ArtworkLoader.shared.image(for: picture, size: 56) }
    }
}
