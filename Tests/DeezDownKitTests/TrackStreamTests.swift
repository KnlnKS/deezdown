import AVFoundation
import Testing
@testable import DeezDownKit

@Suite struct TrackStreamTests {
    @Test(arguments: [0, 3000])
    func `an enciphered stream plays through the loader, leading zeros dropped`(padding: Int) async throws {
        let sandbox = try Sandbox()
        let flac = sandbox.root.appending(path: "tone.flac")
        try writeTone(to: flac, seconds: 2)
        let plain = [UInt8](repeating: 0, count: padding) + [UInt8](try Data(contentsOf: flac))
        let source = try sandbox.write(Data(stripeEncrypt(plain, key: StripeCrypto.blowfishKey(trackID: "1"))), to: "media/tone.bin")
        let media = ResolvedMedia(track: Track(gateway: try JSON(parsing: #"{"SNG_ID": "1"}"#)), format: .flac, urls: [source])

        let stream = TrackStream(media, downloader: MediaDownloader())
        let duration = try await stream.asset.load(.duration)
        #expect(abs(duration.seconds - 2) < 0.05)
        let item = AVPlayerItem(asset: stream.asset)
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        while item.status == .unknown { try await Task.sleep(for: .milliseconds(20)) }
        #expect(item.status == .readyToPlay, "\(String(describing: item.error))")
    }
}

private func writeTone(to url: URL, seconds: Double) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let file = try AVAudioFile(
        forWriting: url,
        settings: [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 2]
    )
    let frames = AVAudioFrameCount(44100 * seconds)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
    buffer.frameLength = frames
    for channel in 0..<2 {
        for frame in 0..<Int(frames) { buffer.floatChannelData![channel][frame] = sin(Float(frame) * 0.06) * 0.3 }
    }
    try file.write(from: buffer)
}

@Suite(.live)
struct LiveTrackStream {
    @Test func `a Deezer track streams whole and plays`() async throws {
        let session = DeezerSession()
        try await session.login(arl: #require(liveARL))
        let stream = try await TrackStreamer(session: session).stream("3135556", settings: DownloadSettings())
        let duration = try await stream.asset.load(.duration)
        #expect(abs(duration.seconds - 226) < 3)
        let item = AVPlayerItem(asset: stream.asset)
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        while item.status == .unknown { try await Task.sleep(for: .milliseconds(20)) }
        #expect(item.status == .readyToPlay, "\(String(describing: item.error))")
    }
}
