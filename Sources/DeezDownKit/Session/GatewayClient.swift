import Foundation

extension DeezerSession {
    /// The track's record, and the page around it when there is one, which adds its lyrics
    /// and the other releases of its ISRC.
    func trackData(id: String) async throws -> (data: JSON, page: JSON) {
        if (Int(id) ?? 0) > 0 {
            let page = try await gateway("deezer.pageTrack", ["SNG_ID": .string(id)])
            if page["DATA"].kind == .object { return (page["DATA"], page) }
        }
        return (try await gateway("song.getData", ["SNG_ID": .string(id)]), .null)
    }

    func trackList(ids: [String]) async throws -> JSON.Elements {
        guard !ids.isEmpty else { return JSON.null.array }
        return try await gateway("song.getListData", ["SNG_IDS": .array(ids.map(JSONValue.string))])["data"].array
    }

    func albumData(id: String) async throws -> JSON {
        try await gateway("album.getData", ["ALB_ID": .string(id)])
    }

    func albumPage(id: String) async throws -> JSON {
        try await gateway("deezer.pageAlbum", ["ALB_ID": .string(id), "lang": "en", "header": true, "tab": 0])
    }

    func albumTracks(id: String) async throws -> JSON.Elements {
        let results = try await gateway("song.getListByAlbum", ["ALB_ID": .string(id), "nb": -1])
        return results["data"].array
    }

    func playlistPage(id: String) async throws -> JSON {
        try await gateway(
            "deezer.pagePlaylist",
            ["playlist_id": .string(id), "lang": "en", "header": true, "tab": 0, "nb": 0, "start": 0]
        )
    }

    func playlistTracks(id: String) async throws -> JSON.Elements {
        let results = try await gateway("playlist.getSongs", ["playlist_id": .string(id), "nb": -1, "start": 0])
        return results["data"].array
    }

    func artistData(id: String) async throws -> JSON {
        try await gateway("artist.getData", ["ART_ID": .string(id)])
    }

    func artistPage(id: String) async throws -> JSON {
        try await gateway("deezer.pageArtist", ["ART_ID": .string(id), "lang": "en", "header": true, "tab": 0])
    }

    func artistTopTracks(id: String) async throws -> JSON.Elements {
        let results = try await gateway("artist.getTopTrack", ["ART_ID": .string(id), "nb": 100])
        return results["data"].array
    }

    func artistDiscography(id: String) async throws -> [JSON] {
        let pageSize = 100
        var albums: [JSON] = []
        var seen = Set<String>()
        var start = 0
        while true {
            let results = try await gateway(
                "album.getDiscography",
                [
                    "ART_ID": .string(id), "discography_mode": "all", "nb": .int(pageSize),
                    "nb_songs": 0, "start": .int(start),
                ]
            )
            let page = results["data"].array
            for album in page where seen.insert(album["ALB_ID"].stringValue ?? "").inserted {
                albums.append(album)
            }
            start += pageSize
            if page.isEmpty || start >= (results["total"].intValue ?? 0) { break }
        }
        return albums
    }

    func lyrics(trackID: String) async throws -> JSON {
        try await gateway("song.getLyrics", ["SNG_ID": .string(trackID)])
    }

    func search(query: String, kind: SearchKind, start: Int = 0, limit: Int) async throws -> (
        items: JSON.Elements, total: Int
    ) {
        let results = try await gateway(
            "search.music",
            [
                "query": .string(query), "filter": "ALL", "output": .string(kind.rawValue.uppercased()),
                "start": .int(start), "nb": .int(limit),
            ]
        )
        return (results["data"].array, results["total"].intValue ?? 0)
    }

    func searchAll(query: String, limit: Int) async throws -> JSON {
        try await gateway(
            "deezer.pageSearch",
            [
                "query": .string(query), "start": 0, "nb": .int(limit),
                "suggest": true, "artist_suggest": true, "top_tracks": true,
            ]
        )
    }

