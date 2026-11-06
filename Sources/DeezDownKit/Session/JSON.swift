import Foundation

/// A value in a parsed JSON document. The document is its bytes and one flat array of nodes, so
/// a response of any size is two allocations; nothing is decoded until it is read, and a lookup
/// steps from sibling to sibling by index.
public struct JSON: Sendable {
    let document: Document
    let index: UInt32

    final class Document: Sendable {
        /// Ends in a zero byte, so the parser can look one past the last byte without a bounds check.
        let bytes: [UInt8]
        let nodes: [Node]

        init(bytes: [UInt8], nodes: [Node]) {
            self.bytes = bytes
            self.nodes = nodes
        }
    }

    enum Kind: UInt32 {
        case null, `false`, `true`, number, string, array, object
    }

    struct Node {
        /// The kind in the top three bits, whether a string holds escapes in the next, and the
        /// offset of the value's first byte, inside the quotes for a string, in the rest.
        var head: UInt32
        /// Bytes for a scalar; elements, or members, for a container.
        var length: UInt32
        /// The node after this one and everything inside it.
        var next: UInt32

        init(_ kind: Kind, at offset: Int, length: Int, escaped: Bool = false, next: Int) {
            head = kind.rawValue << 29 | (escaped ? 1 << 28 : 0) | UInt32(offset)
            self.length = UInt32(length)
            self.next = UInt32(next)
        }

        var kind: Kind { Kind(rawValue: head >> 29)! }
        var isEscaped: Bool { head & 1 << 28 != 0 }
        var start: Int { Int(head & (1 << 28 - 1)) }
        var end: Int { start + Int(length) }
    }

    static let null = JSON(document: Document(bytes: [0], nodes: []), index: missing)
    private static let missing = UInt32.max
}

struct JSONError: Error {}

// MARK: - Parsing

extension JSON {
    init(parsing data: Data) throws {
        guard data.count < 1 << 28 else { throw JSONError() }
        let bytes = [UInt8](unsafeUninitializedCapacity: data.count + 1) { buffer, count in
            data.copyBytes(to: buffer.baseAddress!, count: data.count)
            buffer[data.count] = 0
            count = data.count + 1
        }
        var nodes: [Node] = []
        nodes.reserveCapacity(data.count / 8 + 1)
        try bytes.withUnsafeBufferPointer { try Self.parse($0, into: &nodes) }
        self.init(document: Document(bytes: bytes, nodes: nodes), index: 0)
    }

    init(parsing text: String) throws {
        try self.init(parsing: Data(text.utf8))
    }

    private static let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")

    /// One pass, no recursion: containers are closed from a stack of their node indices.
    private static func parse(_ b: UnsafeBufferPointer<UInt8>, into nodes: inout [Node]) throws {
        let end = b.count - 1
        var open: [Int] = []
        var i = skipSpace(b, 0)

        value: while true {
            switch b[i] {
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                let isObject = b[i] == UInt8(ascii: "{")
                open.append(nodes.count)
                nodes.append(Node(isObject ? .object : .array, at: i, length: 0, next: 0))
                i = skipSpace(b, i + 1)
                if b[i] != (isObject ? UInt8(ascii: "}") : UInt8(ascii: "]")) {
                    if isObject { i = try key(b, i, end, &nodes) }
                    continue value
                }
                nodes[open.removeLast()].next = UInt32(nodes.count)
                i += 1
            case quote:
                i = try string(b, i, end, &nodes)
            case UInt8(ascii: "t"): i = try literal(b, i, end, "true", .true, &nodes)
            case UInt8(ascii: "f"): i = try literal(b, i, end, "false", .false, &nodes)
            case UInt8(ascii: "n"): i = try literal(b, i, end, "null", .null, &nodes)
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                var j = i + 1
                while isNumeric(b[j]) { j += 1 }
                nodes.append(Node(.number, at: i, length: j - i, next: nodes.count + 1))
                i = j
            default:
                throw JSONError()
            }

            // A value has ended, and with it perhaps the containers it was the last of.
            while let top = open.last {
                i = skipSpace(b, i)
                let isObject = nodes[top].kind == .object
                nodes[top].length += 1
                if b[i] == UInt8(ascii: ",") {
                    i = skipSpace(b, i + 1)
                    if isObject { i = try key(b, i, end, &nodes) }
                    continue value
                }
                guard b[i] == (isObject ? UInt8(ascii: "}") : UInt8(ascii: "]")) else { throw JSONError() }
                nodes[top].next = UInt32(nodes.count)
                open.removeLast()
                i += 1
            }
            break
        }
        guard skipSpace(b, i) == end else { throw JSONError() }
    }

