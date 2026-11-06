import Foundation
import Testing
@testable import DeezDownKit

@Test func `cover dimensions are read from png and jpeg headers, slice or not`() throws {
    var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    png += Data([0, 0, 0, 0x0D]) + Data("IHDR".utf8)
    png += Data([0, 0, 0x03, 0x20]) + Data([0, 0, 0x02, 0x58])  // 800 x 600
    png += Data([0x08, 0x02])  // 8 bits, truecolour
    #expect(ImageDimensions.read(png).map { [$0.width, $0.height, $0.depth] } == [800, 600, 24])

    var jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]) + Data(repeating: 0, count: 14)
    jpeg += Data([0xFF, 0xC0, 0x00, 0x11, 0x08])
    jpeg += Data([0x02, 0x58, 0x03, 0x20, 0x03])  // 600 high, 800 wide, three components
    #expect(ImageDimensions.read(jpeg).map { [$0.width, $0.height, $0.depth] } == [800, 600, 24])

    let padded = (Data(repeating: 0xAB, count: 32) + jpeg).dropFirst(32)
    #expect(ImageDimensions.read(padded).map(\.width) == 800)

    #expect(ImageDimensions.read(Data([0x00, 0x01, 0x02])) == nil)
}

private func splice(_ input: [UInt8], _ layout: TagSplicer.Layout, chunk: Int) throws -> (bytes: [UInt8], tagged: Bool) {
    var splicer = TagSplicer(layout)
    var output: [UInt8] = []
    for start in stride(from: 0, to: input.count, by: chunk) {
        try input[start..<min(start + chunk, input.count)].withUnsafeBytes { try splicer.consume($0) { output += $0 } }
    }
    try splicer.finish { output += $0 }
    return (output, splicer.isTagged)
}

@Test(arguments: [1, 7, 4096])
func `an mp3 passing through loses its old tags and gains the new ones however it arrives`(chunk: Int) throws {
    let audio = [UInt8](repeating: 0xAB, count: 5000)
    let old = Array("ID3".utf8) + [3, 0, 0, 0, 0, 0, 20] + [UInt8](repeating: 1, count: 20)
    let oldTrailer = Array("TAG".utf8) + [UInt8](repeating: 2, count: 125)
    let (header, trailer) = (Array("HEADER".utf8), Array("TRAILER".utf8))
    let spliced = try splice(old + audio + oldTrailer, .id3(header: header, trailer: trailer), chunk: chunk)
    #expect(spliced.bytes == header + audio + trailer)
    #expect(try splice(audio, .id3(header: header, trailer: []), chunk: chunk).bytes == header + audio)
}

@Test(arguments: [1, 7, 4096])
func `a flac passing through keeps its stream blocks and trades the rest for the new ones`(chunk: Int) throws {
    let streamInfo = [0x00, 0, 0, 34] + [UInt8](repeating: 3, count: 34)
    let comments = [0x04, 0, 0, 10] + [UInt8](repeating: 4, count: 10)
    let padding = [0x81, 0, 0, 8] + [UInt8](repeating: 0, count: 8)
    let audio = [UInt8](repeating: 0xCD, count: 5000)
    let blocks = FLACBlocks.make(comments: [("TITLE", "Song")], picture: nil)
    let spliced = try splice(Array("fLaC".utf8) + streamInfo + comments + padding + audio, .flac(blocks: blocks), chunk: chunk)
    #expect(spliced.tagged)
    #expect(spliced.bytes == Array("fLaC".utf8) + streamInfo + blocks + audio)
    #expect(blocks.first == 0x84)

    let notFLAC = try splice(audio, .flac(blocks: blocks), chunk: chunk)
    #expect(!notFLAC.tagged)
    #expect(notFLAC.bytes == audio)
}
