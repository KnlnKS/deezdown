import DeezDownKit
import SwiftUI

actor ArtworkLoader {
    static let shared = ArtworkLoader()

    /// Safe from any thread by its own design, so a view can look in it without a turn on the actor.
    private nonisolated(unsafe) let cache = NSCache<NSURL, NSImage>()
    private var inFlight: [URL: Task<NSImage?, Never>] = [:]
    private let session: URLSession

    init() {
        cache.countLimit = 400
        // A grid of 500px covers is a megabyte each decoded; a count alone is not a budget.
        cache.totalCostLimit = 256 << 20
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: configuration)
    }

    /// Deezer will render any square size, but each one is a separate download and a separate
    /// cache entry. Snapping to a few steps lets a grid card and a detail header share one image.
    private static let steps = [56, 120, 264, 500, 1000]

    static func step(for size: Int) -> Int {
        steps.first { $0 >= size } ?? 1200
    }

    private static func url(for picture: Artwork, size: Int) -> URL? {
        picture.url(size: step(for: size), format: .jpeg(quality: 80))
    }

    /// What's already decoded, to draw at once rather than after a frame of placeholder and a fade.
    nonisolated func cached(_ picture: Artwork, size: Int) -> NSImage? {
        Self.url(for: picture, size: size).flatMap { cache.object(forKey: $0 as NSURL) }
    }

    func image(for picture: Artwork, size: Int) async -> NSImage? {
        guard let url = Self.url(for: picture, size: size) else { return nil }
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        if let running = inFlight[url] { return await running.value }

        let task = Task<NSImage?, Never> { [session] in
            guard let (data, _) = try? await session.data(from: url) else { return nil }
            return await Self.decode(data)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            let pixels = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
            cache.setObject(image, forKey: url as NSURL, cost: pixels * 4)
        }
        return image
    }

    /// `NSImage(data:)` would leave the decoding to the first draw, on the main thread.
    @concurrent
    private static func decode(_ data: Data) async -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

/// The art itself, wherever it appears: one load, one placeholder, one well, one hairline.
/// Callers differ only in whether they fix the size or let the layout decide.
private struct ArtworkContent<Outline: InsettableShape>: View {
    var picture: Artwork
    var shape: Outline
    var requestedSize: Int
    var placeholderSize: CGFloat

    /// Kept with the picture it's of, so a view whose picture changes never shows the last one's.
    @State private var loaded: (picture: Artwork, image: NSImage?)?

    var body: some View {
        let image = loaded?.picture == picture ? loaded?.image : ArtworkLoader.shared.cached(picture, size: requestedSize)
        shape.fill(Color.sunken)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    Image(systemName: picture.kind == .artist ? "music.mic" : "music.note")
                        .font(.system(size: placeholderSize, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.06), lineWidth: 1) }
            .animation(Motion.quick, value: image != nil)
            .task(id: picture) {
                let image = await ArtworkLoader.shared.image(for: picture, size: requestedSize)
                if !Task.isCancelled { loaded = (picture, image) }
            }
    }
}

extension Artwork {
    /// People are round, records square.
    var isRound: Bool { kind == .artist || kind == .user }
}

struct ArtworkView: View {
    var picture: Artwork
    var side: CGFloat
    var corner: CGFloat = Metrics.artworkCorner

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ArtworkContent(
            picture: picture,
            shape: RoundedRectangle(cornerRadius: picture.isRound ? side / 2 : corner, style: .continuous),
            requestedSize: Int(side * displayScale),
            placeholderSize: side * 0.3
        )
        .frame(width: side, height: side)
    }
}

/// Sizes itself from its container rather than a fixed side, so grid cards stay square
/// without measuring geometry (which feeds back into the layout that produced it).
struct FillingArtworkView: View {
    var picture: Artwork

    var body: some View {
        if picture.isRound {
            content(Circle())
        } else {
            content(RoundedRectangle(cornerRadius: Metrics.cardCorner, style: .continuous))
        }
    }

    private func content(_ shape: some InsettableShape) -> some View {
        ArtworkContent(picture: picture, shape: shape, requestedSize: 500, placeholderSize: 34)
    }
}
