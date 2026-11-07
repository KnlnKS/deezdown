import Foundation

final class MediaDownloader: Sendable {
    private let urlSession: URLSession
    private let bodies: ResponseBodies

    init() {
        let configuration = URLSessionConfiguration.deezer(connectionsPerHost: 12, timeout: 20)
        let bodies = ResponseBodies()
        self.bodies = bodies
        urlSession = URLSession(configuration: configuration, delegate: bodies, delegateQueue: nil)
    }

    deinit {
        urlSession.finishTasksAndInvalidate()
    }

    /// Deezer only enciphers streams served from these paths.
    static func isEncrypted(_ url: URL) -> Bool {
        let path = url.path()
        return path.contains("/media/") || path.contains("/mobile/")
    }

    /// A response under way whose headers promise a body.
    struct Transfer {
        let body: ResponseBodies.Body
        /// As the headers give it, before deciphering.
        let length: Int64?
        let decryptor: StripeDecryptor?

        /// The body, deciphered, as it arrives. `start` hears its deciphered length, if the headers
        /// give one, just ahead of the first bytes; `progress`, the bytes received so far.
        func read(
            start: (Int?) -> Void = { _ in }, progress: (Int64) -> Void = { _ in },
            into emit: (UnsafeRawBufferPointer) throws -> Void
        ) async throws {
            var started = false
            func pass(_ bytes: UnsafeRawBufferPointer) throws {
                if !started {
                    started = true
                    start(length.map { Int($0) - (decryptor?.skipped ?? 0) })
                }
                try emit(bytes)
            }
            var received: Int64 = 0
            for try await chunk in body {
                try Task.checkCancellation()
                if let decryptor { try decryptor.consume(chunk, into: pass) } else { try chunk.withUnsafeBytes(pass) }
                received += Int64(chunk.count)
                progress(received)
            }
            // A canceled stream simply ends, which must not pass for a complete one.
            try Task.checkCancellation()
            try decryptor?.finish(into: pass)
        }
    }

    /// The first of `media`'s mirrors to answer.
    func open(_ media: ResolvedMedia) async throws -> Transfer {
        try await firstMirror(media) { $0 }
    }

    /// Streams `media` to `destination`, deciphered and tagged on the way. The tags are awaited
    /// only once the response has begun, so they are fetched while it starts. Returns whether
    /// they went in.
    func download(
        _ media: ResolvedMedia,
        to destination: URL,
        layout: () async -> TagSplicer.Layout,
        onProgress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> Bool {
        try await firstMirror(media) { transfer in
            let layout = await layout()
            try Task.checkCancellation()
            // Reported a percent at a time, and only with a length to measure against.
            var reported = 0.0
            return try await write(transfer, layout: layout, to: destination) { received in
                guard let expected = transfer.length else { return }
                let fraction = min(1, Double(received) / Double(expected))
                guard fraction - reported >= 0.01 || (fraction == 1 && reported < 1) else { return }
                reported = fraction
                onProgress(fraction)
            }
        }
    }

    /// `body` on the first of `media`'s mirrors to see it through.
    private func firstMirror<Result>(_ media: ResolvedMedia, _ body: (Transfer) async throws -> Result) async throws -> Result {
        var lastFailure = DownloadFailure(.notAvailable)
        for url in media.urls {
            do {
                return try await body(try await open(url, trackID: media.track.id))
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastFailure = DownloadFailure(error)
                // Another mirror would only fill the disk again.
                if lastFailure.reason == .noSpaceLeft { break }
            }
        }
        throw lastFailure
    }

    private func open(_ url: URL, trackID: String) async throws -> Transfer {
        let (response, body) = try await bodies.start(urlSession.dataTask(with: url))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw DownloadFailure(.network("HTTP \(http.statusCode)"))
        }
        let length = response.expectedContentLength
        if length == 0 { throw DownloadFailure(.emptyStream) }
        return Transfer(
            body: body, length: length > 0 ? length : nil,
            decryptor: Self.isEncrypted(url) ? try StripeDecryptor(trackID: trackID) : nil
        )
    }

    private func write(
        _ transfer: Transfer, layout: TagSplicer.Layout, to destination: URL, progress: (Int64) -> Void
    ) async throws -> Bool {
        let partial = destination.appendingPathExtension("part")
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        var splicer = TagSplicer(layout)

        do {
            let writer = try FileWriter(creating: partial)
            try await transfer.read(progress: progress) { try splicer.consume($0, into: writer.write) }
            try splicer.finish(into: writer.write)
            try writer.close()
        } catch {
            try? manager.removeItem(at: partial)
            throw error
        }

        if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
            try manager.removeItem(at: destination)
        }
        try manager.moveItem(at: partial, to: destination)
        return splicer.isTagged
    }
}
