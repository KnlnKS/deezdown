import Foundation

/// Puts a file's tags in front of its audio, and its ID3v1 trailer behind, as the audio passes
/// on its way to disk, so a file is tagged in the same pass that writes it. Whatever tags the
/// audio arrived with are dropped; a FLAC stream's own blocks are kept.
struct TagSplicer {
    enum Layout: Sendable {
        case none
        case id3(header: [UInt8], trailer: [UInt8])
        /// Metadata blocks to follow the stream's own, the last one flagged as such.
        case flac(blocks: [UInt8])
    }

    private static let id3v1Size = 128

    private let layout: Layout
    /// The start of the audio, held until the tags it came with have ended.
    private var head: [UInt8] = []
    /// Bytes of an old ID3v2 tag still to drop.
    private var skip = 0
    private var inBody = false
    /// The last bytes seen, which may be an old ID3v1 tag.
    private var tail: [UInt8] = []
    /// False when FLAC was promised and something else arrived; it then passes untouched.
    private(set) var isTagged = true

    init(_ layout: Layout) {
        self.layout = layout
        if case .none = layout { inBody = true }
    }

    mutating func consume(_ bytes: UnsafeRawBufferPointer, into emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        var bytes = bytes
        if skip > 0 {
            let dropped = min(skip, bytes.count)
            skip -= dropped
            bytes = UnsafeRawBufferPointer(rebasing: bytes[dropped...])
        }
        guard !inBody else { return try body(bytes, emit) }
        head.append(contentsOf: bytes)
        guard let start = try openHead(emit) else { return }
        inBody = true
        let rest = head[start...]
        head = []
        try rest.withUnsafeBytes { try body($0, emit) }
    }

    mutating func finish(into emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        if !inBody {
            if case .id3(let header, _) = layout { try header.withUnsafeBytes(emit) } else { isTagged = false }
            try head.withUnsafeBytes(emit)
        }
        guard case .id3(_, let trailer) = layout else { return }
        if !(tail.count == Self.id3v1Size && tail.starts(with: "TAG".utf8)) { try tail.withUnsafeBytes(emit) }
        try trailer.withUnsafeBytes(emit)
    }

    /// Writes the new tags once the old ones can be told from the audio, and says where in the
    /// head the audio starts; nil while more is needed.
    private mutating func openHead(_ emit: (UnsafeRawBufferPointer) throws -> Void) throws -> Int? {
        switch layout {
        case .none: return 0
        case .id3(let header, _):
            guard head.count >= 10 else { return nil }
            try header.withUnsafeBytes(emit)
            guard head.starts(with: "ID3".utf8) else { return 0 }
            let size = 10 + head[6..<10].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
            skip = max(0, size - head.count)
            return min(size, head.count)
        case .flac(let blocks):
            guard head.count >= 4 else { return nil }
            guard head.starts(with: "fLaC".utf8) else {
                isTagged = false
                return 0
            }
            var kept: [UInt8] = Array("fLaC".utf8)
            var offset = 4
            while true {
                guard offset + 4 <= head.count else { return nil }
                let type = head[offset] & 0x7F
                let length = Int(head[offset + 1]) << 16 | Int(head[offset + 2]) << 8 | Int(head[offset + 3])
                guard offset + 4 + length <= head.count else { return nil }
                // Stream info, seek table and cue sheet describe the audio; the rest is replaced.
                if type == 0 || type == 3 || type == 5 {
                    kept.append(type)
                    kept.append(contentsOf: head[offset + 1..<offset + 4 + length])
                }
                let isLast = head[offset] & 0x80 != 0
                offset += 4 + length
                if isLast { break }
            }
            kept.append(contentsOf: blocks)
            try kept.withUnsafeBytes(emit)
            return offset
        }
    }

    /// Audio on its way through; an MP3's last bytes wait to be checked for an old ID3v1 tag.
    private mutating func body(_ bytes: UnsafeRawBufferPointer, _ emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard case .id3 = layout else { return try emit(bytes) }
        let released = tail.count + bytes.count - Self.id3v1Size
        guard released > 0 else { return tail.append(contentsOf: bytes) }
        if released <= tail.count {
            try tail.withUnsafeBytes { try emit(UnsafeRawBufferPointer(rebasing: $0[..<released])) }
            tail.removeFirst(released)
            tail.append(contentsOf: bytes)
        } else {
            try tail.withUnsafeBytes(emit)
            let split = released - tail.count
            try emit(UnsafeRawBufferPointer(rebasing: bytes[..<split]))
            tail.removeAll(keepingCapacity: true)
            tail.append(contentsOf: bytes[split...])
        }
    }
}
