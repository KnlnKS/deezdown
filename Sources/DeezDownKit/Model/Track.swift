import Foundation

struct Track: Sendable {
    /// The credits deemix tags, in the order it writes them.
    enum Role: String, CaseIterable {
        case author, engineer, mixer, producer, writer, composer, musicpublisher
    }

    var id: String
    var title: String
    var duration: Int
    var trackNumber: Int
    var discNumber: Int
    var position: Int?
    var isrc: String
    var bpm: Double
    var gain: Double?
    var rank: Int
    var explicit: Bool
    var copyright: String
    var date: CustomDate?

    var mainArtist: ArtistRef
    var artistRefs: [ArtistRef]
    var artists: [String]
    var contributors: [(role: Role, name: String)]

    var album: Album
    var playlist: Playlist?

    /// One bit per format Deezer holds a file of, by raw value.
    var formats: UInt16
    var trackToken: String
    var trackTokenExpires: Int
    var isEncoded: Bool
    var fallbackID: String?
    var alternativeAlbumIDs: [String]
    var lyricsID: String
    var lyrics: Lyrics?

    var searched = false

    private(set) var artistsString = ""
    private(set) var mainArtistsString = ""
    private(set) var featuredArtistsString = ""
    private(set) var fullArtistsString = ""

    var isLocal: Bool { id.hasPrefix("-") }

    func offers(_ format: TrackFormat) -> Bool { formats & 1 << format.rawValue != 0 }

    func contributors(_ role: Role) -> [String] {
        contributors.compactMap { $0.role == role ? $0.name : nil }
    }

    var tokenIsExpired: Bool {
        trackTokenExpires > 0 && Date().timeIntervalSince1970 > Double(trackTokenExpires)
    }

    /// `page` is the track's page, when it was read from one: only that carries its lyrics and
    /// the other releases of its ISRC.
    init(gateway: JSON, page: JSON = .null, album: Album? = nil, playlist: Playlist? = nil) {
        let refs = gateway["ARTISTS"].array.map(ArtistRef.init(gateway:))
        let main = refs.first { $0.role == .main } ?? refs.first ?? ArtistRef(gateway: gateway)

        id = gateway["SNG_ID"].stringValue ?? "0"
        title = (gateway["SNG_TITLE"].stringValue ?? "").withVersion(gateway["VERSION"].stringValue)
        duration = gateway["DURATION"].intValue ?? 0
        trackNumber = gateway["TRACK_NUMBER"].intValue ?? 1
        discNumber = gateway["DISK_NUMBER"].intValue ?? 1
        position = gateway["POSITION"].intValue ?? gateway["TRACK_POSITION"].intValue
        isrc = gateway["ISRC"].stringValue ?? ""
        bpm = gateway["BPM"].doubleValue ?? 0
        gain = gateway["GAIN"].doubleValue
        rank = gateway["RANK_SNG"].intValue ?? 0
        explicit = gateway.isExplicit("EXPLICIT_TRACK_CONTENT", else: "EXPLICIT_LYRICS")
        copyright = gateway["COPYRIGHT"].stringValue ?? ""
        date = CustomDate(deezerString: gateway["PHYSICAL_RELEASE_DATE"].stringValue)
            ?? CustomDate(deezerString: gateway["DIGITAL_RELEASE_DATE"].stringValue)

        mainArtist = main
        artistRefs = refs.isEmpty ? [main] : refs
        artists = Album.orderedNames(from: artistRefs)
        let credits = gateway["SNG_CONTRIBUTORS"]
        contributors = Role.allCases.flatMap { role in
            credits[role.rawValue].array.compactMap { $0.stringValue.map { (role, $0) } }
        }

        self.album = album ?? Album(
            id: gateway["ALB_ID"].stringValue ?? "0",
            title: gateway["ALB_TITLE"].stringValue ?? "",
            mainArtist: main,
            artists: [main.name],
            cover: Artwork(md5: gateway["ALB_PICTURE"].stringValue ?? "", kind: .cover)
        )
        self.playlist = playlist

        formats = TrackFormat.allCases.reduce(0) { formats, format in
            (gateway[format.filesizeKey].intValue ?? 0) > 0 ? formats | 1 << format.rawValue : formats
        }
        trackToken = gateway["TRACK_TOKEN"].stringValue ?? ""
        trackTokenExpires = gateway["TRACK_TOKEN_EXPIRE"].intValue ?? 0
        let md5 = gateway["MD5_ORIGIN"]
        isEncoded = !md5.isEmpty && md5.stringValue != "0"
        let fallback = gateway["FALLBACK"]["SNG_ID"].stringValue
        fallbackID = (fallback == nil || fallback == "0") ? nil : fallback
        alternativeAlbumIDs = page["ISRC"]["data"].array.compactMap {
            let rights = $0["RIGHTS"]
            let streams = (rights["STREAM_SUB_AVAILABLE"].boolValue ?? false) || (rights["STREAM_ADS_AVAILABLE"].boolValue ?? false)
            return streams ? $0["ALB_ID"].stringValue : nil
        }
        lyricsID = gateway["LYRICS_ID"].stringValue ?? "0"
        if !page["LYRICS"].isNull { lyrics = Lyrics(results: page["LYRICS"]) }
    }
}

