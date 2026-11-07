import Testing
@testable import DeezDownKit

private func tracks(_ ids: ClosedRange<Int>) -> [TrackSummary] {
    ids.map { TrackSummary(gateway: try! JSON(parsing: #"{"SNG_ID": "\#($0)"}"#)) }
}

private extension PlayQueue {
    var order: [String] { entries.map(\.track.id) }
    var currentID: String? { current?.track.id }
}

@Suite struct PlayQueueTests {
    @Test func `tracks play now, next or last, and with nothing playing any placement plays`() {
        var queue = PlayQueue()
        queue.place(tracks(1...2), .last)
        #expect(queue.order == ["1", "2"] && queue.currentID == "1")
        queue.place(tracks(3...4), .now, from: 1)
        #expect(queue.order == ["3", "4"] && queue.currentID == "4")
        queue.jump(to: queue.entries[0].id)
        queue.place(tracks(5...5), .last)
        queue.place(tracks(6...7), .next)
        #expect(queue.order == ["3", "6", "7", "4", "5"])
    }

    @Test func `unshuffling restores the given order with what was added and removed meanwhile`() {
        var queue = PlayQueue()
        queue.place(tracks(1...6), .now, from: 2)
        queue.shuffles = true
        #expect(queue.currentID == "3" && Set(queue.upNext.map(\.track.id)) == ["4", "5", "6"])
        queue.place(tracks(7...7), .next)
        queue.place(tracks(8...8), .last)
        queue.remove([queue.entries.first { $0.track.id == "5" }!.id])
        queue.shuffles = false
        #expect(queue.order == ["1", "2", "3", "7", "4", "6", "8"] && queue.currentID == "3")
    }

    @Test func `shuffled from a start, the start plays first and the rest follow`() {
        var queue = PlayQueue()
        queue.shuffles = true
        queue.place(tracks(1...5), .now, from: 3)
        #expect(queue.position == 0 && queue.currentID == "4" && Set(queue.order) == ["1", "2", "3", "4", "5"])
        queue.shuffles = false
        #expect(queue.order == ["1", "2", "3", "4", "5"] && queue.currentID == "4")
    }

    @Test func `repeat decides where moves past either end lead`() {
        var queue = PlayQueue()
        queue.place(tracks(1...2), .now, from: 1)
        #expect(!queue.step(.ended) && !queue.step(.forward) && queue.currentID == "2")
        #expect(queue.step(.back) && !queue.step(.back) && queue.currentID == "1")
        queue.repeatMode = .all
        #expect(queue.step(.back) && queue.currentID == "2")
        #expect(queue.peek(.ended)?.track.id == "1" && queue.peek(.failed) == nil)
        queue.repeatMode = .one
        #expect(queue.peek(.ended)?.track.id == "2" && queue.peek(.forward) == nil)
    }

    @Test func `up next reorders by a list's offsets and removal spares the current track`() {
        var queue = PlayQueue()
        queue.place(tracks(1...5), .now)
        queue.moveUpNext(fromOffsets: [0, 1], toOffset: 4)
        #expect(queue.order == ["1", "4", "5", "2", "3"])
        queue.moveUpNext(fromOffsets: [3], toOffset: 0)
        #expect(queue.order == ["1", "3", "4", "5", "2"])
        queue.remove(Set(queue.entries.map(\.id)))
        #expect(queue.order == ["1"] && queue.currentID == "1")
    }
}
