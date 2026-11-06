import Foundation

struct Playlist: Sendable {
    var id: String
    var title: String
    var picture = Artwork(md5: "", kind: .playlist)
    var owner = ""
    var ownerID = "0"
    var trackCount = 0
    var date: CustomDate?
    var explicit = false
}

extension Playlist {
    init(gateway: JSON) {
        id = gateway["PLAYLIST_ID"].stringValue ?? "0"
        title = gateway["TITLE"].stringValue ?? ""
        picture = Artwork(playlist: gateway)
        owner = gateway["PARENT_USERNAME"].stringValue ?? ""
        ownerID = gateway["PARENT_USER_ID"].stringValue ?? "0"
        trackCount = gateway["NB_SONG"].intValue ?? 0
        date =
            CustomDate(deezerString: gateway["DATE_ADD"].stringValue)
            ?? CustomDate(deezerString: gateway["DATE_CREATE"].stringValue)
            ?? CustomDate(deezerString: gateway["DATE_MOD"].stringValue)
        explicit = gateway.isExplicit("EXPLICIT_PLAYLIST_CONTENT")
    }
}
