import AVFoundation
import DeezDownKit
import SwiftUI

/// Plays the queue through AVPlayer. Tracks stream whole at the download quality; one that can't
/// falls back to its 30-second preview.
@Observable
final class Player {
    /// Editing the queue plays its current entry whenever that changes.
    var queue: PlayQueue {
        get { order }
        set {
            let current = order.current
            order = newValue
            if order.current != current { start(order.current?.track) } else { prefetch() }
        }
    }
    private var order = PlayQueue()
    /// Apart from `queue`, so what only asks which track is current doesn't redraw as it's edited.
    private(set) var currentTrackID: String?
    /// What the user asked for; the audio may still be loading.
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    /// A 30-second preview is standing in for the current track.
    private(set) var isPreview = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    /// From 0 to 1, and remembered between launches. Setting it is asking to hear it.
    var volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 1 {
        didSet {
            avPlayer.volume = Float(volume)
            UserDefaults.standard.set(volume, forKey: "volume")
            if isMuted { isMuted = false }
        }
    }
    var isMuted = false {
        didSet { avPlayer.isMuted = isMuted }
    }

    @ObservationIgnored var settings: DownloadSettings

    private let avPlayer = AVPlayer()
    private let streamer: TrackStreamer
    private let toasts: Toasts
    /// The current track's stream and the next one's. The asset's loader holds its stream only
    /// weakly, so this is what keeps it alive.
    @ObservationIgnored private var streams: [String: Task<TrackStream, any Error>] = [:]
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var prefetching: Task<Void, Never>?
    @ObservationIgnored private var itemStatus: NSKeyValueObservation?
    /// Counts asks to play something now, so tracks that arrive after a later ask stay out.
    @ObservationIgnored private var asksToPlay = 0