    private static func skipSpace(_ b: UnsafeBufferPointer<UInt8>, _ start: Int) -> Int {
        var i = start
        while b[i] == 0x20 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x09 { i += 1 }
        return i
    }

    private static func isNumeric(_ c: UInt8) -> Bool {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "."),
            UInt8(ascii: "e"), UInt8(ascii: "E"):
            true
        default: false
        }
    }

    private static func string(
        _ b: UnsafeBufferPointer<UInt8>, _ i: Int, _ end: Int, _ nodes: inout [Node]
    ) throws -> Int {
        var j = i + 1
        var escaped = false
        while b[j] != quote {
            if b[j] == backslash {
                escaped = true
                j += 1
            }
            guard j < end else { throw JSONError() }
            j += 1
        }
        nodes.append(Node(.string, at: i + 1, length: j - i - 1, escaped: escaped, next: nodes.count + 1))
        return j + 1
    }

    /// A member's name and its colon, leaving `i` on the value.
    private static func key(
        _ b: UnsafeBufferPointer<UInt8>, _ i: Int, _ end: Int, _ nodes: inout [Node]
    ) throws -> Int {
        guard b[i] == quote else { throw JSONError() }
        let colon = skipSpace(b, try string(b, i, end, &nodes))
        guard b[colon] == UInt8(ascii: ":") else { throw JSONError() }
        return skipSpace(b, colon + 1)
    }

    private static func literal(
        _ b: UnsafeBufferPointer<UInt8>, _ i: Int, _ end: Int, _ word: StaticString, _ kind: Kind,
        _ nodes: inout [Node]
    ) throws -> Int {
        let count = word.utf8CodeUnitCount
        guard i + count <= end, memcmp(b.baseAddress! + i, word.utf8Start, count) == 0 else { throw JSONError() }
        nodes.append(Node(kind, at: i, length: count, next: nodes.count + 1))
        return i + count
    }
}

// MARK: - Reading

extension JSON {
    private var node: Node? { index == Self.missing ? nil : document.nodes[Int(index)] }
    private var absent: JSON { JSON(document: document, index: Self.missing) }

    var kind: Kind { node?.kind ?? .null }
    var isNull: Bool { kind == .null }

    subscript(key: String) -> JSON {
        guard let node, node.kind == .object else { return absent }
        var key = key
        return key.withUTF8 { target in
            document.nodes.withUnsafeBufferPointer { nodes in
                document.bytes.withUnsafeBufferPointer { bytes in
                    let first = target.first ?? 0
                    var child = Int(index) + 1
                    for _ in 0..<node.length {
                        let name = nodes[child]
                        let matches =
                            name.isEscaped
                            ? Self.unescape(bytes, name).utf8.elementsEqual(target)
                            : Int(name.length) == target.count
                                && (target.isEmpty
                                    || (bytes[name.start] == first
                                        && memcmp(bytes.baseAddress! + name.start, target.baseAddress!, target.count) == 0))
                        if matches { return JSON(document: document, index: UInt32(child + 1)) }
                        child = Int(nodes[child + 1].next)
                    }
                    return absent
                }
            }
        }
    }

    subscript(position: Int) -> JSON {
        array.dropFirst(position).first ?? absent
    }

    struct Elements: Collection, Sendable {
        let document: Document
        let startIndex: UInt32
        let endIndex: UInt32
        let count: Int

        subscript(position: UInt32) -> JSON { JSON(document: document, index: position) }
        func index(after i: UInt32) -> UInt32 { document.nodes[Int(i)].next }
    }

    var array: Elements {
        guard let node, node.kind == .array else { return Elements(document: document, startIndex: 0, endIndex: 0, count: 0) }
        return Elements(document: document, startIndex: index + 1, endIndex: node.next, count: Int(node.length))
    }

    var members: [(key: String, value: JSON)] {
        guard let node, node.kind == .object else { return [] }
        var child = index + 1
        return (0..<node.length).map { _ in
            defer { child = document.nodes[Int(child + 1)].next }
            return (JSON(document: document, index: child).stringValue ?? "", JSON(document: document, index: child + 1))
        }
    }

