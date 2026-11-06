import Foundation

/// A JSON tree to build and edit: request bodies and the settings file. Responses are read
/// through `JSON` instead.
public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

extension JSONValue: Encodable {
    init(_ json: JSON) {
        switch json.kind {
        case .null: self = .null
        case .false: self = .bool(false)
        case .true: self = .bool(true)
        case .number:
            let text = json.stringValue ?? ""
            self = Int(text).map(JSONValue.int) ?? Double(text).map(JSONValue.double) ?? .null
        case .string: self = .string(json.stringValue ?? "")
        case .array: self = .array(json.array.map(JSONValue.init))
        case .object: self = .object(Dictionary(json.members.map { ($0.key, JSONValue($0.value)) }) { $1 })
        }
    }

    init(parsing data: Data) throws {
        self.init(try JSON(parsing: data))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public var objectValue: [String: JSONValue] {
        if case .object(let dictionary) = self { return dictionary }
        return [:]
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension JSONValue {
    /// Overlays `other` on top of `self`, recursing into nested objects so a stored config
    /// that predates a new setting keeps every value it does know about. A scalar takes the
    /// type of the one it replaces where it converts cleanly, since deemix writes some
    /// numbers as strings.
    public func merging(_ other: JSONValue) -> JSONValue {
        switch (self, other) {
        case (.object(let base), .object(let overlay)):
            .object(base.merging(overlay.map { key, value in (key, base[key]?.merging(value) ?? value) }) { $1 })
        case (.int, .string(let text)): Int(text).map(JSONValue.int) ?? other
        case (.double, .string(let text)): Double(text).map(JSONValue.double) ?? other
        case (.double, .int(let number)): .double(Double(number))
        case (.bool, .string(let text)) where ["true", "false"].contains(text.lowercased()):
            .bool(text.lowercased() == "true")
        case (.string, .int(let number)): .string(String(number))
        default: other
        }
    }

    /// Each leaf of an object tree on its own, wrapped back in its path.
    var leaves: [JSONValue] {
        guard case .object(let fields) = self, !fields.isEmpty else { return [self] }
        return fields.flatMap { key, value in value.leaves.map { .object([key: $0]) } }
    }
}
