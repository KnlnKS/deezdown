import Foundation

/// Fetches each picture once and hands the same bytes to every track that asks while it is fresh.
actor ArtworkStore {
    private let urlSession = URLSession(configuration: .deezer(connectionsPerHost: 6, timeout: 20))
    private var images: [URL: Task<Data?, Never>] = [:]
    /// Oldest first. One album's tracks finish close together, so a short memory serves them all
    /// without holding every cover of a long playlist.
    private var recent: [URL] = []

    func image(_ picture: Artwork, size: Int, format: ImageFormat) async -> Data? {
        guard let url = picture.url(size: size, format: format) else { return nil }
        if let image = images[url] { return await image.value }
        let image = Task { [urlSession] () -> Data? in
            if let data = await Self.fetch(url, using: urlSession) { return data }
            // Not every cover exists above 1200px.
            guard size > 1200, let fallback = picture.url(size: 1200, format: format) else { return nil }
            return await Self.fetch(fallback, using: urlSession)
        }
        images[url] = image
        recent.append(url)
        if recent.count > 32 { images[recent.removeFirst()] = nil }
        let data = await image.value
        if data == nil { images[url] = nil }
        return data
    }

    private static func fetch(_ url: URL, using session: URLSession) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty
        else { return nil }
        return data
    }
}
