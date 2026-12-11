import DeezDownKit
import SwiftUI

/// The current track's words, as Music sets them: synced lines light up as they're sung, keep
/// the one being sung in view, and play from wherever one is clicked.
struct LyricsPanel: View {
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader("Lyrics")
            LyricsBody()
        }
    }
}

/// The words alone, for wherever they're shown.
struct LyricsBody: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.lyrics.phase {
        case .loaded(let lyrics):
            let lines = lyrics.lines.filter { !$0.text.isEmpty }
            if lines.isEmpty {
                ScrollView {
                    Text(lyrics.unsynced ?? "")
                        .font(.title3.weight(.semibold))
                        .lineSpacing(6)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(22)
                }
                .fadingEdges()
            } else {
                SyncedLyrics(lines: lines)
            }
        case .loading: LateSpinner().frame(maxHeight: .infinity)
        case .idle: ContentUnavailableView("No Lyrics", systemImage: "quote.bubble")
        case .unavailable:
            ContentUnavailableView(
                "No Lyrics", systemImage: "quote.bubble",
                description: Text("Deezer has no lyrics for this track.")
            )
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Load Lyrics", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again", action: model.lyrics.retry)
            }
        }
    }
}

/// Reads the time on its own, so the ticks redraw only this.
private struct SyncedLyrics: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var lines: [Lyrics.Line]

    var body: some View {
        let player = model.player
        let now = Int(player.time * 1000)
        let current = lines.lastIndex { $0.milliseconds <= now }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lines.indices, id: \.self) { index in
                        Button {
                            player.seek(to: Double(lines[index].milliseconds) / 1000)
                            player.play()
                        } label: {
                            Text(lines[index].text)
                                .font(.title2.weight(.bold))
                                .tracking(-0.3)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(index == current ? .primary : .tertiary)
                        .hoverHighlight()
                        .id(index)
                    }
                }
                .padding(12)
                .padding(.vertical, 40)
                .animation(Motion.standard, value: current)
            }
            .fadingEdges()
            // A third of the way down, as Music keeps it, so the lines to come show beneath.
            .onChange(of: current, initial: true) {
                withAnimation(reduceMotion ? nil : Motion.standard) {
                    proxy.scrollTo(current ?? 0, anchor: UnitPoint(x: 0, y: 0.3))
                }
            }
        }
    }
}

extension View {
    /// Lines scroll out through a fade rather than being cut off at the panel's edge.
    fileprivate func fadingEdges() -> some View {
        mask(
            LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                        .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        )
    }
}
