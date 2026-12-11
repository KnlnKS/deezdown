import Foundation

/// The tracks and albums that have been downloaded and where, kept after the queue forgets them.
/// A playlist or an artist goes on changing, so having downloaded one once says nothing of it now.
/// An entry lasts as long as what it points at does.
public actor DownloadLedger {
    /// The whole ledger each time it changes, for its one reader.
    public nonisolated let snapshots: AsyncStream<[DeezerLink: URL]>

    private let continuation: AsyncStream<[DeezerLink: URL]>.Continuation
    private let file: URL
    private lazy var entries = (try? JSONDecoder().decode([DeezerLink: URL].self, from: Data(contentsOf: file))) ?? [:]

    public init(file: URL) {
        self.file = file
        (snapshots, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Forgets whatever has since been moved or deleted, and says what's left.
    public func prune() {
        let kept = entries.filter { FileManager.default.fileExists(atPath: $0.value.path(percentEncoded: false)) }
        if kept.count != entries.count {
            entries = kept
            save()
        }
        continuation.yield(entries)
    }

    func record(_ link: DeezerLink, at url: URL) {
        guard entries.updateValue(url, forKey: link) != url else { return }
        save()
        continuation.yield(entries)
    }

    private func save() {
        try? JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }
}
