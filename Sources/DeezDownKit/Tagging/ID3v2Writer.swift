import Foundation

/// Builds an ID3v2.3 tag in one buffer, each size filled in once what it measures is written.
struct ID3v2Writer {
    private var bytes: [UInt8] = Array("ID3".utf8) + [0x03, 0x00, 0x00, 0, 0, 0, 0]

    init(reserving capacity: Int) {
        bytes.reserveCapacity(capacity + 4096)
    }

    private static let unicode: UInt8 = 0x01

    mutating func addText(_ identifier: StaticString, _ value: String) {
        guard !value.isEmpty else { return }
        frame(identifier) {
            $0.append(Self.unicode)
            $0.appendUTF16(value)
        }
    }

    mutating func addUserText(_ description: String, _ value: String) {
        guard !value.isEmpty else { return }
        frame("TXXX") {
            $0.append(Self.unicode)
            $0.appendUTF16(description, terminated: true)
            $0.appendUTF16(value)
        }
    }

    mutating func addUnsyncedLyrics(_ lyrics: String) {
        guard !lyrics.isEmpty else { return }
        frame("USLT") {
            $0.append(Self.unicode)
            $0.append(contentsOf: "XXX".utf8)
            $0.appendUTF16("", terminated: true)
            $0.appendUTF16(lyrics)
        }
    }

    mutating func addSyncedLyrics(_ lines: [Lyrics.Line]) {
        guard lines.contains(where: { !$0.text.isEmpty }) else { return }
        frame("SYLT") {
            $0.append(Self.unicode)
            $0.append(contentsOf: "XXX".utf8)
            $0.append(contentsOf: [0x02, 0x01])
            $0.appendUTF16("", terminated: true)
            for line in lines where !line.text.isEmpty {
                $0.appendUTF16(line.text, terminated: true)
                $0.appendBigEndian(UInt32(max(0, line.milliseconds)))
            }
        }
    }

    mutating func addInvolvedPeople(_ pairs: [(role: Track.Role, name: String)]) {
        guard !pairs.isEmpty else { return }
        frame("IPLS") {
            $0.append(Self.unicode)
            for pair in pairs {
                $0.appendUTF16(pair.role.rawValue, terminated: true)
                $0.appendUTF16(pair.name, terminated: true)
            }
        }
    }

    /// The front cover, described as deemix describes it.
    mutating func addPicture(_ image: Data, useUnicode: Bool) {
        frame("APIC") {
            $0.append(useUnicode ? Self.unicode : 0x00)
            $0.append(contentsOf: ImageDimensions.mimeType(of: image).utf8)
            $0.append(contentsOf: [0x00, 0x03])
            if useUnicode {
                $0.appendUTF16("cover", terminated: true)
            } else {
                $0.append(contentsOf: "cover\0".utf8)
            }
            $0.append(contentsOf: image)
        }
    }

    /// A rating with no e-mail and no play counter, as deemix writes it.
    mutating func addPopularimeter(rating: UInt8) {
        frame("POPM") { $0.append(contentsOf: [0x00, rating]) }
    }

    private mutating func frame(_ identifier: StaticString, _ write: (inout [UInt8]) -> Void) {
        bytes.append(contentsOf: UnsafeBufferPointer(start: identifier.utf8Start, count: 4))
        let size = bytes.count
        bytes.append(contentsOf: [0, 0, 0, 0, 0, 0])
        write(&bytes)
        bytes.storeBigEndian(bytes.count - size - 6, count: 4, at: size)
    }

    /// The tag's own size is synchsafe: seven bits a byte.
    mutating func finished() -> [UInt8] {
        let size = bytes.count - 10
        for index in 0..<4 { bytes[6 + index] = UInt8(size >> ((3 - index) * 7) & 0x7F) }
        return bytes
    }
}

extension [UInt8] {
    /// UTF-16 with its byte order mark, as ID3v2.3 spells Unicode text.
    fileprivate mutating func appendUTF16(_ text: String, terminated: Bool = false) {
        append(contentsOf: [0xFF, 0xFE])
        for unit in text.utf16 { appendLittleEndian(unit) }
        if terminated { append(contentsOf: [0x00, 0x00]) }
    }
}
