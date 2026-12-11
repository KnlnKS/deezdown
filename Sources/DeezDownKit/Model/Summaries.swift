import Foundation

/// A kind of result one search tab lists.
public protocol Searchable: Sendable, Identifiable {
    static var searchKind: SearchKind { get }
    var link: DeezerLink { get }
    init(gateway: JSON)
}

public struct TrackSummary: Searchable, Equatable, Hashable {
    public static let searchKind = SearchKind.track
    public var id: String
    public var title: String
    public var artist: String
    public var artistID: String
    public var album: String
    public var albumID: String
    public var cover: Artwork
    public var duration: Int
    public var explicit: Bool
    public var position: Int?
    public var discNumber: Int
    public var previewURL: URL?

    public var link: DeezerLink { .track(id) }

    public init(gateway: JSON) {
        id = gateway["SNG_ID"].stringValue ?? "0"
        title = (gateway["SNG_TITLE"].stringValue ?? "").withVersion(gateway["VERSION"].stringValue)
        artist = gateway["ART_NAME"].stringValue ?? ""
        artistID = gateway["ART_ID"].stringValue ?? "0"
        album = gateway["ALB_TITLE"].stringValue ?? ""
        albumID = gateway["ALB_ID"].stringValue ?? "0"
        cover = Artwork(md5: gateway["ALB_PICTURE"].stringValue ?? "", kind: .cover)
        duration = gateway["DURATION"].intValue ?? 0
        explicit = gateway.isExplicit("EXPLICIT_TRACK_CONTENT", else: "EXPLICIT_LYRICS")
        position = gateway["TRACK_POSITION"].intValue ?? gateway["TRACK_NUMBER"].intValue
        discNumber = gateway["DISK_NUMBER"].intValue ?? 1
        previewURL = gateway["MEDIA"].array
            .first { $0["TYPE"].stringValue == "preview" }
            .flatMap { URL(string: $0["HREF"].stringValue ?? "") }
    }
}

public struct AlbumSummary: Searchable, Equatable, Hashable {
    public static let searchKind = SearchKind.album
    public var id: String
    public var title: String
    public var artist: String
    public var artistID: String
    public var cover: Artwork
    public var trackCount: Int
    public var year: String
    public var explicit: Bool
    public var recordType: RecordType

    public var link: DeezerLink { .album(id) }

    public init(gateway: JSON) {
        id = gateway["ALB_ID"].stringValue ?? "0"
        title = gateway["ALB_TITLE"].stringValue ?? ""
        artist = gateway["ART_NAME"].stringValue ?? ""
        artistID = gateway["ART_ID"].stringValue ?? "0"
        cover = Artwork(md5: gateway["ALB_PICTURE"].stringValue ?? "", kind: .cover)
        trackCount = gateway["NUMBER_TRACK"].intValue ?? 0
        year = String(
            (gateway["DIGITAL_RELEASE_DATE"].stringValue ?? gateway["PHYSICAL_RELEASE_DATE"].stringValue
                ?? gateway["ORIGINAL_RELEASE_DATE"].stringValue ?? "").prefix(4)
        )
        explicit = gateway.isExplicit("EXPLICIT_ALBUM_CONTENT")
        recordType = RecordType(gatewayType: gateway["TYPE"].stringValue, publicType: nil)
    }

    init(publicData: JSON) {
        id = publicData["id"].stringValue ?? "0"
        title = publicData["title"].stringValue ?? ""
        artist = publicData["artist"]["name"].stringValue ?? ""
        artistID = publicData["artist"]["id"].stringValue ?? "0"
        cover = Artwork(md5: publicData["md5_image"].stringValue ?? "", kind: .cover)
        trackCount = publicData["nb_tracks"].intValue ?? 0
        year = String((publicData["release_date"].stringValue ?? "").prefix(4))
        explicit = publicData["explicit_lyrics"].boolValue ?? false
        recordType = RecordType(gatewayType: nil, publicType: publicData["record_type"].stringValue)
    }
}

