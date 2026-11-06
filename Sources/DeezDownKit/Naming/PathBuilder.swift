import Foundation

struct DownloadContext: Sendable {
    var playlist: Playlist?
    var isSingleTrackDownload = false
    var rootArtist: ArtistRef?
    var format = TrackFormat.flac
    var today = CustomDate.today
}

struct DownloadPaths: Sendable, Equatable {
    var filename: String
    var directory: URL
    var artistDirectory: URL?
    var coverDirectory: URL?
    var extrasDirectory: URL
}

/// The settings' naming templates, read once, and what fills them in.
public struct PathBuilder: Sendable {
    let settings: DownloadSettings
    private let trackname, albumTrackname, playlistTrackname: Template<TrackVariable>
    private let albumFolder, coverImage: Template<AlbumVariable>
    private let artistFolder, artistImage: Template<ArtistVariable>
    private let playlistFolder: Template<PlaylistVariable>
    private let playlistFile: Template<CollectionVariable>

    init(settings: DownloadSettings) {
        self.settings = settings
        trackname = Template(settings.tracknameTemplate)
        albumTrackname = Template(settings.albumTracknameTemplate)
        playlistTrackname = Template(settings.playlistTracknameTemplate)
        playlistFolder = Template(settings.playlistNameTemplate)
        artistFolder = Template(settings.artistNameTemplate)
        albumFolder = Template(settings.albumNameTemplate)
        playlistFile = Template(settings.playlistFilenameTemplate)
        coverImage = Template(settings.coverImageTemplate)
        artistImage = Template(settings.artistImageTemplate)
    }

    /// The placeholders each template can use, for Settings to offer.
    public static let trackTokens = Template<TrackVariable>.tokens
    public static let albumTokens = Template<AlbumVariable>.tokens
    public static let artistTokens = Template<ArtistVariable>.tokens
    public static let playlistTokens = Template<PlaylistVariable>.tokens
    public static let collectionTokens = Template<CollectionVariable>.tokens

    func paths(for track: Track, context: DownloadContext) -> DownloadPaths {
        let asCompilation = settings.tags[.savePlaylistAsCompilation] && context.playlist != nil
        let insidePlaylist = context.playlist != nil && !asCompilation
        let followsAlbumStructure = !insidePlaylist || settings.createStructurePlaylist

        var directory = URL(fileURLWithPath: settings.downloadLocation, isDirectory: true)

        if insidePlaylist, settings.createPlaylistFolder, let playlist = context.playlist {
            directory = nest(directory, playlistFolder) { playlistValue($0, playlist, context) }
        }
        let playlistDirectory = insidePlaylist ? directory : nil

        var artistDirectory: URL?
        if followsAlbumStructure, settings.createArtistFolder {
            directory = nest(directory, artistFolder) { artistValue($0, track, context) }
            artistDirectory = directory
        }

        let wantsAlbumFolder =
            followsAlbumStructure && settings.createAlbumFolder
            && (!context.isSingleTrackDownload || settings.createSingleFolder)
        var coverDirectory: URL?
        if wantsAlbumFolder {
            directory = nest(directory, albumFolder) { albumValue($0, track, context) }
            coverDirectory = directory
        }
        let extrasDirectory = playlistDirectory ?? directory

        if wantsAlbumFolder, settings.createCDFolder, track.album.discTotal > 1 {
            directory = directory.appending(path: "CD\(track.discNumber)")
        }

        var parts = components(filename(for: context)) { trackValue($0, track, context) }
        let filename = parts.removeLast()

        return DownloadPaths(
            filename: filename,
            directory: parts.reduce(directory) { $0.appending(path: $1) },
            artistDirectory: artistDirectory,
            coverDirectory: coverDirectory,
            extrasDirectory: extrasDirectory
        )
    }

    /// As in deemix, the template follows what was asked for: a playlist, even one saved as a
    /// compilation, names its tracks with the playlist template.
    func filename(for context: DownloadContext) -> Template<TrackVariable> {
        if context.playlist != nil {
            playlistTrackname
        } else if context.isSingleTrackDownload && !settings.createSingleFolder {
            trackname
        } else {
            albumTrackname
        }
    }

    func coverName(_ track: Track, _ context: DownloadContext) -> String {
        name(coverImage, fallback: "cover") { albumValue($0, track, context) }
    }

    func artistImageName(_ track: Track, _ context: DownloadContext) -> String {
        name(artistImage, fallback: "folder") { artistValue($0, track, context) }
    }

    func playlistFileName(_ item: QueueItem, playlist: Playlist?, size: Int) -> String {
        name(playlistFile, fallback: "playlist") { variable in
            switch variable {
            case .title: item.title
            case .artist: item.subtitle
            case .size: String(size)
            case .type: item.link.kind
            case .id: item.link.identifier
            case .playlist: playlist?.title ?? ""
            case .bitrate: item.format.displayName
            }
        }
    }

