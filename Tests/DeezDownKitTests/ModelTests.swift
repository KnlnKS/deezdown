import Foundation
import Testing
@testable import DeezDownKit

@Test func `duplicate artists that are substrings of another are dropped`() {
    #expect(Track.removingSubstringDuplicates(["Daft Punk", "Daft"]) == ["Daft Punk"])
    #expect(Track.removingSubstringDuplicates(["Kanye West", "Jay-Z"]) == ["Kanye West", "Jay-Z"])
    #expect(Track.removingSubstringDuplicates(["A", "A"]) == ["A"])
}

@Test(arguments: [
    ("Title (feat. Someone)", "Title"),
    ("Title [ft. Someone]", "Title"),
    ("Title feat. Someone", "Title"),
    ("Title feat. Someone (Remix)", "Title (Remix)"),
    ("Title", "Title"),
    ("Defeated", "Defeated"),
])
func `featured artists are stripped from titles without eating real words`(input: String, expected: String) {
    #expect(Track.removingFeatures(from: input) == expected)
}

@Test func `dates parse and render through every supported format`() throws {
    let date = try #require(CustomDate(deezerString: "2001-03-12"))
    #expect(date.year == "2001")
    #expect(date.month == "03")
    #expect(date.day == "12")
    #expect(date.formatted("Y-M-D") == "2001-03-12")
    #expect(date.formatted("D-M-Y") == "12-03-2001")
    #expect(date.formatted("Y") == "2001")
    #expect(CustomDate(deezerString: "0000-00-00") == nil)
}

@Test func `gateway values decode leniently whether deezer sends strings or numbers`() throws {
    let json = try JSON(parsing: #"{"a": "3135556", "b": "", "c": 3135556, "d": "1", "e": [], "f": 12.9, "g": "-7"}"#)
    #expect(json["a"].intValue == 3_135_556)
    #expect(json["b"].intValue == nil)
    #expect(json["c"].stringValue == "3135556")
    #expect(json["d"].boolValue == true)
    #expect(json["e"].isEmpty)
    #expect(json["f"].intValue == 12)
    #expect(json["g"].intValue == -7)
    #expect(json["missing"].isEmpty)
}

@Test func `the tape reads back what JSONSerialization does`() throws {
    let text = #"""
        {"s": "a\"b\\c\/d\n\u00e9\ud83d\ude00", "n": [1, -2.5e3, true, false, null, {}, []],
         "o": {"k\u0041": {"deep": [[["x"]]]}, "": 0}, "u": "日本"}
        """#
    let json = try JSON(parsing: text)
    let expected = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    #expect(json["s"].stringValue == expected["s"] as? String)
    #expect(json["u"].stringValue == "日本")
    #expect(json["n"].array.count == 7)
    #expect(json["n"][1].doubleValue == -2500)
    #expect(json["n"][4].isNull)
    #expect(json["o"]["kA"]["deep"][0][0][0].stringValue == "x")
    #expect(json["o"][""].intValue == 0)
    #expect(json["o"].members.map(\.key).sorted() == ["", "kA"])
    for broken in ["{", "[1,]x", #"{"a" 1}"#, "tru", #""abc"#, "{} {}"] {
        #expect(throws: JSONError.self) { try JSON(parsing: broken) }
    }
}

@Test(arguments: [JSONEncoder.OutputFormatting(), .prettyPrinted])
func `random documents read back as they were written`(formatting: JSONEncoder.OutputFormatting) throws {
    var random = SplitMix(seed: 7)
    let encoder = JSONEncoder()
    encoder.outputFormatting = formatting
    for _ in 0..<200 {
        let value = random.value(depth: 4)
        #expect(try JSONValue(parsing: encoder.encode(value)) == value)
    }
}

/// Seeded, so a failure replays.
private struct SplitMix: RandomNumberGenerator {
    var seed: UInt64

    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func value(depth: Int) -> JSONValue {
        let scalars: [Character] = ["a", "Z", "0", " ", "\"", "\\", "/", "\n", "\t", "\u{01}", "é", "日", "😀"]
        let string = { (random: inout SplitMix) in
            String((0..<Int.random(in: 0...8, using: &random)).map { _ in scalars.randomElement(using: &random)! })
        }
        switch Int.random(in: depth > 0 ? 0...6 : 0...4, using: &self) {
        case 0: return .null
        case 1: return .bool(Bool.random(using: &self))
        case 2: return .int(Int.random(in: -1_000_000_000_000...1_000_000_000_000, using: &self))
        case 3: return .double(Double(Int.random(in: -10_000...10_000, using: &self)) + 0.5)
        case 4: return .string(string(&self))
        case 5: return .array((0..<Int.random(in: 0...4, using: &self)).map { _ in value(depth: depth - 1) })
        default:
            return .object(
                Dictionary((0..<Int.random(in: 0...4, using: &self)).map { _ in (string(&self), value(depth: depth - 1)) }) { $1 }
            )
        }
    }
}

@Test func `charts lead with the world and the account's country, apart from the years in review`() throws {
    let charts = try ["Top Argentina", "Top USA", "Top Argentina 2025", "Top Worldwide", "Top France"].map {
        PlaylistSummary(publicData: try JSON(parsing: #"{"title": "\#($0)"}"#))
    }
    let american = ChartList(charts, home: "US")
    #expect(american.countries.map(\.chartName) == ["Worldwide", "USA", "Argentina", "France"])
    #expect(american.years.map(\.chartName) == ["Argentina 2025"])
    #expect(ChartList(charts, home: "FR").countries.map(\.chartName) == ["Worldwide", "France", "Argentina", "USA"])
    #expect(ChartList(charts, home: "US", filter: "arg").countries.map(\.chartName) == ["Argentina"])
}
