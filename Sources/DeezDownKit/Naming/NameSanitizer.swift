import Foundation

enum NameSanitizer {
    /// One bit per ASCII byte HFS+/APFS or Finder refuses in a name, in two words.
    private static let illegal: (low: UInt64, high: UInt64) = "\0/\\:*?\"<>|".utf8.reduce((0, 0)) { masks, byte in
        byte < 64 ? (masks.low | 1 << byte, masks.high) : (masks.low, masks.high | 1 << (byte - 64))
    }

    static func isIllegal(_ byte: UInt8) -> Bool {
        byte < 64 ? illegal.low >> byte & 1 != 0 : byte < 128 && illegal.high >> (byte - 64) & 1 != 0
    }

    static func isIllegal(_ character: Character) -> Bool {
        character.asciiValue.map(isIllegal) ?? false
    }

    /// APFS takes 255 UTF-8 bytes a name, and a track's name grows on disk by up to a Keep Both
    /// counter, its extension and the suffix it is written under.
    static let segmentLimit = 255 - " (999).flac.retag".utf8.count

    /// Deezer titles routinely contain characters HFS+/APFS or Finder will not accept. Plain
    /// ASCII is already in canonical form, so only other text is normalised.
    static func fixName(_ name: String, replacer: String) -> String {
        var output = name
        if name.utf8.contains(where: isIllegal) {
            output = ""
            output.reserveCapacity(name.utf8.count)
            for scalar in name.unicodeScalars {
                if scalar.isASCII, isIllegal(UInt8(scalar.value)) {
                    output += replacer
                } else {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        return output.utf8.allSatisfy { $0 < 0x80 } ? output : output.precomposedStringWithCanonicalMapping
    }

    /// Path components have a hard byte limit; cut whole characters rather than fail at write time.
    static func fixLongName(_ name: String) -> String {
        guard name.utf8.count > segmentLimit else { return name }
        var bytes = 0
        return String(name.prefix { character in
            bytes += character.utf8.count
            return bytes <= segmentLimit
        })
    }

    /// A component that is only dots or spaces is invisible to Finder and breaks path joins.
    static func antiDot(_ name: String) -> String {
        var trimmed = name
        while let last = trimmed.last, last == "." || last == " " || last.isNewline {
            trimmed.removeLast()
        }
        return trimmed.allSatisfy({ $0 == "." || ($0.isWhitespace && !$0.isNewline) }) ? "dot" : trimmed
    }

    static func component(_ name: String, replacer: String) -> String {
        antiDot(fixLongName(fixName(name, replacer: replacer)))
    }

    static func pad(_ value: Int, total: Int, settings: DownloadSettings) -> String {
        let digits = String(value)
        guard settings.padTracks else { return digits }
        var width = settings.paddingSize > 0 ? settings.paddingSize : String(max(total, 1)).count
        if settings.padSingleDigit, width == 1 { width = 2 }
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}
