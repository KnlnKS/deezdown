import Foundation

/// The metadata blocks a tagged FLAC carries after its stream's own: its comments, then its cover.
enum FLACBlocks {
    static func make(comments: [(field: String, value: String)], picture: Data?) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(4096 + (picture?.count ?? 0))

        block(4, isLast: picture == nil, in: &bytes) { bytes in
            let vendor = "deezdown".utf8
            bytes.appendLittleEndian(UInt32(vendor.count))
            bytes.append(contentsOf: vendor)
            bytes.appendLittleEndian(UInt32(comments.count))
            for (field, value) in comments {
                bytes.appendLittleEndian(UInt32(field.utf8.count + 1 + value.utf8.count))
                bytes.append(contentsOf: field.utf8)
                bytes.append(UInt8(ascii: "="))
                bytes.append(contentsOf: value.utf8)
            }
        }

        guard let picture else { return bytes }
        // The front cover, described as deemix describes it.
        block(6, isLast: true, in: &bytes) { bytes in
            let dimensions = ImageDimensions.read(picture) ?? (0, 0, 24)
            let mime = ImageDimensions.mimeType(of: picture).utf8
            for field in [3, mime.count] { bytes.appendBigEndian(UInt32(field)) }
            bytes.append(contentsOf: mime)
            bytes.appendBigEndian(UInt32(5))
            bytes.append(contentsOf: "cover".utf8)
            for field in [dimensions.width, dimensions.height, dimensions.depth, 0, picture.count] {
                bytes.appendBigEndian(UInt32(field))
            }
            bytes.append(contentsOf: picture)
        }
        return bytes
    }

    private static func block(_ type: UInt8, isLast: Bool, in bytes: inout [UInt8], _ write: (inout [UInt8]) -> Void) {
        let header = bytes.count
        bytes.append(contentsOf: [type | (isLast ? 0x80 : 0), 0, 0, 0])
        write(&bytes)
        bytes.storeBigEndian(bytes.count - header - 4, count: 3, at: header + 1)
    }
}