    var stringValue: String? {
        guard let node else { return nil }
        return switch node.kind {
        case .string, .number: document.bytes.withUnsafeBufferPointer { Self.unescape($0, node) }
        case .true: "1"
        case .false: "0"
        default: nil
        }
    }

    var intValue: Int? {
        guard let node else { return nil }
        switch node.kind {
        case .true: return 1
        case .false: return 0
        case .number, .string:
            if !node.isEscaped,
                let value = document.bytes.withUnsafeBufferPointer({
                    Self.integer(UnsafeBufferPointer(rebasing: $0[node.start..<node.end]))
                })
            {
                return value
            }
            let text = stringValue ?? ""
            return Int(text) ?? Double(text).flatMap { Int(exactly: $0.rounded(.towardZero)) }
        default: return nil
        }
    }

    var doubleValue: Double? {
        guard let node, node.kind == .number || node.kind == .string else { return nil }
        return stringValue.flatMap(Double.init)
    }

    var boolValue: Bool? {
        guard let node else { return nil }
        return switch node.kind {
        case .true: true
        case .false: false
        case .number: intValue.map { $0 != 0 }
        case .string: ["1", "true", "yes"].contains(stringValue?.lowercased() ?? "")
        default: nil
        }
    }

    var isEmpty: Bool {
        guard let node else { return true }
        return switch node.kind {
        case .null: true
        case .string, .array, .object: node.length == 0
        default: false
        }
    }

    /// Plain decimal digits, the shape nearly every number Deezer sends has; nil sends the
    /// caller the long way.
    private static func integer(_ digits: UnsafeBufferPointer<UInt8>) -> Int? {
        let negative = digits.first == UInt8(ascii: "-")
        let body = UnsafeBufferPointer(rebasing: digits[(negative ? 1 : 0)...])
        guard !body.isEmpty, body.count <= 18 else { return nil }
        var value = 0
        for byte in body {
            let digit = byte &- UInt8(ascii: "0")
            guard digit < 10 else { return nil }
            value = value &* 10 &+ Int(digit)
        }
        return negative ? -value : value
    }

    /// Escapes only ever shrink, so the string is written straight into storage of the raw size.
    private static func unescape(_ bytes: UnsafeBufferPointer<UInt8>, _ node: Node) -> String {
        let raw = UnsafeBufferPointer(rebasing: bytes[node.start..<node.end])
        guard node.isEscaped else { return String(decoding: raw, as: UTF8.self) }
        return String(unsafeUninitializedCapacity: raw.count) { out in
            var (i, o) = (0, 0)
            func put(_ byte: UInt8) {
                out[o] = byte
                o += 1
            }
            while i < raw.count {
                let c = raw[i]
                i += 1
                guard c == backslash, i < raw.count else {
                    put(c)
                    continue
                }
                let escape = raw[i]
                i += 1
                switch escape {
                case UInt8(ascii: "b"): put(0x08)
                case UInt8(ascii: "f"): put(0x0C)
                case UInt8(ascii: "n"): put(0x0A)
                case UInt8(ascii: "r"): put(0x0D)
                case UInt8(ascii: "t"): put(0x09)
                case UInt8(ascii: "u"):
                    guard var scalar = hex4(raw, i) else {
                        put(escape)
                        continue
                    }
                    i += 4
                    if (0xD800..<0xDC00).contains(scalar), i + 6 <= raw.count, raw[i] == backslash,
                        raw[i + 1] == UInt8(ascii: "u"), let low = hex4(raw, i + 2), (0xDC00..<0xE000).contains(low)
                    {
                        scalar = 0x10000 + (scalar - 0xD800) << 10 + (low - 0xDC00)
                        i += 6
                    }
                    UTF8.encode(Unicode.Scalar(scalar) ?? "\u{FFFD}", into: put)
                default: put(escape)
                }
            }
            return o
        }
    }

    private static func hex4(_ raw: UnsafeBufferPointer<UInt8>, _ i: Int) -> UInt32? {
        guard i + 4 <= raw.count else { return nil }
        var value: UInt32 = 0
        for byte in raw[i..<i + 4] {
            let digit = byte &- UInt8(ascii: "0"), letter = (byte | 0x20) &- UInt8(ascii: "a")
            guard digit < 10 || letter < 6 else { return nil }
            value = value << 4 | UInt32(digit < 10 ? digit : letter + 10)
        }
        return value
    }
}
