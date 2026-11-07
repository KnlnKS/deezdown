import DeezDownKit
import Foundation

/// The current track's words, fetched as it changes. Synced lines cue the player, so the line
/// being sung changes on the dot.
@Observable
final class NowPlayingLyrics {
    enum Phase {
        /// Nothing whole is playing: a preview's lyrics, timed to the whole track, would run
        /// ahead of the excerpt.
        case idle
        case loading
        case loaded(Lyrics)
        case unavailable
        case failed(String)

        /// Whether the panel has anything to show: the lyrics, or why they didn't load.
        var hasContent: Bool {
            switch self {
            case .loaded, .failed: true
            case .idle, .loading, .unavailable: false
            }
        }
    }

    private(set) var phase = Phase.idle

    private let player: Player
    private let library: DeezerLibrary
    @ObservationIgnored private var trackID: String?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var cues: Player.Cues?

    init(player: Player, library: DeezerLibrary) {
        self.player = player
        self.library = library
        Task { [weak self] in
            for await id in Observations({ player.isPreview ? nil : player.currentTrackID }) where id != self?.trackID {
                self?.load(id)
            }
        }
    }

    func retry() { load(trackID) }

    private func load(_ trackID: String?) {
        self.trackID = trackID
        loading?.cancel()
        cues = nil
        guard let trackID else { return phase = .idle }
        phase = .loading
        loading = Task {
            let phase: Phase
            do {
                phase = try await library.lyrics(trackID: trackID).map(Phase.loaded) ?? .unavailable
            } catch {
                phase = .failed(error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            self.phase = phase
            if case .loaded(let lyrics) = phase { cues = player.cue(lyrics.lines.map { Double($0.milliseconds) / 1000 }) }
        }
    }
}
