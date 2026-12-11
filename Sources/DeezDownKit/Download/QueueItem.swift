import Foundation

public enum QueueStatus: String, Sendable, Codable, Equatable {
    case queued, resolving, downloading, paused, completed, withErrors, failed, canceled

    public var isFinished: Bool {
        switch self {
        case .completed, .withErrors, .failed, .canceled: true
        case .queued, .resolving, .downloading, .paused: false
        }
    }
}

public struct TrackIssue: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var artist: String
    public var message: String
}

public struct QueueItem: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var link: DeezerLink
    public var title: String
    public var subtitle: String
    public var cover: Artwork
    public var format: TrackFormat
    public var status = QueueStatus.queued
    public var totalTracks: Int
    public var completedTracks = 0
    public var failedTracks = 0
    public var progress = 0.0
    public var issues: [TrackIssue] = []
    public var destination: URL?
    /// Every artist link an album has been asked for under.
    public var parents: Set<DeezerLink>
    var rootArtist: ArtistRef?

    init(
        link: DeezerLink, title: String, subtitle: String, cover: Artwork, format: TrackFormat,
        totalTracks: Int = 0, parents: Set<DeezerLink> = [], rootArtist: ArtistRef? = nil
    ) {
        id = Self.identifier(for: link, format: format)
        self.link = link
        self.title = title
        self.subtitle = subtitle
        self.cover = cover
        self.format = format
        self.totalTracks = totalTracks
        self.parents = parents
        self.rootArtist = rootArtist
    }

    /// Bitrate is part of the identity, so the same album at two qualities is two queue entries.
    static func identifier(for link: DeezerLink, format: TrackFormat) -> String {
        "\(link.kind)_\(link.identifier)_\(format.rawValue)"
    }

    mutating func reset(to status: QueueStatus) {
        self.status = status
        completedTracks = 0
        failedTracks = 0
        progress = 0
        issues = []
        destination = nil
    }

    public var canRetry: Bool { status == .withErrors || status == .failed || status == .canceled }
    public var canPause: Bool { !status.isFinished && status != .paused }
    public var canResume: Bool { status == .paused }
    public var canClear: Bool { status.isFinished }
}
