import DeezDownKit
import SwiftUI

/// What the sidebar, menus and toolbar show about the queue. Progress changes the queue many
/// times a second but this rarely, so views that need only this don't redraw on every tick.
struct QueueSummary: Equatable {
    var isEmpty = true
    var active = 0
    var canPause = false
    var canResume = false
    var canRetry = false
    var canClear = false

    /// One pass over the queue, which can be thousands of entries long.
    init(_ queue: [QueueItem] = []) {
        isEmpty = queue.isEmpty
        for item in queue {
            if !item.status.isFinished { active += 1 }
            canPause = canPause || item.canPause
            canResume = canResume || item.canResume
            canRetry = canRetry || item.canRetry
            canClear = canClear || item.canClear
        }
    }
}

/// How everything queued under one link is going, taken as one: an artist's link stands for
/// each album it has asked for.
struct DownloadState: Equatable {
    /// In the order one entry outranks another when several share a link.
    enum Phase: Comparable { case done, failed, waiting, downloading }

    static let waiting = DownloadState(phase: .waiting, total: 0)
    static let done = DownloadState(phase: .done, total: 1)

    private(set) var phase: Phase
    private var entries = 1
    private var total: Double

    var progress: Double { total / Double(entries) }
    var isUnfinished: Bool { phase == .waiting || phase == .downloading }

    mutating func merge(_ other: DownloadState) {
        phase = max(phase, other.phase)
        entries += other.entries
        total += other.total
    }
}

extension DownloadState {
    init(_ item: QueueItem) {
        let phase: Phase =
            switch item.status {
            case .completed: .done
            case .withErrors, .failed, .canceled: .failed
            case .queued, .resolving: .waiting
            case .downloading, .paused: .downloading
            }
        self.init(phase: phase, total: item.status.isFinished ? 1 : item.progress)
    }
}

extension [DeezerLink: DownloadState] {
    /// An album counts towards each artist link that asked for it as well as its own.
    init(_ queue: [QueueItem]) {
        self.init(minimumCapacity: queue.count)
        for item in queue {
            let state = DownloadState(item)
            add(state, to: item.link)
            for parent in item.parents { add(state, to: parent) }
        }
    }

    private mutating func add(_ state: DownloadState, to link: DeezerLink) {
        if self[link]?.merge(state) == nil { self[link] = state }
    }
}

@Observable
final class AppModel {
    enum SignInState: Equatable {
        case signedOut
        case signingIn
        case signedIn(DeezerUser)
        case failed(String)

        var user: DeezerUser? {
            if case .signedIn(let user) = self { return user }
            return nil
        }
    }

    /// A menu command on its way to the window that can act on it. The id makes pressing
    /// the same shortcut twice two separate events.
    struct Command: Equatable {
        enum Kind: Equatable { case findInSearch, showDownloads, toggle(Navigator.Panel), toggleNowPlaying }
        var kind: Kind
        var id = UUID()
    }

    private(set) var signInState: SignInState = .signedOut
    private(set) var command: Command?
    private(set) var queue: [QueueItem] = [] {
        didSet {
            let summary = QueueSummary(queue)
            if summary != self.summary { self.summary = summary }
            let downloads = [DeezerLink: DownloadState](queue)
            if downloads != self.downloads { self.downloads = downloads }
        }
    }
    private(set) var summary = QueueSummary()
    private var downloads: [DeezerLink: DownloadState] = [:]
    /// What's on disk and where, whether or not it's still in the queue.
    private(set) var downloaded: [DeezerLink: URL] = [:]
    /// Links a download button has asked for that the engine has yet to answer.
    private var requesting: Set<DeezerLink> = []
    private(set) var isRestoring = true

    let session: DeezerSession
    let library: DeezerLibrary
    let toasts: Toasts
    let player: Player
    let lyrics: NowPlayingLyrics
    let cache: LibraryCache

    private let paths = AppPaths()
    private let credentials: CredentialStore
    private let settingsStore: SettingsStore
    private let ledger: DownloadLedger
    private var engine: DownloadEngine?
    private var queueObserver: Task<Void, Never>?
    private var settingsWrite: Task<Void, Never>?
    private let nowPlaying: NowPlaying

