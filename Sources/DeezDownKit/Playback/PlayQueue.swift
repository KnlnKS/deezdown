import Foundation

/// The order tracks play in: what's playing, what follows, and how shuffle and repeat move
/// through it.
public struct PlayQueue: Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: Int
        public let track: TrackSummary

        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    }

    public enum Placement: Sendable { case now, next, last }

    public enum Repeat: String, CaseIterable, Sendable {
        case off, all, one

        public var next: Self {
            switch self {
            case .off: .all
            case .all: .one
            case .one: .off
            }
        }
    }

    /// Why the queue moves: a track that ends plays again under repeat one, and one that fails
    /// never wraps around, so a queue of failures can't loop.
    public enum Move: Sendable { case ended, forward, back, failed }

    public private(set) var entries: [Entry] = []
    /// The current entry's place in `entries`.
    public private(set) var position = 0
    public var repeatMode = Repeat.off
    /// Shuffled, what follows the current entry plays in any order; unshuffled, the order given returns.
    public var shuffles = false {
        didSet {
            guard shuffles != oldValue, let current else { return }
            if shuffles {
                shuffleUpNext(returningTo: entries)
            } else if let unshuffled {
                entries = unshuffled
                position = unshuffled.firstIndex(of: current)!
                self.unshuffled = nil
            }
        }
    }

    /// The order given, while shuffled. Additions and removals reach both; reordering, being
    /// about the shuffled order, reaches only `entries`.
    private var unshuffled: [Entry]?
    private var lastID = 0

    public init() {}

    public var current: Entry? { entries.indices.contains(position) ? entries[position] : nil }
    public var upNext: ArraySlice<Entry> { entries.isEmpty ? [] : entries[(position + 1)...] }

    /// The entry `move` would make current, or nil if it would leave the queue.
    public func peek(_ move: Move) -> Entry? { target(move).map { entries[$0] } }

    /// Makes current the entry `move` leads to; false, changing nothing, if it would leave the queue.
    public mutating func step(_ move: Move) -> Bool {
        guard let target = target(move) else { return false }
        position = target
        return true
    }

    private func target(_ move: Move) -> Int? {
        guard !entries.isEmpty else { return nil }
        if move == .ended, repeatMode == .one { return position }
        let next = position + (move == .back ? -1 : 1)
        if entries.indices.contains(next) { return next }
        return repeatMode == .all && move != .failed ? (next + entries.count) % entries.count : nil
    }

    /// Plays `tracks` from `start` in place of the queue, or puts them after the current entry or
    /// at the end. With nothing playing, any placement plays. Shuffled, `start` plays first and
    /// the rest follow in any order.
    public mutating func place(_ tracks: [TrackSummary], _ placement: Placement, from start: Int = 0) {
        guard tracks.indices.contains(start) else { return }
        let added = tracks.map { track in
            lastID += 1
            return Entry(id: lastID, track: track)
        }
        guard placement != .now, let current else {
            entries = added
            position = start
            unshuffled = nil
            guard shuffles else { return }
            entries.swapAt(0, start)
            position = 0
            shuffleUpNext(returningTo: added)
            return
        }
        if placement == .next {
            entries.insert(contentsOf: added, at: position + 1)
            if let at = unshuffled?.firstIndex(of: current) { unshuffled?.insert(contentsOf: added, at: at + 1) }
        } else {
            entries += added
            unshuffled? += added
        }
    }

    private mutating func shuffleUpNext(returningTo given: [Entry]) {
        unshuffled = given
        entries[(position + 1)...].shuffle()
    }

    public mutating func jump(to id: Entry.ID) {
        if let index = entries.firstIndex(where: { $0.id == id }) { position = index }
    }

    /// Takes entries out of the queue; the current one stays.
    public mutating func remove(_ ids: Set<Entry.ID>) {
        guard let current else { return }
        let isRemoved = { (entry: Entry) in entry != current && ids.contains(entry.id) }
        entries.removeAll(where: isRemoved)
        unshuffled?.removeAll(where: isRemoved)
        position = entries.firstIndex(of: current)!
    }

    /// Both counted within `upNext`, as a list's move hands them over.
    public mutating func moveUpNext(fromOffsets source: IndexSet, toOffset destination: Int) {
        var upNext = Array(upNext)
        let moving = source.map { upNext[$0] }
        for offset in source.reversed() { upNext.remove(at: offset) }
        upNext.insert(contentsOf: moving, at: destination - source.count { $0 < destination })
        entries.replaceSubrange((position + 1)..., with: upNext)
    }

    /// Keeps shuffle and repeat.
    public mutating func clear() {
        entries = []
        unshuffled = nil
        position = 0
    }
}