    func profileTab(userID: String, tab: ProfileTab) async throws -> JSON.Elements {
        let results = try await gateway(
            "deezer.pageProfile", ["USER_ID": .string(userID), "tab": .string(tab.rawValue), "nb": 200]
        )
        return results["TAB"][tab.rawValue]["data"].array
    }

    /// The listening history behind Deezer's own "recently played" row.
    func songsHistory() async throws -> JSON.Elements {
        let results = try await gateway("user.getSongsHistory", ["nb": 100, "start": 0])
        return results["data"].array
    }

    func chartCountries() async throws -> [JSON] {
        let results = try await publicAPI("user/637006841/playlists", query: ["limit": "-1"])
        return results["data"].array.filter { ($0["title"].stringValue ?? "").hasPrefix("Top ") }
    }
}

public enum SearchKind: String, Sendable, CaseIterable {
    case track, album, artist, playlist

    public var title: String {
        switch self {
        case .track: "Tracks"
        case .album: "Albums"
        case .artist: "Artists"
        case .playlist: "Playlists"
        }
    }
}

public enum ProfileTab: String, Sendable {
    case playlists, albums, artists, loved
}

extension DeezerSession {
    /// Genres, UPC and record type only exist on the public API; one call covers a whole album,
    /// and none when the caller already has the album's public entry. The discs are counted from
    /// the tracks, since the album's own record can claim one disc where they span several.
    func enrichedAlbum(
        id: String, publicData known: JSON? = nil
    ) async throws -> (album: Album, entries: JSON.Elements) {
        async let publicTask = known == nil ? publicAPI("album/\(id)") : .null
        async let entriesTask = albumTracks(id: id)
        let gateway = try await albumData(id: id)
        let fetched = try? await publicTask
        var album = Album(gateway: gateway, publicData: known ?? fetched ?? .null)
        let entries = try await entriesTask
        album.discTotal = entries.lazy.compactMap { $0["DISK_NUMBER"].intValue }.max() ?? 1
        return (album, entries)
    }

    /// BPM is per-track on the public API only, exactly as deemix fetches it.
    func publicTrackBPM(id: String) async -> Double? {
        guard let results = try? await publicAPI("track/\(id)") else { return nil }
        let bpm = results["bpm"].doubleValue ?? 0
        return bpm > 0 ? bpm : nil
    }

    func publicAlbum(upc: String) async throws -> JSON {
        if let direct = try? await publicAPI("album/upc:\(upc)"), !direct["id"].isNull { return direct }
        let stripped = String(upc.drop { $0 == "0" })
        return try await publicAPI("album/upc:\(stripped)")
    }

    /// deemix's search fallback: progressively loosen the query until Deezer matches something.
    func trackID(artist: String, title: String, album: String) async -> String? {
        var attempts: [String] = []
        if !album.isEmpty {
            attempts.append("artist:\"\(artist)\" track:\"\(title)\" album:\"\(album)\"")
        }
        attempts.append("artist:\"\(artist)\" track:\"\(title)\"")
        let stripped = title.replacingOccurrences(
            of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression
        )
        if stripped != title { attempts.append("artist:\"\(artist)\" track:\"\(stripped)\"") }
        if let dash = title.range(of: " - ") {
            attempts.append("artist:\"\(artist)\" track:\"\(title[title.startIndex..<dash.lowerBound])\"")
        }

        for query in attempts {
            guard let results = try? await publicAPI("search", query: ["q": query, "limit": "1"]),
                let id = results["data"][0]["id"].stringValue, id != "0"
            else { continue }
            return id
        }
        return nil
    }
}

extension JSON {
    /// A gateway record is explicit when the status under its content key says so, or, lacking
    /// one, when its fallback flag does.
    func isExplicit(_ content: String, else fallback: String? = nil) -> Bool {
        (self[content]["EXPLICIT_LYRICS_STATUS"].intValue ?? fallback.flatMap { self[$0].intValue }) == 1
    }
}