    // MARK: - Values

    private func trackValue(_ variable: TrackVariable, _ track: Track, _ context: DownloadContext) -> String {
        switch variable {
        case .title: track.title
        case .artist: track.mainArtist.name
        case .artists: track.artists.joined(separator: ", ")
        case .tagsartists: track.artistsString
        case .allartists: track.fullArtistsString
        case .mainartists: track.mainArtistsString
        case .featartists: track.featuredArtistsString.isEmpty ? "" : "(\(track.featuredArtistsString))"
        case .album: track.album.title
        case .albumartist: track.album.mainArtist.name
        case .tracknumber: NameSanitizer.pad(track.trackNumber, total: track.album.trackTotal, settings: settings)
        case .tracktotal: String(track.album.trackTotal)
        case .discnumber: String(track.discNumber)
        case .disctotal: String(track.album.discTotal)
        case .genre: track.album.genres.first ?? "Unknown"
        case .year: (track.date ?? track.album.date)?.year ?? ""
        case .date: track.date?.formatted(settings.dateFormat) ?? ""
        case .bpm: track.bpm > 0 ? String(Int(track.bpm.rounded())) : ""
        case .label: track.album.label
        case .isrc: track.isrc
        case .upc: track.album.barcode
        case .explicit: track.explicit ? "(Explicit)" : ""
        case .track_id: track.id
        case .album_id: track.album.id
        case .artist_id: track.mainArtist.id
        case .playlist_id: context.playlist?.id ?? ""
        case .position:
            NameSanitizer.pad(
                context.playlist != nil ? (track.position ?? track.trackNumber) : track.trackNumber,
                total: context.playlist?.trackCount ?? track.album.trackTotal,
                settings: settings
            )
        }
    }

    private func albumValue(_ variable: AlbumVariable, _ track: Track, _ context: DownloadContext) -> String {
        let album = track.album
        return switch variable {
        case .album: album.title
        case .album_id: album.id
        case .genre: album.isPlaylistCompilation ? "Compile" : (album.genres.first ?? "Unknown")
        case .artist: album.mainArtist.name
        case .artist_id: album.mainArtist.id
        case .root_artist: (context.rootArtist ?? album.mainArtist).name
        case .root_artist_id: (context.rootArtist ?? album.mainArtist).id
        case .artists: album.artists.joined(separator: ", ")
        case .playlist: context.playlist?.title ?? ""
        case .tracktotal: String(album.trackTotal)
        case .disctotal: String(album.discTotal)
        case .type: album.recordType.rawValue.prefix(1).uppercased() + album.recordType.rawValue.dropFirst()
        case .upc: album.barcode
        case .explicit: album.explicit ? "(Explicit)" : ""
        case .label: album.label
        case .year: album.date?.year ?? ""
        case .date: album.date?.formatted(settings.dateFormat) ?? ""
        case .bitrate: context.format.displayName
        }
    }

    private func artistValue(_ variable: ArtistVariable, _ track: Track, _ context: DownloadContext) -> String {
        let artist = track.album.mainArtist
        return switch variable {
        case .artist: artist.name
        case .artist_id: artist.id
        case .root_artist: (context.rootArtist ?? artist).name
        case .root_artist_id: (context.rootArtist ?? artist).id
        }
    }

    private func playlistValue(_ variable: PlaylistVariable, _ playlist: Playlist, _ context: DownloadContext) -> String {
        switch variable {
        case .playlist: playlist.title
        case .playlist_id: playlist.id
        case .owner: playlist.owner
        case .owner_id: playlist.ownerID
        case .year: playlist.date?.year ?? ""
        case .date: playlist.date?.formatted(settings.dateFormat) ?? ""
        case .explicit: playlist.explicit ? "(Explicit)" : ""
        case .today: context.today.formatted(settings.dateFormat)
        }
    }

    // MARK: - Components

    /// Cover, artist image and playlist file names stay a single component.
    private func name<V>(_ template: Template<V>, fallback: String, _ value: (V) -> String) -> String {
        let name = components(template, value).joined(separator: settings.illegalCharacterReplacer)
        return name == "dot" ? fallback : name
    }

    private func nest<V>(_ directory: URL, _ template: Template<V>, _ value: (V) -> String) -> URL {
        components(template, value).reduce(directory) { $0.appending(path: $1) }
    }

    /// Values are made safe before they go in, so only a slash in the template itself makes a
    /// folder, as in deemix.
    private func components<V>(_ template: Template<V>, _ value: (V) -> String) -> [String] {
        let replacer = settings.illegalCharacterReplacer
        let rendered = template.render(escape: { NameSanitizer.fixName($0, replacer: replacer) }, value)
        let parts = rendered.split { $0 == "/" || $0 == "\\" }.map {
            NameSanitizer.component($0.trimmingCharacters(in: .whitespaces), replacer: replacer)
        }
        return parts.isEmpty ? ["dot"] : parts
    }
}
