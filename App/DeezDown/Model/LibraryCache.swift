import DeezDownKit
import Foundation

/// Something a page shows: where the cache keeps it, and how it's fetched.
struct Resource<Value> {
    var key: String
    var fetch: (DeezerLibrary) async throws -> Value
}

extension Resource<AlbumDetail> {
    static func album(_ id: String) -> Self { Self(key: "album-\(id)") { try await $0.album(id: id) } }
}

extension Resource<ArtistDetail> {
    static func artist(_ id: String) -> Self { Self(key: "artist-\(id)") { try await $0.artist(id: id) } }
}

extension Resource<PlaylistDetail> {
    static func playlist(_ id: String) -> Self { Self(key: "playlist-\(id)") { try await $0.playlist(id: id) } }
}

/// Browsing data changes slowly, so a tab switch reuses what was already fetched.
/// Nothing observes the store itself: screens read it when they load, not while drawing.
final class LibraryCache {
    static let lifetime: Duration = .seconds(600)

    private struct Entry {
        var value: Any
        var storedAt: ContinuousClock.Instant
    }

    private let library: DeezerLibrary
    private var entries: [String: Entry] = [:]

    init(library: DeezerLibrary) {
        self.library = library
    }

    func cached<Value>(_ resource: Resource<Value>) -> Value? {
        guard let entry = entries[resource.key], ContinuousClock.now - entry.storedAt < Self.lifetime else { return nil }
        return entry.value as? Value
    }

    /// Fetches afresh, and keeps what came back.
    func fetch<Value>(_ resource: Resource<Value>) async throws -> Value {
        let value = try await resource.fetch(library)
        let now = ContinuousClock.now
        entries = entries.filter { now - $0.value.storedAt < Self.lifetime }
        entries[resource.key] = Entry(value: value, storedAt: now)
        return value
    }

    func load<Value>(_ resource: Resource<Value>) async throws -> Value {
        if let value = cached(resource) { return value }
        return try await fetch(resource)
    }

    func invalidate() {
        entries.removeAll()
    }
}
