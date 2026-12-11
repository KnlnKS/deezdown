import DeezDownKit
import SwiftUI

/// Floats over the foot of the page while anything is queued, a capsule of glass the page
/// scrolls beneath, laid out as Music's is.
struct NowPlayingBar: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator

    /// Too narrow to give the volume a slider of its own.
    @State private var isCompact = false

    var body: some View {
        // The animations sit outside the condition so the bar's arrival and exit animate too.
        ZStack {
            if let track = model.player.queue.current?.track {
                BarPlacement(clearance: navigator.panel == nil ? 0 : SidePanel.footprint + SidePanel.inset) {
                    HStack(spacing: 10) {
                        TransportControls()
                        NowPlayingTrack(track: track)
                        VolumeControl(isCompact: isCompact)
                        HStack(spacing: 2) {
                            DownloadButton(link: track.link)
                            // Kept usable while its panel is open, so it can still close it.
                            let hasLyrics = model.lyrics.phase.hasContent || navigator.panel == .lyrics
                            panelButton("Lyrics", systemImage: "quote.bubble", .lyrics)
                                .disabled(!hasLyrics)
                                .help(hasLyrics ? "" : "No lyrics for this track")
                            panelButton("Queue", systemImage: "list.bullet", .queue)
                        }
                        .font(.system(size: 15))
                    }
                    // Sized for the pointer rather than the glyph, which is a dozen points across.
                    .pressable(hitSide: 32)
                    .labelStyle(.iconOnly)
                    .padding(.leading, 10)
                    .padding(.trailing, 14)
                    .padding(.vertical, 7)
                    .glassEffect(.regular, in: .capsule)
                    .onGeometryChange(for: Bool.self) { $0.size.width < 640 } action: { isCompact = $0 }
                }
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: model.player.currentTrackID == nil)
        .animation(Motion.standard, value: navigator.panel == nil)
    }

    private func panelButton(_ title: String, systemImage: String, _ panel: Navigator.Panel) -> some View {
        let isOpen = navigator.panel == panel
        return Button(title, systemImage: systemImage) { navigator.toggle(panel) }
            .foregroundStyle(isOpen ? Color.brand : .primary)
            .help("\(isOpen ? "Hide" : "Show") \(title.lowercased())")
    }
}

/// Centres the bar as if the side panel weren't there, then draws in only its trailing end to
/// clear the panel, so the transport stays under the pointer as the panel opens.
private struct BarPlacement: Layout {
    /// How much of the trailing edge the bar keeps out of.
    var clearance: CGFloat

    private static let maxWidth: CGFloat = 860
    private static let margin: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.maxWidth
        let bar = frame(in: width)
        return CGSize(width: width, height: subviews[0].sizeThatFits(ProposedViewSize(width: bar.width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let bar = frame(in: bounds.width)
        subviews[0].place(
            at: CGPoint(x: bounds.minX + bar.leading, y: bounds.minY),
            proposal: ProposedViewSize(width: bar.width, height: bounds.height)
        )
    }

    private func frame(in width: CGFloat) -> (leading: CGFloat, width: CGFloat) {
        let whole = max(0, min(Self.maxWidth, width - 2 * Self.margin))
        let leading = (width - whole) / 2
        return (leading, max(0, min(whole, width - leading - clearance)))
    }
}

/// The artwork and names over the scrubber, which swells as the pointer comes near. The artwork
/// opens the track across the whole window.
private struct NowPlayingTrack: View {
    @Environment(AppModel.self) private var model
    @Environment(Navigator.self) private var navigator
    var track: TrackSummary

    @State private var isNear = false

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                Button { navigator.showsNowPlaying = true } label: {
                    ArtworkView(picture: track.cover, side: 34, corner: 5)
                        .overlay {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(.black.opacity(0.45), in: .rect(cornerRadius: 5, style: .continuous))
                                .opacity(isNear ? 1 : 0)
                        }
                }
                .help("Show Now Playing")
                .accessibilityLabel("Show Now Playing")
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(track.title).font(.callout.weight(.semibold))
                        if track.explicit { ExplicitBadge() }
                        if model.player.isPreview { PreviewBadge() }
                    }
                    TrackLinks(track: track)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Scrubber(isNear: isNear)
        }
        .contentShape(.rect)
        .onHover { isNear = $0 }
        .animation(Motion.hover(isNear), value: isNear)
        .mediaContextMenu(.track(track), playsNow: false)
    }
}
