import Foundation

public actor DownloadEngine {
    private struct Job: Sendable {
        var run: Int
        var track: Int
    }

    private struct Entry {
        var item: QueueItem
        /// The preparation under way, unique across the queue; zero when there is none. Cancelling,
        /// removing or retrying an entry ends its run, so work that wakes from an await to find
        /// its run gone knows it has been handed on.
        var run = 0
        var work: Work?

        /// What a resume returns the entry to: its turn in the queue, or the stage its run has reached.
        var resumedStatus: QueueStatus {
            if run == 0 { return .queued }
            return work == nil ? .resolving : .downloading
        }
    }

    /// An entry while it downloads.
    private struct Work {
        struct TrackState {
            /// Playlist entries carry only an album's ID and title; deemix fetches the rest per album.
            var album: Task<Album?, Never>?
            var media: ResolvedMedia?
            var transfer: Task<Bool, any Error>?
        }

        var collection: ResolvedCollection
        var context: DownloadContext
        var extras: CollectionExtras
        var remaining: Int
        /// By the track's place in the collection.
        var tracks: [TrackState]
        var inFlight: [(track: Int, fraction: Double)] = []
        /// Tracks waiting for a worker, which go on waiting while the entry is paused.
        var pending: ArraySlice<Int> = []

        mutating func settle(_ track: Int) {
            inFlight.removeAll { $0.track == track }
            remaining -= 1
        }
    }

    private let session: DeezerSession
    private let queueDirectory: URL?
    private let ledger: DownloadLedger?
    private let artworkStore = ArtworkStore()
    private let downloader = MediaDownloader()
    private let encoder = JSONEncoder()

    private var settings: DownloadSettings
    private var builder: PathBuilder
    /// In queue order, which is the download order.
    private var entries: [Entry] = []
    private var lastRun = 0
    private var activeWorkers = 0
    private var directorRunning = false
    private var lastProgressPublish: ContinuousClock.Instant?
    private var observers: [(id: Int, continuation: AsyncStream<[QueueItem]>.Continuation)] = []
    private var lastObserver = 0

    /// Without a queue directory nothing is persisted, so a one-shot run such as the CLI
    /// cannot overwrite the queue the app restores.
    public init(
        session: DeezerSession, settings: DownloadSettings, queueDirectory: URL? = nil, ledger: DownloadLedger? = nil
    ) async {
        self.session = session
        self.ledger = ledger
        self.settings = settings
        self.settings.repair()
        builder = PathBuilder(settings: self.settings)
        self.queueDirectory = queueDirectory
        if let queueDirectory {
            try? FileManager.default.createDirectory(at: queueDirectory, withIntermediateDirectories: true)
        }
        restore()
    }

    // MARK: - Observation

    public var queue: [QueueItem] { entries.map(\.item) }

    /// Each snapshot is the whole queue, so a slow reader skips straight to the latest.
    public func events() -> AsyncStream<[QueueItem]> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            lastObserver += 1
            let id = lastObserver
            observers.append((id, continuation))
            continuation.yield(queue)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeObserver(id) }
            }
        }
    }

    private func removeObserver(_ id: Int) {
        observers.removeAll { $0.id == id }
    }

    private func publish() {
        let snapshot = queue
        for observer in observers { observer.continuation.yield(snapshot) }
    }

    /// Settings arrive as typed, so the engine makes them usable itself.
    public func updateSettings(_ newValue: DownloadSettings) {
        settings = newValue
        settings.repair()
        builder = PathBuilder(settings: settings)
        pump()
    }

    // MARK: - Queueing

    /// Asking again for something that failed or was cancelled starts it over; anything else
    /// already queued only notes who else asked. Returns what was queued.
    @discardableResult
    public func enqueue(_ links: [DeezerLink], format requested: TrackFormat? = nil) async throws -> [String] {
        guard let user = await session.user else { throw DeezerError.notLoggedIn }
        var format = requested ?? settings.maxBitrate
        if !user.canStream(format) {
            guard settings.fallbackBitrate else { throw DownloadFailure(.wrongLicense) }
            format = user.highestAvailableFormat
        }

        var expanded: [QueueItem] = []
        for link in links { expanded += try await expand(link, format: format) }

        var added: [Int] = []
        var adopted: [Int] = []
        for item in expanded {
            guard let index = entries.firstIndex(where: { $0.item.id == item.id }) else {
                entries.append(Entry(item: item))
                added.append(entries.count - 1)
                continue
            }
            let isNew = !item.parents.isSubset(of: entries[index].item.parents)
            entries[index].item.parents.formUnion(item.parents)
            if entries[index].item.canRetry {
                entries[index].item.reset(to: .queued)
                added.append(index)
            } else if isNew {
                adopted.append(index)
            }
        }
        guard !added.isEmpty || !adopted.isEmpty else { return [] }
        persist(added + adopted)
        persistOrder()
        publish()
        pump()
        return added.map { entries[$0].item.id }
    }

    /// Artist links become one queue entry per album, named from the discography listing.
    /// Reading each album's tracks here would double every request the queue is about to
    /// make anyway.
    private func expand(_ link: DeezerLink, format: TrackFormat) async throws -> [QueueItem] {
        guard case .artist(let id, let tab) = link else {
            return [
                QueueItem(
                    link: link, title: link.placeholderTitle, subtitle: "Looking up tracks…",
                    cover: Artwork(md5: "", kind: .cover), format: format
                )
            ]
        }
        async let artistTask = session.artistData(id: id)
        let albums = ArtistTab.sorting(try await session.artistDiscography(id: id), artistID: id)[tab]
        guard !albums.isEmpty else { throw DownloadFailure(.noReleases(tab)) }
        let artist = (try? await artistTask).map(ArtistRef.init(gateway:))
        return albums.map {
            QueueItem(
                link: .album($0.id), title: $0.title, subtitle: $0.artist, cover: $0.cover, format: format,
                totalTracks: $0.trackCount, parents: [link], rootArtist: artist
            )
        }
    }

    /// The places of `ids` in the queue, or of the whole queue given none. A user picks a
    /// handful, so they are found by a scan.
    private func indices(_ ids: [String]?, where include: (QueueItem) -> Bool) -> [Int] {
        entries.indices.filter { include(entries[$0].item) && ids?.contains(entries[$0].item.id) ?? true }
    }

    /// Where the entry running `run` is now, if it still is.
    private func current(_ run: Int) -> Int? {
        entries.firstIndex { $0.run == run }
    }

    /// Cancelling, pausing, resuming and retrying act on `ids`, or on the whole queue given none.
    public func cancel(_ ids: [String]? = nil) {
        let unfinished = indices(ids) { !$0.status.isFinished }
        guard !unfinished.isEmpty else { return }
        for index in unfinished {
            stopWork(index)
            entries[index].item.status = .canceled
        }
        persist(unfinished)
        publish()
        pump()
    }

    public func remove(_ ids: [String]) {
        let removed = indices(ids) { _ in true }
        for index in removed { stopWork(index) }
        discard(removed)
    }

    public func clearFinished() {
        discard(indices(nil, where: \.canClear))
    }

    /// Drops waiting tracks with the entry's work and aborts transfers in flight, so nothing more
    /// lands on disk for it.
    private func stopWork(_ index: Int) {
        entries[index].run = 0
        guard let stopped = entries[index].work else { return }
        entries[index].work = nil
        for track in stopped.tracks {
            track.album?.cancel()
            track.transfer?.cancel()
        }
    }

    /// `indices` in ascending order, as `indices(_:where:)` gives them.
    private func discard(_ indices: [Int]) {
        guard !indices.isEmpty else { return }
        for index in indices.reversed() {
            if let file = queueFile(entries[index].item.id) { try? FileManager.default.removeItem(at: file) }
            entries.remove(at: index)
        }
        persistOrder()
        publish()
    }

    /// Pausing stops the tracks in flight too, which start over on resume: a whole album is often
    /// in flight at once, so letting them finish would not pause it.
    public func pause(_ ids: [String]? = nil) {
        let pausable = indices(ids, where: \.canPause)
        guard !pausable.isEmpty else { return }
        for index in pausable {
            entries[index].work?.tracks.forEach { $0.transfer?.cancel() }
            entries[index].work?.inFlight.removeAll()
            entries[index].item.status = .paused
            refreshProgress(index)
        }
        persist(pausable)
        publish()
    }

    public func resume(_ ids: [String]? = nil) {
        let paused = indices(ids, where: \.canResume)
        guard !paused.isEmpty else { return }
        for index in paused { entries[index].item.status = entries[index].resumedStatus }
        persist(paused)
        publish()
        pump()
    }

    public func retry(_ ids: [String]? = nil) {
        let failed = indices(ids, where: \.canRetry)
        guard !failed.isEmpty else { return }
        for index in failed { entries[index].item.reset(to: .queued) }
        persist(failed)
        publish()
        pump()
    }

    // MARK: - Scheduling

    private func pump() {
        startDirectorIfNeeded()
        startWorkersIfNeeded()
    }

    /// Tracks waiting in entries that are downloading.
    private var ready: Int {
        entries.reduce(0) { $1.item.status == .downloading ? $0 + ($1.work?.pending.count ?? 0) : $0 }
    }

    private func startDirectorIfNeeded() {
        guard !directorRunning, entries.contains(where: { $0.item.status == .queued }),
            ready < settings.queueConcurrency * 4
        else { return }
        directorRunning = true
        Task { await runDirector() }
    }

    private func runDirector() async {
        while ready < settings.queueConcurrency * 4,
            let index = entries.firstIndex(where: { $0.item.status == .queued })
        {
            await prepare(index)
            startWorkersIfNeeded()
        }
        directorRunning = false
    }

    private func startWorkersIfNeeded() {
        guard activeWorkers < settings.queueConcurrency else { return }
        let wanted = min(settings.queueConcurrency, activeWorkers + ready)
        while activeWorkers < wanted {
            activeWorkers += 1
            Task { await runWorker() }
        }
    }

    /// Each job taken lets the director look further ahead, and a change in concurrency take
    /// effect, without waiting for the entry to run dry.
    private func runWorker() async {
        while activeWorkers <= settings.queueConcurrency, let job = nextJob() {
            pump()
            await perform(job)
        }
        activeWorkers -= 1
        pump()
    }

    private func nextJob() -> Job? {
        for index in entries.indices where entries[index].item.status == .downloading {
            if let track = entries[index].work?.pending.popFirst() { return Job(run: entries[index].run, track: track) }
        }
        return nil
    }

    // MARK: - Preparation

    private func prepare(_ index: Int) async {
        let item = entries[index].item
        guard item.status == .queued else { return }
        lastRun += 1
        let run = lastRun
        entries[index].run = run
        entries[index].item.status = .resolving
        publish()

        do {
            let collection = try await LinkResolver(session: session).resolve(item.link)
            guard let index = current(run) else { return }

            let count = collection.tracks.count
            let albums = collection.playlist == nil ? Array(repeating: nil, count: count) : prefetchAlbums(of: collection.tracks)
            // The albums start loading while the streams resolve; cancelling drops them with the work.
            entries[index].work = Work(
                collection: collection,
                context: DownloadContext(
                    playlist: collection.playlist,
                    isSingleTrackDownload: collection.isSingleTrack,
                    rootArtist: item.rootArtist ?? collection.rootArtist,
                    format: item.format
                ),
                extras: CollectionExtras(trackCount: count),
                remaining: count,
                tracks: albums.map { Work.TrackState(album: $0) }
            )

            // As in deemix, a search for a stand-in uses the metadata as Deezer gave it.
            let resolved = try await MediaResolver(session: session, settings: settings)
                .resolve(collection.tracks, format: item.format)
            guard let index = current(run) else { return }

            entries[index].item.title = collection.title
            entries[index].item.subtitle = collection.subtitle
            entries[index].item.cover = collection.cover
            entries[index].item.totalTracks = count

            var jobs: [Int] = []
            for (track, outcome) in resolved.enumerated() {
                switch outcome {
                case .success(let media):
                    if media.track.searched {
                        entries[index].work?.extras.searched.append("\(media.track.mainArtist.name) - \(media.track.title)")
                    }
                    entries[index].work?.tracks[track].media = media
                    jobs.append(track)
                case .failure(let failure):
                    record(index, track: track, failure: failure, for: collection.tracks[track].applying(settings))
                }
            }
            entries[index].work?.pending = jobs[...]
            if entries[index].item.status != .paused { entries[index].item.status = .downloading }
            persist([index])
            publish()
            await finishIfDone(index)
        } catch {
            guard let index = current(run) else { return }
            stopWork(index)
            entries[index].item.status = .failed
            entries[index].item.issues = [
                TrackIssue(id: item.id, title: item.title, artist: item.subtitle, message: error.localizedDescription)
            ]
            persist([index])
            publish()
        }
    }

    /// Each album once, in track order and a few at a time, so the workers seldom wait and the
    /// public API's rate limit is shared rather than swamped. Tracks of one album share its task.
    private func prefetchAlbums(of tracks: [Track]) -> [Task<Album?, Never>?] {
        let width = 6
        var byID: [String: Task<Album?, Never>] = [:]
        var started: [Task<Album?, Never>] = []
        return tracks.map { track in
            let id = track.album.id
            guard id != "0" else { return nil }
            if let task = byID[id] { return task }
            let earlier = started.count >= width ? started[started.count - width] : nil
            let task = Task { [session] in
                _ = await earlier?.value
                return try? await session.enrichedAlbum(id: id).album
            }
            byID[id] = task
            started.append(task)
            return task
        }
    }

    // MARK: - Track execution

    private func perform(_ job: Job) async {
        // Only what the track needs: a copy of the whole work held across the awaits below would
        // make every track's bookkeeping copy the entry's arrays instead of writing in place.
        guard let index = current(job.run), let state = entries[index].work?.tracks[job.track],
            let context = entries[index].work?.context, let media = state.media
        else { return }
        let format = media.format
        var track = media.track
        if let enriched = await state.album?.value { track.album = enriched }
        track = track.applying(settings)

        let builder = self.builder
        let namesBPM = track.bpm == 0 && builder.filename(for: context).uses(.bpm)
        if namesBPM { track.bpm = await session.publicTrackBPM(id: track.id) ?? 0 }
        guard let index = current(job.run) else { return }
        guard entries[index].item.status != .paused else {
            entries[index].work?.pending.append(job.track)
            return
        }

        let destination = builder.paths(for: track, context: context)
        let base = destination.directory.appending(path: destination.filename)
        let lrcFile = base.appendingPathExtension("lrc")
        let decision = OverwritePolicy.decide(
            base: base, format: format, duration: track.duration, mode: settings.overwriteFile
        )

        let file: URL
        let needsAudio: Bool
        switch decision {
        // A file that is already there needs no BPM, no cover and, unless its .lrc is missing,
        // no lyrics.
        case .skip(let existing):
            let writesLRC =
                settings.syncedLyrics && !FileManager.default.fileExists(atPath: lrcFile.path(percentEncoded: false))
            let found = writesLRC ? await Self.lyrics(for: track, session: session) : nil
            guard let index = current(job.run) else { return }
            if let found { try? LRCWriter.write(found, to: lrcFile, overwrite: false) }
            entries[index].work?.extras.noteArtwork(for: track, at: destination, context: context, builder: builder)
            complete(job, at: index, file: existing)
            return await finishIfDone(index)
        case .tagOnly(let existing): (file, needsAudio) = (existing, false)
        case .download(let target): (file, needsAudio) = (target, true)
        }

        // Fetched while the audio's request goes out, so the tags can go in ahead of the audio.
        let settings = self.settings
        let tagging = Task { [session, artworkStore, track] in
            await Self.tags(
                for: track, format: format, fetchingBPM: !namesBPM, settings: settings, session: session,
                artworkStore: artworkStore
            )
        }

        let tagged: Bool
        if needsAudio {
            let transfer = Task { [downloader] in
                try await downloader.download(
                    media, to: file,
                    layout: { await withTaskCancellationHandler { await tagging.value.layout } onCancel: { tagging.cancel() } }
                ) { fraction in
                    Task { await self.report(job, fraction: fraction) }
                }
            }
            entries[index].work?.tracks[job.track].transfer = transfer
            let outcome = await transfer.result
            // A cancelled entry has already dropped its transfers, and a retry may have begun new ones.
            guard let index = current(job.run) else { return tagging.cancel() }
            entries[index].work?.tracks[job.track].transfer = nil
            switch outcome {
            case .success(let wentIn): tagged = wentIn
            case .failure(let error):
                tagging.cancel()
                // Only a pause cancels a transfer whose run is still current; the track waits for resume.
                // A tick that landed after a quick resume would otherwise count it as part done.
                if error is CancellationError {
                    entries[index].work?.inFlight.removeAll { $0.track == job.track }
                    entries[index].work?.pending.append(job.track)
                    return
                }
                record(index, track: job.track, failure: DownloadFailure(error), for: track)
                return await finishIfDone(index)
            }
        } else {
            tagged = (try? await Tagger.retag(file, with: tagging.value.layout)) ?? false
        }

        let tags = await tagging.value
        track = tags.track
        if settings.finderArtwork, let image = tags.image, FinderIcon.isNeeded(for: format), current(job.run) != nil {
            await FinderIcon.apply(image, to: file)
        }
        guard let index = current(job.run) else { return }
        if settings.syncedLyrics, let lyrics = track.lyrics, !lyrics.lines.isEmpty {
            try? LRCWriter.write(
                lyrics, to: lrcFile,
                overwrite: settings.overwriteFile == .overwrite || settings.overwriteFile == .tagsOnly
            )
        }
        if !tagged { entries[index].work?.extras.fail(track, "Could not write its \(format.fileExtension.uppercased()) tags") }
        entries[index].work?.extras.noteArtwork(for: track, at: destination, context: context, builder: builder)
        complete(job, at: index, file: file)
        await finishIfDone(index)
    }

    private static func lyrics(for track: Track, session: DeezerSession) async -> Lyrics? {
        if let lyrics = track.lyrics { return lyrics }
        guard track.lyricsID != "0" else { return nil }
        return (try? await session.lyrics(trackID: track.id)).map(Lyrics.init(results:))
    }

    private struct Tags: Sendable {
        var track: Track
        var image: Data?
        var layout: TagSplicer.Layout
    }

    /// What tagging adds to a track beyond its record, its BPM, lyrics and cover, and the tags
    /// laid out from them.
    private static func tags(
        for track: Track, format: TrackFormat, fetchingBPM: Bool, settings: DownloadSettings,
        session: DeezerSession, artworkStore: ArtworkStore
    ) async -> Tags {
        let needsLyrics = settings.tags[.lyrics] || settings.tags[.syncedLyrics] || settings.syncedLyrics
        async let bpm = settings.tags[.bpm] && track.bpm == 0 && fetchingBPM ? session.publicTrackBPM(id: track.id) : nil
        async let lyrics = needsLyrics ? lyrics(for: track, session: session) : nil
        async let image =
            settings.tags[.cover]
            ? artworkStore.image(
                track.album.cover, size: settings.embeddedArtworkSize, format: settings.embeddedArtworkFormat)
            : nil
        var track = track
        track.bpm = await bpm ?? track.bpm
        track.lyrics = await lyrics ?? track.lyrics
        let cover = await image
        return Tags(
            track: track, image: cover,
            layout: await Tagger.layout(track, format: format, artwork: cover, settings: settings)
        )
    }

    /// Eight tracks reporting every percent is a few hundred snapshots a second, and the
    /// screen can show one per frame. Whatever a tick drops, the next one carries, and
    /// finishing a track always publishes.
    private func report(_ job: Job, fraction: Double) {
        // A tick that arrives after its transfer has ended has nothing left to report.
        guard let index = current(job.run), entries[index].item.status == .downloading,
            entries[index].work?.tracks[job.track].transfer != nil
        else { return }
        if let place = entries[index].work?.inFlight.firstIndex(where: { $0.track == job.track }) {
            entries[index].work?.inFlight[place].fraction = fraction
        } else {
            entries[index].work?.inFlight.append((job.track, fraction))
        }
        refreshProgress(index)

        let now = ContinuousClock.now
        if let last = lastProgressPublish, now - last < .milliseconds(50) { return }
        lastProgressPublish = now
        publish()
    }

    private func refreshProgress(_ index: Int) {
        let item = entries[index].item
        guard item.totalTracks > 0 else { return entries[index].item.progress = 0 }
        let inFlight = entries[index].work?.inFlight.reduce(0) { $0 + $1.fraction } ?? 0
        let done = Double(item.completedTracks + item.failedTracks) + inFlight
        entries[index].item.progress = min(1, done / Double(item.totalTracks))
    }

    private func complete(_ job: Job, at index: Int, file: URL) {
        entries[index].work?.extras.files[job.track] = file
        entries[index].work?.settle(job.track)
        entries[index].item.completedTracks += 1
        if entries[index].item.destination == nil { entries[index].item.destination = file.deletingLastPathComponent() }
        // Under the track as it was asked for, which a stand-in found by search would not be.
        if let ledger, let track = entries[index].work?.collection.tracks[job.track] {
            Task { await ledger.record(.track(track.id), at: file) }
        }
        refreshProgress(index)
        publish()
    }

    private func record(_ index: Int, track position: Int, failure: DownloadFailure, for track: Track) {
        entries[index].work?.settle(position)
        entries[index].work?.extras.fail(track, failure.localizedDescription)
        entries[index].item.failedTracks += 1
        entries[index].item.issues.append(
            TrackIssue(id: track.id, title: track.title, artist: track.mainArtist.name, message: failure.localizedDescription)
        )
        refreshProgress(index)
        publish()
    }

    // MARK: - Completion

    /// An entry is done once every track is, paused or not: pausing holds back tracks that
    /// have not started, and there are none left. Nothing settles after the last track, so one
    /// call alone gets past the guard and extras are written once. The run and its work last
    /// until they are, so an entry cancelled meanwhile is not marked complete, and one paused
    /// and resumed meanwhile goes back to finishing rather than to the queue.
    private func finishIfDone(_ index: Int) async {
        guard let done = entries[index].work, done.remaining <= 0 else { return }
        let run = entries[index].run
        for track in done.tracks { track.album?.cancel() }
        await done.extras.write(
            for: entries[index].item, from: done.collection, context: done.context, builder: builder,
            artworkStore: artworkStore
        )

        guard let index = current(run) else { return }
        entries[index].run = 0
        entries[index].work = nil
        let item = entries[index].item
        entries[index].item.status = item.failedTracks == 0 ? .completed : (item.completedTracks == 0 ? .failed : .withErrors)
        entries[index].item.progress = 1
        // A lone track is already down as its file.
        if item.failedTracks == 0, case .album = item.link, !done.collection.isSingleTrack, let ledger,
            let folder = item.destination
        {
            Task { await ledger.record(item.link, at: folder) }
        }
        persist([index])
        publish()
        pump()
    }

    // MARK: - Persistence

    private var orderFile: URL? { queueDirectory?.appending(path: "order.json") }

    private func queueFile(_ id: String) -> URL? {
        queueDirectory?.appending(path: "\(id).json")
    }

    /// Only what changed goes to disk, so a finished track costs one write rather than one per
    /// queued entry.
    private func persist(_ indices: [Int]) {
        for index in indices {
            guard let file = queueFile(entries[index].item.id) else { continue }
            try? encoder.encode(entries[index].item).write(to: file, options: .atomic)
        }
    }

    private func persistOrder() {
        guard let orderFile else { return }
        try? encoder.encode(entries.map(\.item.id)).write(to: orderFile, options: .atomic)
    }

    /// Restores the queue without starting it, as deemix does. Anything unfinished comes
    /// back paused, so it reads as waiting on the user and Resume picks it up.
    private func restore() {
        let decoder = JSONDecoder()
        guard let orderFile, let data = try? Data(contentsOf: orderFile),
            let saved = try? decoder.decode([String].self, from: data)
        else { return }

        for id in saved {
            guard let file = queueFile(id), let itemData = try? Data(contentsOf: file),
                var item = try? decoder.decode(QueueItem.self, from: itemData)
            else { continue }
            if !item.status.isFinished { item.reset(to: .paused) }
            entries.append(Entry(item: item))
        }
    }
}