extension Track {
    /// deemix's applySettings, step for step.
    func applying(_ settings: DownloadSettings) -> Track {
        var track = self

        if settings.tags[.savePlaylistAsCompilation], let playlist = track.playlist {
            track.album.makePlaylistCompilation(playlist)
            track.trackNumber = track.position ?? track.trackNumber
            track.discNumber = 1
        } else if let albumDate = track.album.date {
            track.date = albumDate
        }

        if !settings.albumVariousArtists, track.album.mainArtist.isVariousArtists {
            track.album.artists.removeAll { $0 == track.album.mainArtist.name }
        }

        if settings.removeDuplicateArtists {
            track.artists = Self.removingSubstringDuplicates(track.artists)
            track.artistRefs = track.artistRefs.filter { ref in track.artists.contains(ref.name) }
        }

        let movesFeatures = settings.featuredToTitle == .moveToTitle
        func names(_ role: ArtistRole) -> [String] {
            track.artistRefs.filter { $0.role == role }.map { settings.artistCasing.apply(to: $0.name) }
        }
        track.mainArtist.name = settings.artistCasing.apply(to: track.mainArtist.name)
        track.artists = track.artists.map(settings.artistCasing.apply(to:))
        let credits = names(.main)
        let main = credits.isEmpty ? [track.mainArtist.name] : credits
        let featured = names(.featured)
        track.mainArtistsString = Self.andCommaConcat(main)
        track.featuredArtistsString = featured.isEmpty ? "" : "feat. " + Self.andCommaConcat(featured)
        track.fullArtistsString =
            featured.isEmpty ? track.mainArtistsString : "\(track.mainArtistsString) \(track.featuredArtistsString)"

        switch settings.featuredToTitle {
        case .unchanged: break
        case .removeFromTitle:
            track.title = Self.removingFeatures(from: track.title)
        case .removeFromTitleAndAlbum:
            track.title = Self.removingFeatures(from: track.title)
            track.album.title = Self.removingFeatures(from: track.album.title)
        case .moveToTitle:
            if !featured.isEmpty, !track.title.lowercased().contains("feat.") {
                track.title += " (\(track.featuredArtistsString))"
            }
        }

        if settings.removeAlbumVersion, track.title.contains("Album Version") {
            track.title = track.title
                .replacingOccurrences(of: #" ?\(Album Version\)"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        track.title = settings.titleCasing.apply(to: track.title)

        // With the features moved into the title, the joined artist string credits only the
        // main artists.
        let credited = movesFeatures ? main : track.artists
        track.artistsString =
            switch settings.tags.multiArtistSeparator {
            case .standard: credited.joined(separator: ", ")
            case .mainOnly: track.mainArtist.name
            case .andFeat: movesFeatures ? track.mainArtistsString : track.fullArtistsString
            case let separator: credited.joined(separator: separator.rawValue)
            }
        return track
    }

    static func andCommaConcat(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " & " + names[names.count - 1]
    }

    /// Keeps the fuller of two names where one contains the other. deemix keeps the shorter,
    /// which turns "Daft Punk" and "Daft" into "Daft".
    static func removingSubstringDuplicates(_ names: [String]) -> [String] {
        names.enumerated()
            .filter { index, name in
                !names.enumerated().contains { otherIndex, other in
                    otherIndex != index && other.count >= name.count
                        && other.localizedCaseInsensitiveContains(name)
                        && (other.count > name.count || otherIndex < index)
                }
            }
            .map(\.element)
    }

    /// Bracketed credits go whole; a bare "feat. X" runs only up to the next bracket, so a
    /// "(Remix)" after it survives, as in deemix.
    static let featureMarkers: [NSRegularExpression] = [
        #"\s*[(\[](?:feat|ft)\.?[^)\]]*[)\]]"#,
        #"\s+(?:feat|ft)\.?\s[^(\[]*?(?=\s*[(\[]|$)"#,
    ].compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }

    static func removingFeatures(from title: String) -> String {
        var output = title
        for marker in featureMarkers {
            output = marker.stringByReplacingMatches(
                in: output, range: NSRange(output.startIndex..., in: output), withTemplate: ""
            )
        }
        return output.trimmingCharacters(in: .whitespaces)
    }
}

extension TextCasing {
    public func apply(to text: String) -> String {
        switch self {
        case .unchanged: text
        case .lower: text.lowercased()
        case .upper: text.uppercased()
        // deemix's word split: unlike `capitalized`, "don't" and "jay-z" keep their lowercase tails.
        case .start:
            text.trimmingCharacters(in: .whitespaces).split(separator: " ", omittingEmptySubsequences: false)
                .map { word -> String in
                    guard let first = word.first else { return "" }
                    if word.count > 1, "({['\"".contains(first) {
                        return String(first) + word.dropFirst().prefix(1).uppercased() + word.dropFirst(2).lowercased()
                    }
                    return first.uppercased() + word.dropFirst().lowercased()
                }
                .joined(separator: " ")
        case .sentence:
            text.isEmpty ? text : text.prefix(1).uppercased() + text.dropFirst().lowercased()
        }
    }
}

extension String {
    /// deemix's title with its version: the version moves to the end, once.
    func withVersion(_ version: String?) -> String {
        let title = trimmingCharacters(in: .whitespaces)
        let version = (version ?? "").trimmingCharacters(in: .whitespaces)
        guard !version.isEmpty else { return title }
        guard let range = title.range(of: version) else { return "\(title) \(version)" }
        let short = title.replacingCharacters(in: range, with: "").trimmingCharacters(in: .whitespaces)
        return "\(short) \(version)".trimmingCharacters(in: .whitespaces)
    }
}

extension Track.Role {
    /// deemix lists these under involved people; composers and publishers have tags of their own.
    var isInvolvedPerson: Bool { self != .composer && self != .musicpublisher }
}
