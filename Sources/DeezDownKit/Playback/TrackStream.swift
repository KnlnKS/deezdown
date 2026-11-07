import AVFoundation
import Synchronization
import UniformTypeIdentifiers

/// Finds each track's stream for playback.
public struct TrackStreamer: Sendable {
    private let session: DeezerSession
    private let downloader = MediaDownloader()

    public init(session: DeezerSession) {
        self.session = session
    }

    /// The track at the quality downloads use, else the best below it Deezer has. 360 Reality
    /// Audio, which AVFoundation can't play, streams as FLAC.
    public func stream(_ trackID: String, settings: DownloadSettings) async throws -> TrackStream {
        guard let entry = try await session.trackList(ids: [trackID]).first else { throw DownloadFailure(.notOnDeezer) }
        var settings = settings
        settings.fallbackBitrate = true
        let format = settings.maxBitrate.isSpatial ? .flac : settings.maxBitrate
        let resolver = MediaResolver(session: session, settings: settings)
        return TrackStream(try await resolver.resolve([Track(gateway: entry)], format: format)[0].get(), downloader: downloader)
    }
}

/// One track's audio for AVFoundation, deciphered into memory as it arrives and served from
/// there: playback starts on the first bytes, and seeking back or replaying costs nothing. A seek
/// past the download waits for it to get there.
///
/// The asset's loader holds this weakly, so whoever plays the asset keeps the stream.
public final class TrackStream: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    public let asset: AVURLAsset

    private struct Buffer {
        var bytes = Data()
        /// Known from the response's headers once the first bytes are in, and for certain at the end.
        var length: Int?
        var failure: (any Error)?
        var waiting: [AVAssetResourceLoadingRequest] = []
        var download: Task<Void, Never>?
    }

    private static let loaderQueue = DispatchQueue(label: "deezdown.track-stream")
    private let media: ResolvedMedia
    private let downloader: MediaDownloader
    private let contentType: String?
    private let buffer = Mutex(Buffer())

    init(_ media: ResolvedMedia, downloader: MediaDownloader) {
        self.media = media
        self.downloader = downloader
        contentType = UTType(filenameExtension: media.format.fileExtension)?.identifier
        // Left to estimate, AVFoundation seeks a FLAC tens of seconds short of where it says. An
        // MP3 seeks true either way, and precise timing would hold it back until it's all in.
        asset = AVURLAsset(
            url: URL(string: "deezdown-stream://track/\(media.track.id).\(media.format.fileExtension)")!,
            options: [AVURLAssetPreferPreciseDurationAndTimingKey: media.format == .flac]
        )
        super.init()
        asset.resourceLoader.setDelegate(self, queue: Self.loaderQueue)
    }

    deinit {
        buffer.withLock { $0.download?.cancel() }
    }

    /// Downloads the whole track, if it isn't already, and returns once it's in or has failed.
    public func loaded() async {
        load()
        await buffer.withLock { $0.download }?.value
    }

    /// Starts the download ahead of the player asking for it.
    public func load() {
        buffer.withLock { buffer in
            guard buffer.download == nil else { return }
            // Weak, so a stream nobody plays any more stops downloading at its next chunk.
            buffer.download = Task { [weak self, media, downloader] in
                do {
                    try await downloader.open(media).read(start: { self?.begin(length: $0) }) { bytes in
                        guard let self else { throw CancellationError() }
                        self.receive(bytes)
                    }
                    self?.end(nil)
                } catch {
                    self?.end(error)
                }
            }
        }
    }

    private func begin(length: Int?) {
        guard let length else { return }
        buffer.withLock { buffer in
            buffer.length = length
            buffer.bytes.reserveCapacity(length)
        }
    }

    private func receive(_ bytes: UnsafeRawBufferPointer) {
        buffer.withLock { buffer in
            buffer.bytes.append(bytes.assumingMemoryBound(to: UInt8.self))
            serve(&buffer)
        }
    }

    private func end(_ failure: (any Error)?) {
        buffer.withLock { buffer in
            if let failure {
                buffer.failure = failure
            } else {
                buffer.length = buffer.bytes.count
            }
            serve(&buffer)
        }
    }

    /// Answers what it can of every waiting request, and lets go of those it has finished.
    private func serve(_ buffer: inout Buffer) {
        guard let length = buffer.length else {
            guard let failure = buffer.failure else { return }
            for request in buffer.waiting { request.finishLoading(with: failure) }
            return buffer.waiting.removeAll()
        }
        let bytes = buffer.bytes
        let failure = buffer.failure
        buffer.waiting.removeAll { request in
            if let info = request.contentInformationRequest {
                info.contentType = contentType
                info.contentLength = Int64(length)
                info.isByteRangeAccessSupported = true
            }
            guard let data = request.dataRequest else {
                request.finishLoading()
                return true
            }
            let end = data.requestsAllDataToEndOfResource ? length : min(length, Int(data.requestedOffset) + data.requestedLength)
            let available = min(end, bytes.count)
            if Int(data.currentOffset) < available { data.respond(with: bytes.subdata(in: Int(data.currentOffset)..<available)) }
            if available < end, let failure {
                request.finishLoading(with: failure)
            } else if available == end || bytes.count == length {
                request.finishLoading()
            } else {
                return false
            }
            return true
        }
    }

    public func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        load()
        buffer.withLock { buffer in
            buffer.waiting.append(request)
            serve(&buffer)
        }
        return true
    }

    public func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        buffer.withLock { $0.waiting.removeAll { $0 === request } }
    }
}
