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

    /// Streams `media` to `destination`, deciphered and tagged on the way. The tags are awaited
    /// only once the response has begun, so they are fetched while it starts. Returns whether
    /// they went in.
    func download(
        _ media: ResolvedMedia,
        to destination: URL,
        layout: () async -> TagSplicer.Layout,
        onProgress: @Sendable (Double) -> Void = { _ in }
    ) async throws -> Bool {
        var lastFailure = DownloadFailure(.notAvailable)
        for url in media.urls {
            do {
                let (response, body) = try await bodies.start(urlSession.dataTask(with: url))
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw DownloadFailure(.network("HTTP \(http.statusCode)"))
                }
                let expected = response.expectedContentLength
                if expected == 0 { throw DownloadFailure(.emptyStream) }
                let decryptor = Self.isEncrypted(url) ? try StripeDecryptor(trackID: media.track.id) : nil
                let layout = await layout()
                try Task.checkCancellation()
                // Reported a percent at a time, and only with a length to measure against.
                var reported = 0.0
                return try await write(body, through: decryptor, layout: layout, to: destination) { received in
                    guard expected > 0 else { return }
                    let fraction = min(1, Double(received) / Double(expected))
                    guard fraction - reported >= 0.01 || (fraction == 1 && reported < 1) else { return }
                    reported = fraction
                    onProgress(fraction)
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastFailure = DownloadFailure(error)
                // Another mirror would only fill the disk again.
                if lastFailure.reason == .noSpaceLeft { break }
            }
        }
        throw lastFailure
    }

    private func write(
        _ body: ResponseBodies.Body, through decryptor: StripeDecryptor?, layout: TagSplicer.Layout, to destination: URL,
        progress: (Int64) -> Void
    ) async throws -> Bool {
        let partial = destination.appendingPathExtension("part")
        let manager = FileManager.default
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        var splicer = TagSplicer(layout)
        var received: Int64 = 0

        do {
            let writer = try FileWriter(creating: partial)
            func pass(_ audio: UnsafeRawBufferPointer) throws { try splicer.consume(audio, into: writer.write) }
            for try await chunk in body {
                try Task.checkCancellation()
                if let decryptor { try decryptor.consume(chunk, into: pass) } else { try chunk.withUnsafeBytes(pass) }
                received += Int64(chunk.count)
                progress(received)
            }
            // A canceled stream simply ends, which must not pass for a complete file.
            try Task.checkCancellation()
            try decryptor?.finish(into: pass)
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