    init(session: DeezerSession, settings: DownloadSettings, toasts: Toasts) {
        streamer = TrackStreamer(session: session)
        self.settings = settings
        self.toasts = toasts
        avPlayer.volume = Float(volume)
        avPlayer.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 2), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) {
            [weak self] note in
            let ended = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { self?.end(ended) }
        }
        itemStatus = avPlayer.observe(\.currentItem?.status) { @Sendable [weak self] player, _ in
            guard let item = player.currentItem, item.status == .failed else { return }
            let (failed, error) = (ObjectIdentifier(item), item.error)
            Task { @MainActor in
                guard let self, self.isShowing(failed) else { return }
                self.fail(error)
            }
        }
    }

    func isCurrent(_ track: TrackSummary) -> Bool { currentTrackID == track.id }

    // MARK: - Queue

    /// Places tracks as the queue does, saying where they went when they don't play at once.
    func place(_ tracks: [TrackSummary], _ placement: PlayQueue.Placement, from start: Int = 0) {
        if placement == .now { asksToPlay += 1 }
        let current = queue.current
        queue.place(tracks, placement, from: start)
        guard queue.current == current, !tracks.isEmpty else { return }
        let count = tracks.count
        toasts.show(
            placement == .next
                ? count == 1 ? "Playing next" : "\(count) tracks playing next"
                : count == 1 ? "Added to the queue" : "Added \(count) tracks to the queue"
        )
    }

    /// One track plays on into the list it sits in; several play as picked.
    func play(_ tracks: [TrackSummary], within context: [TrackSummary]) {
        if tracks.count == 1, let start = context.firstIndex(where: { $0.id == tracks[0].id }) {
            place(context, .now, from: start)
        } else {
            place(tracks, .now)
        }
    }

    /// Places tracks still to be fetched, unless asked to play now and something else has been since.
    func place(_ placement: PlayQueue.Placement, fetching fetch: () async throws -> [TrackSummary]) async throws {
        if placement == .now { asksToPlay += 1 }
        let ask = asksToPlay
        let tracks = try await fetch()
        guard placement != .now || ask == asksToPlay else { return }
        place(tracks, placement)
    }

    // MARK: - Transport

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard let track = queue.current?.track else { return }
        // The queue ran out, or the track couldn't be played: start it over.
        guard avPlayer.currentItem != nil else { return start(track) }
        isPlaying = true
        avPlayer.play()
    }

    func pause() {
        isPlaying = false
        isBuffering = false
        avPlayer.pause()
    }

    func next() { move(.forward) }

    /// Back to the start of the track, unless it has only just begun.
    func previous() {
        if time > 3 || queue.peek(.back) == nil { seek(to: 0) } else { move(.back) }
    }

    func seek(to seconds: Double) {
        time = seconds
        avPlayer.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    /// Landing on the entry already current plays it again; leaving the queue stops at the start
    /// of the last track.
    private func move(_ move: PlayQueue.Move) {
        let current = queue.current
        guard queue.step(move) else {
            pause()
            return seek(to: 0)
        }
        guard queue.current == current else { return }
        seek(to: 0)
        play()
    }

    // MARK: - Loading

    /// Swaps the audio over to `track`, or to silence.
    private func start(_ track: TrackSummary?) {
        loading?.cancel()
        avPlayer.replaceCurrentItem(with: nil)
        if track?.id != currentTrackID { currentTrackID = track?.id }
        isPlaying = track != nil
        isBuffering = track != nil
        isPreview = false
        time = 0
        duration = Double(track?.duration ?? 0)
        if let track {
            let stream = stream(for: track)
            loading = Task {
                do {
                    let stream = try await stream.value
                    guard !Task.isCancelled else { return }
                    show(AVPlayerItem(asset: stream.asset))
                } catch {
                    if !Task.isCancelled { fail(error) }
                }
            }
        }
        prefetch()
    }

    private func stream(for track: TrackSummary) -> Task<TrackStream, any Error> {
        if let stream = streams[track.id] { return stream }
        let stream = Task { [streamer, settings] in try await streamer.stream(track.id, settings: settings) }
        streams[track.id] = stream
        return stream
    }

    /// Once the current track is all in, fetches the next, so it starts the moment it comes up.
    /// Streams for anything else are let go.
    private func prefetch() {
        prefetching?.cancel()
        let current = queue.current?.track.id, upcoming = queue.peek(.forward)?.track
        streams = streams.filter { $0.key == current || $0.key == upcoming?.id }
        guard let current, let upcoming, let playing = streams[current] else { return }
        prefetching = Task {
            await (try? playing.value)?.loaded()
            guard !Task.isCancelled else { return }
            do {
                try await stream(for: upcoming).value.load()
            } catch {
                // Tried again when it comes up, in case the failure passes.
                streams[upcoming.id] = nil
            }
        }
    }

    private func show(_ item: AVPlayerItem) {
        avPlayer.replaceCurrentItem(with: item)
        if isPlaying { avPlayer.play() }
    }

    private func isShowing(_ item: ObjectIdentifier?) -> Bool {
        avPlayer.currentItem.map(ObjectIdentifier.init) == item
    }

    private func end(_ item: ObjectIdentifier?) {
        if isShowing(item) { move(.ended) }
    }

    /// Plays the preview in place of a track that won't stream, or else moves on.
    private func fail(_ error: (any Error)?) {
        guard let track = queue.current?.track else { return }
        streams[track.id] = nil
        let reason = error?.localizedDescription ?? "The stream stopped"
        if !isPreview, let preview = track.previewURL {
            isPreview = true
            toasts.show("Playing a preview of “\(track.title)”: \(reason)", .failure)
            show(AVPlayerItem(url: preview))
        } else {
            toasts.show("Couldn't play “\(track.title)”: \(reason)", .failure)
            avPlayer.replaceCurrentItem(with: nil)
            move(.failed)
        }
    }

    private func tick(_ time: CMTime) {
        self.time = time.seconds
        let buffering = avPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if buffering != isBuffering { isBuffering = buffering }
        if let length = avPlayer.currentItem?.duration.seconds, length.isFinite, length != duration { duration = length }
    }

    /// Takes `time` at each of `seconds` too, between its half-second ticks, for as long as the
    /// cues are kept.
    func cue(_ seconds: [Double]) -> Cues? {
        guard !seconds.isEmpty else { return nil }
        let times = seconds.map { NSValue(time: CMTime(seconds: $0, preferredTimescale: 1000)) }
        let observer = avPlayer.addBoundaryTimeObserver(forTimes: times, queue: .main) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = self.avPlayer.currentTime().seconds
            }
        }
        return Cues(player: avPlayer, observer: observer)
    }

    final class Cues {
        private let player: AVPlayer
        private let observer: Any

        fileprivate init(player: AVPlayer, observer: Any) {
            self.player = player
            self.observer = observer
        }

        isolated deinit { player.removeTimeObserver(observer) }
    }
}