public struct ArtistSummary: Searchable, Equatable, Hashable {
    public static let searchKind = SearchKind.artist
    public var id: String
    public var name: String
    public var picture: Artwork
    public var fans: Int

    public var link: DeezerLink { .artist(id, tab: .all) }

    public init(gateway: JSON) {
        id = gateway["ART_ID"].stringValue ?? "0"
        name = gateway["ART_NAME"].stringValue ?? ""
        picture = Artwork(md5: gateway["ART_PICTURE"].stringValue ?? "", kind: .artist)
        fans = gateway["NB_FAN"].intValue ?? 0
    }
}

public struct PlaylistSummary: Searchable, Equatable, Hashable {
    public static let searchKind = SearchKind.playlist
    public var id: String
    public var title: String
    public var owner: String
    public var picture: Artwork
    public var trackCount: Int
    public var description: String

    public var link: DeezerLink { .playlist(id) }

    public init(gateway: JSON) {
        id = gateway["PLAYLIST_ID"].stringValue ?? "0"
        title = gateway["TITLE"].stringValue ?? ""
        owner = gateway["PARENT_USERNAME"].stringValue ?? ""
        picture = Artwork(playlist: gateway)
        trackCount = gateway["NB_SONG"].intValue ?? 0
        description = gateway["DESCRIPTION"].stringValue ?? ""
    }

    init(publicData: JSON) {
        id = publicData["id"].stringValue ?? "0"
        title = publicData["title"].stringValue ?? ""
        owner = publicData["user"]["name"].stringValue ?? ""
        picture = Artwork(md5: publicData["md5_image"].stringValue ?? "", kind: .playlist)
        trackCount = publicData["nb_tracks"].intValue ?? 0
        description = publicData["description"].stringValue ?? ""
    }
}

/// What Deezer takes a search to be after, when that has a page of its own.
public enum TopResult: Sendable, Equatable {
    case artist(ArtistSummary)
    case album(AlbumSummary)
    case playlist(PlaylistSummary)

    init?(gateway: JSON) {
        switch gateway["__TYPE__"].stringValue {
        case "artist": self = .artist(ArtistSummary(gateway: gateway))
        case "album": self = .album(AlbumSummary(gateway: gateway))
        case "playlist": self = .playlist(PlaylistSummary(gateway: gateway))
        default: return nil
        }
    }
}

public struct SearchResults: Sendable, Equatable {
    public var top: TopResult?
    public var tracks: [TrackSummary] = []
    public var albums: [AlbumSummary] = []
    public var artists: [ArtistSummary] = []
    public var playlists: [PlaylistSummary] = []

    public var isEmpty: Bool { SearchKind.allCases.allSatisfy(isEmpty) }

    public func isEmpty(_ kind: SearchKind) -> Bool {
        switch kind {
        case .track: tracks.isEmpty
        case .album: albums.isEmpty
        case .artist: artists.isEmpty
        case .playlist: playlists.isEmpty
        }
    }
}

public struct HomeFeed: Sendable, Equatable {
    public var history: [AlbumSummary]
    public var playlists: [PlaylistSummary]
    public var artists: [ArtistSummary]
    public var topAlbums: [AlbumSummary]
    public var topPlaylists: [PlaylistSummary]
}

public struct AlbumDetail: Sendable, Equatable {
    public var summary: AlbumSummary
    public var tracks: [TrackSummary]
    public var artistPicture: String
    public var label: String
    public var genres: [String]

    public var duration: Int { tracks.reduce(0) { $0 + $1.duration } }
    /// Counted from the tracks: Deezer's album record can claim one disc where they span several.
    public var discTotal: Int { tracks.lazy.map(\.discNumber).max() ?? 1 }
}

public struct PlaylistDetail: Sendable, Equatable {
    public var summary: PlaylistSummary
    public var tracks: [TrackSummary]

    public var duration: Int { tracks.reduce(0) { $0 + $1.duration } }
}

public struct ArtistDetail: Sendable, Equatable {
    public var summary: ArtistSummary
    public var biography: String
    public var topTracks: [TrackSummary]
    public var albums: Discography
}
