import Foundation

enum ArtistRole: String, Sendable, Codable, Equatable {
    case main = "Main"
    case featured = "Featured"
    case other = "Other"

    init(roleID: Int?) {
        switch roleID {
        case 0: self = .main
        case 5: self = .featured
        default: self = .other
        }
    }
}

struct ArtistRef: Sendable, Codable, Equatable {
    var id: String
    var name: String
    var picture = Artwork(md5: "", kind: .artist)
    var role = ArtistRole.main

    static let variousArtistsID = "5080"
    var isVariousArtists: Bool { id == Self.variousArtistsID }
}

extension ArtistRef {
    init(gateway: JSON) {
        id = gateway["ART_ID"].stringValue ?? "0"
        name = gateway["ART_NAME"].stringValue ?? ""
        picture = Artwork(md5: gateway["ART_PICTURE"].stringValue ?? "", kind: .artist)
        role = ArtistRole(roleID: gateway["ROLE_ID"].intValue)
    }

    /// The public API names an artist's picture only inside its image URLs.
    init?(publicData: JSON) {
        guard let id = publicData["id"].stringValue, let name = publicData["name"].stringValue else { return nil }
        let md5 = (publicData["picture_small"].stringValue ?? "").components(separatedBy: "/artist/").dropFirst().first?
            .prefix { $0 != "/" }
        self.init(
            id: id, name: name, picture: Artwork(md5: md5.map(String.init) ?? "", kind: .artist),
            role: ArtistRole(rawValue: publicData["role"].stringValue ?? "") ?? .main
        )
    }
}
