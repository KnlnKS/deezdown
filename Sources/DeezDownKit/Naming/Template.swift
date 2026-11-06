import Foundation

/// The placeholders one kind of template can use, in the order Settings lists them.
protocol TemplateVariable: RawRepresentable<String>, CaseIterable, Hashable, Sendable {}

enum TrackVariable: String, TemplateVariable {
    case title, artist, artists, tagsartists, allartists, mainartists, featartists, album, albumartist
    case tracknumber, tracktotal, discnumber, disctotal, genre, year, date, bpm, label, isrc, upc, explicit
    case track_id, album_id, artist_id, playlist_id, position
}

enum AlbumVariable: String, TemplateVariable {
    case album, album_id, genre, artist, artists, artist_id, root_artist, root_artist_id, playlist
    case tracktotal, disctotal, type, upc, explicit, label, year, date, bitrate
}

enum ArtistVariable: String, TemplateVariable {
    case artist, artist_id, root_artist, root_artist_id
}

enum PlaylistVariable: String, TemplateVariable {
    case playlist, playlist_id, owner, owner_id, year, date, explicit, today
}

enum CollectionVariable: String, TemplateVariable {
    case title, artist, size, type, id, playlist, bitrate
}

/// A template read once into its text and placeholders, so naming a track only fills it in.
struct Template<Variable: TemplateVariable>: Sendable {
    private enum Part: Sendable {
        case text(String)
        /// deemix drops one leading space with the feature and advisory markers when they render
        /// empty, so titles don't end up with a double space where the marker would have been.
        case variable(Variable, eatsSpace: Bool)
    }

    private var parts: [Part] = []

    init(_ source: String) {
        var text = ""
        var rest = Substring(source)
        while let start = rest.firstIndex(of: "%") {
            let nameStart = rest.index(after: start)
            guard let end = rest[nameStart...].firstIndex(of: "%") else { break }
            let name = String(rest[nameStart..<end])
            guard let variable = Variable(rawValue: name) else {
                // Not a variable, so the closing marker may yet open a real one.
                text += rest[...start]
                rest = rest[nameStart...]
                continue
            }
            text += rest[..<start]
            if !text.isEmpty { parts.append(.text(text)) }
            text = ""
            parts.append(.variable(variable, eatsSpace: name == "featartists" || name == "explicit"))
            rest = rest[rest.index(after: end)...]
        }
        text += rest
        if !text.isEmpty { parts.append(.text(text)) }
    }

    static var tokens: [String] { Variable.allCases.map(\.rawValue) }

    func uses(_ variable: Variable) -> Bool {
        parts.contains {
            if case .variable(variable, _) = $0 { true } else { false }
        }
    }

    /// Only the values the template uses are asked for, and each is escaped as it goes in.
    func render(escape: (String) -> String = { $0 }, _ value: (Variable) -> String) -> String {
        var output = ""
        for part in parts {
            switch part {
            case .text(let text): output += text
            case .variable(let variable, let eatsSpace):
                let filled = escape(value(variable))
                if filled.isEmpty, eatsSpace, output.last == " " { output.removeLast() }
                output += filled
            }
        }
        return output.trimmingCharacters(in: .whitespaces)
    }
}