    init() {
        credentials = CredentialStore(paths: paths)
        settingsStore = SettingsStore(paths: paths)
        ledger = DownloadLedger(file: paths.ledgerFile)
        let settings = settingsStore.load()
        let session = DeezerSession()
        let toasts = Toasts()
        let library = DeezerLibrary(session: session)
        let player = Player(session: session, settings: settings, toasts: toasts)
        self.settings = settings
        self.session = session
        self.toasts = toasts
        self.library = library
        self.player = player
        cache = LibraryCache(library: library)
        lyrics = NowPlayingLyrics(player: player, library: library)
        nowPlaying = NowPlaying(player: player)
        Task { [ledger] in
            await ledger.prune()
            for await snapshot in ledger.snapshots { downloaded = snapshot }
        }
        // Coming back to the app is when files may have been moved or deleted behind its back.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) {
            [ledger] _ in Task { await ledger.prune() }
        }
        // Here rather than when a window appears: a window reopened from the Dock would sign in
        // again and start a second engine on the same queue.
        Task {
            if let stored = await credentials.arl() { await signIn(arl: stored, remember: false) }
            isRestoring = false
        }
    }

    func stopRestoring() { isRestoring = false }

    var user: DeezerUser? { signInState.user }
    var isSignedIn: Bool { user != nil }

    // MARK: - Session

    /// Signed in only once the engine is up, so whoever is signed in can download, and signing
    /// out can't come between the two and leave an engine running.
    func signIn(arl: String, remember: Bool = true) async {
        guard !isSignedIn, signInState != .signingIn else { return }
        signInState = .signingIn
        do {
            let user = try await session.login(arl: arl)
            if remember { try? await credentials.save(arl: arl) }
            await startEngine()
            signInState = .signedIn(user)
        } catch {
            signInState = .failed(error.localizedDescription)
        }
    }

    func signOut() {
        queueObserver?.cancel()
        queueObserver = nil
        if let engine { Task { await engine.cancel() } }
        engine = nil
        queue = []
        player.queue.clear()
        cache.invalidate()
        signInState = .signedOut
        Task { await session.logout() }
        Task {
            do { try await credentials.clear() } catch {
                toasts.show("Couldn't forget the sign-in: \(error.localizedDescription)", .failure)
            }
        }
    }

    private func startEngine() async {
        let engine = await DownloadEngine(
            session: session, settings: settings, queueDirectory: paths.queueDirectory, ledger: ledger
        )
        self.engine = engine
        queueObserver = Task { [weak self] in
            for await snapshot in await engine.events() {
                guard !Task.isCancelled else { return }
                self?.queue = snapshot
            }
        }
    }

    // MARK: - Settings

    /// Settings change on every keystroke in a template field, so each change schedules one
    /// coalesced write. The store and the engine repair what they are given, never the
    /// bindings: clearing a field to retype it would otherwise refill it mid-word.
    var settings: DownloadSettings {
        didSet {
            player.settings = settings
            settingsWrite?.cancel()
            settingsWrite = Task { [settingsStore, engine, settings] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                try? settingsStore.save(settings)
                await engine?.updateSettings(settings)
            }
        }
    }

    func resetSettings() {
        settings = DownloadSettings()
        toasts.show("Settings reset to defaults", .success)
    }

    // MARK: - Playback

    /// Plays an album, a playlist or an artist's top tracks, or queues them.
    func play(_ route: Route, _ placement: PlayQueue.Placement) async {
        do {
            try await player.place(placement) {
                switch route {
                case .album(let id): try await cache.load(.album(id)).tracks
                case .playlist(let id): try await cache.load(.playlist(id)).tracks
                case .artist(let id): try await cache.load(.artist(id)).topTracks
                }
            }
        } catch {
            toasts.show(error.localizedDescription, .failure)
        }
    }

    // MARK: - Downloads

    func downloadState(_ link: DeezerLink) -> DownloadState? {
        if requesting.contains(link) { return .waiting }
        return downloads[link] ?? (downloaded[link] == nil ? nil : .done)
    }

    /// Of what's queued or on disk, only what failed can be asked for again.
    func download(_ link: DeezerLink) {
        if let state = downloadState(link), state.phase != .failed { return }
        requesting.insert(link)
        Task {
            await enqueue([link])
            // Read rather than waited for: the queue's own snapshot can land after the request
            // ends, and the button would flash back to idle in between. A sign-out can land first.
            if let engine, case let snapshot = await engine.queue, engine === self.engine { queue = snapshot }
            requesting.remove(link)
        }
    }

    /// A selection is queued in one go: one round trip, and one message rather than one
    /// per track.
    func enqueue(_ links: [DeezerLink]) async {
        guard !links.isEmpty else { return }
        guard let engine else {
            toasts.show("Sign in to download", .failure)
            return
        }
        do {
            let added = try await engine.enqueue(links)
            if added.isEmpty {
                toasts.show("Already in the queue")
            } else {
                toasts.show(
                    added.count == 1 ? "Added to downloads" : "Added \(added.count) items to downloads", .success,
                    action: Toast.Action(title: "Show") { [self] in send(.showDownloads) }
                )
            }
        } catch {
            toasts.show(error.localizedDescription, .failure)
        }
    }

    func enqueue(pasted text: String) async {
        let results = await LinkParser.resolveAll(LinkParser.split(text))
        await enqueue(results.compactMap { try? $0.get() })
        // Shown last, so a link that was not understood is not hidden behind "Added".
        let failures = results.compactMap { result -> String? in
            guard case .failure(let error) = result else { return nil }
            return error.localizedDescription
        }
        if let failure = failures.first {
            toasts.show(failures.count == 1 ? failure : "\(failures.count) links weren't recognized", .failure)
        }
    }

    /// Each acts on one download, or on every download given none.
    func pause(_ id: String? = nil) { Task { await engine?.pause(id.map { [$0] }) } }
    func resume(_ id: String? = nil) { Task { await engine?.resume(id.map { [$0] }) } }
    func cancel(_ id: String? = nil) { Task { await engine?.cancel(id.map { [$0] }) } }
    func retry(_ id: String? = nil) { Task { await engine?.retry(id.map { [$0] }) } }
    func remove(_ id: String) { Task { await engine?.remove([id]) } }
    func clearFinished() { Task { await engine?.clearFinished() } }

    func reveal(_ link: DeezerLink) {
        guard let url = downloaded[link] ?? queue.first(where: { $0.link == link })?.destination,
            FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        else { return toasts.show("It's no longer where it was downloaded to", .failure) }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealDownloads() {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: settings.downloadLocation)
    }

    func send(_ command: Command.Kind) {
        self.command = Command(kind: command)
    }
}
