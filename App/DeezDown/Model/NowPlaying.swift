import AppKit
import DeezDownKit
import MediaPlayer

/// Mirrors the player into the system's Now Playing, and hands the media keys and Control
/// Center's commands back to it.
final class NowPlaying {
    private struct State: Equatable {
        var track: TrackSummary?
        var duration: Double
        var isPlaying: Bool
    }

    private var published: (state: State, time: Double, at: Date)?
    private var artwork: MPMediaItemArtwork?

    init(player: Player) {
        let commands = MPRemoteCommandCenter.shared()
        Self.handle(commands.playCommand) { _ in player.play() }
        Self.handle(commands.pauseCommand) { _ in player.pause() }
        Self.handle(commands.togglePlayPauseCommand) { _ in player.togglePlayback() }
        Self.handle(commands.nextTrackCommand) { _ in player.next() }
        Self.handle(commands.previousTrackCommand) { _ in player.previous() }
        Self.handle(commands.changePlaybackPositionCommand) { player.seek(to: $0 ?? 0) }

        Task { [weak self] in
            let changes = Observations {
                (State(track: player.queue.current?.track, duration: player.duration, isPlaying: player.isPlaying), player.time)
            }
            for await (state, time) in changes { self?.update(state, time: time) }
        }
    }

    /// The system runs the clock on from the rate, so the info goes out only when the state
    /// changes or the time strays from where that clock would be.
    private func update(_ state: State, time: Double) {
        if let published, published.state == state,
            abs(published.time + (state.isPlaying ? Date.now.timeIntervalSince(published.at) : 0) - time) < 1
        {
            return
        }
        if state.track?.id != published?.state.track?.id { loadArtwork(state.track) }
        published = (state, time, .now)
        publish()
    }

    private func loadArtwork(_ track: TrackSummary?) {
        artwork = nil
        guard let track else { return }
        Task {
            guard let image = await ArtworkLoader.shared.image(for: track.cover, size: 600),
                published?.state.track?.id == track.id
            else { return }
            artwork = Self.artwork(image)
            publish()
        }
    }

    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard let published, let track = published.state.track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: published.state.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: published.time,
            MPNowPlayingInfoPropertyPlaybackRate: published.state.isPlaying ? 1.0 : 0.0,
        ]
        info[MPMediaItemPropertyArtwork] = artwork
        center.nowPlayingInfo = info
        center.playbackState = published.state.isPlaying ? .playing : .paused
    }

    /// MediaPlayer calls in on a queue of its own, so the handler hops to the main actor.
    private nonisolated static func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (Double?) -> Void) {
        command.addTarget { event in
            let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
            Task { @MainActor in action(position) }
            return .success
        }
    }

    /// MediaPlayer asks for the image on a queue of its own.
    private nonisolated static func artwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
