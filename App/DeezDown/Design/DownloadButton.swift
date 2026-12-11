import DeezDownKit
import SwiftUI

/// Offers a download until it's asked for, then shows how it's going instead: its progress while
/// it's queued, a checkmark for as long as it's on disk, which then shows it in Finder, and a
/// retry if it failed.
struct DownloadButton: View {
    @Environment(AppModel.self) private var model
    var title = "Download"
    var link: DeezerLink
    var variant = SymbolVariants.circle
    /// Only a download not yet asked for recedes; progress and outcomes always show in full.
    var idleOpacity = 1.0

    var body: some View {
        let state = model.downloadState(link)
        let title = state.map(\.phase.title) ?? title
        Button {
            if state?.phase == .done { model.reveal(link) } else { model.download(link) }
        } label: {
            Label { Text(title) } icon: { DownloadIcon(state: state).symbolVariant(variant) }
        }
        .opacity(state == nil ? idleOpacity : 1)
        .help(state?.phase == .done ? "Show in Finder" : title)
    }
}

extension DownloadState.Phase {
    fileprivate var title: String {
        switch self {
        case .waiting, .downloading: "Downloading…"
        case .done: "Downloaded"
        case .failed: "Retry Download"
        }
    }
}

private struct DownloadIcon: View {
    var state: DownloadState?

    var body: some View {
        // Every state is drawn over the one hidden symbol, so nothing shifts as they change.
        Image(systemName: "circle")
            .hidden()
            .overlay {
                if let state, state.isUnfinished {
                    ProgressRing(progress: state.progress, pulses: state.phase == .waiting)
                        .transition(.opacity)
                } else {
                    // A new symbol after the ring: one kept under it shows the arrow on its way out.
                    Image(systemName: symbol)
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.opacity)
                }
            }
            .animation(Motion.quick, value: state?.phase)
    }

    private var symbol: String {
        switch state?.phase {
        case .done: "checkmark"
        case .failed: "arrow.clockwise"
        default: "arrow.down"
        }
    }
}

private struct ProgressRing: View {
    var progress: Double
    var pulses: Bool

    private let line = 2.0

    var body: some View {
        ZStack {
            Circle()
                .stroke(lineWidth: line)
                .phaseAnimator(pulses ? [0.25, 0.7] : [0.25]) { $0.opacity($1) } animation: { _ in
                    .easeInOut(duration: 0.7)
                }
                // The phases are read once, so a ring that starts or stops pulsing is a new one.
                .id(pulses)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.quick, value: progress)
        }
        .padding(line)
    }
}
