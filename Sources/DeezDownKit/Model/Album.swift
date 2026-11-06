import Foundation

public enum RecordType: String, Sendable {
    case single, album, compile, ep, bundle

    init(gatewayType: String?, publicType: String?) {
        switch publicType?.lowercased() {
        case "single": self = .single
        case "album": self = .album
        case "compile", "compilation": self = .compile
        case "ep": self = .ep
        case "bundle": self = .bundle
        default:
            self =
                switch gatewayType {
                case "0": .single
                case "1": .album
                case "2": .compile
                case "3": .ep
                case "4": .bundle
                default: .album
                }
        }
    }

    public var displayName: String {
        switch self {
        case .single: "Single"
        case .album: "Album"
        case .compile: "Compilation"
        case .ep: "EP"
        case .bundle: "Bundle"
        }
    }
}

struct Album: Sendable {
    var id: String
    var title: String
    var mainArtist: ArtistRef
    var artists: [String]
    var cover = Artwork(md5: "", kind: .cover)
    var genres: [String] = []
    var label = "Unknown"
    var barcode = "Unknown"
    var recordType = RecordType.album
    var date: CustomDate?
    var trackTotal = 0
    var discTotal = 1
    var explicit = false
    var isPlaylistCompilation = false
}

extension Album {
    init(gateway: JSON, publicData: JSON = .null) {
        // As in deemix, the album's artists come from the public API: the gateway's album data
        // names its main artist without a picture and lists no others.
        let contributors = publicData["contributors"].array.compactMap(ArtistRef.init(publicData:))
        let refs = contributors.isEmpty ? gateway["ARTISTS"].array.map(ArtistRef.init(gateway:)) : contributors
        let main =
            ArtistRef(publicData: publicData["artist"])
            ?? refs.first { $0.role == .main } ?? refs.first ?? ArtistRef(gateway: gateway)

        id = gateway["ALB_ID"].stringValue ?? publicData["id"].stringValue ?? "0"
        title = gateway["ALB_TITLE"].stringValue.map { $0.withVersion(gateway["VERSION"].stringValue) }
            ?? publicData["title"].stringValue ?? ""
        mainArtist = main
        artists = Album.orderedNames(from: refs.isEmpty ? [main] : refs)
        cover = Artwork(
            md5: gateway["ALB_PICTURE"].stringValue ?? publicData["md5_image"].stringValue ?? "",
            kind: .cover
        )
        genres = publicData["genres"]["data"].array.compactMap { $0["name"].stringValue }
        label = gateway["LABEL_NAME"].stringValue ?? publicData["label"].stringValue ?? "Unknown"
        barcode = gateway["UPC"].stringValue ?? publicData["upc"].stringValue ?? "Unknown"
        recordType = RecordType(
            gatewayType: gateway["TYPE"].stringValue,
            publicType: publicData["record_type"].stringValue
        )
        date =
            CustomDate(deezerString: gateway["ORIGINAL_RELEASE_DATE"].stringValue)
            ?? CustomDate(deezerString: gateway["PHYSICAL_RELEASE_DATE"].stringValue)
            ?? CustomDate(deezerString: gateway["DIGITAL_RELEASE_DATE"].stringValue)
            ?? CustomDate(deezerString: publicData["release_date"].stringValue)
        trackTotal = gateway["NUMBER_TRACK"].intValue ?? publicData["nb_tracks"].intValue ?? 0
        discTotal = gateway["NUMBER_DISK"].intValue ?? 1
        explicit = gateway.isExplicit("EXPLICIT_ALBUM_CONTENT") || (publicData["explicit_lyrics"].boolValue ?? false)
    }

    /// A credit lists a handful of artists, so a scan beats hashing them.
    static func orderedNames(from refs: [ArtistRef]) -> [String] {
        var seen: [String] = []
        return refs.compactMap { ref in
            let key = ref.name.lowercased()
            guard !seen.contains(key) else { return nil }
            seen.append(key)
            return ref.name
        }
    }

    mutating func makePlaylistCompilation(_ playlist: Playlist) {
        isPlaylistCompilation = true
        id = "pl_\(playlist.id)"
        title = playlist.title
        mainArtist = ArtistRef(id: ArtistRef.variousArtistsID, name: "Various Artists")
        artists = [mainArtist.name]
        cover = playlist.picture
        label = ""
        barcode = ""
        recordType = .compile
        date = playlist.date
        trackTotal = playlist.trackCount
        discTotal = 1
        explicit = playlist.explicit
    }
}
