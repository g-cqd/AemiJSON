public import OrderedCollections

/// UTF-8 bytes of one JSON object validated once so callers can splice them into outbound JSON/JSON-RPC payloads
/// without re-parsing or re-allocating trees.
public struct RawJSONObject: Sendable, Equatable {
    /// The bytes were not one valid JSON object.
    public struct Invalid: Error, Sendable, Equatable {
        public init() {}
    }

    /// The object's UTF-8 bytes, exactly as validated or encoded.
    public let bytes: [UInt8]

    /// `{}`.
    public static let empty = RawJSONObject(trusted: Array("{}".utf8))

    private init(trusted bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Wraps `bytes` already proven to form a single JSON object.
    public init(uncheckedValidObjectBytes bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Validates `bytes` as one JSON object.
    public init(validating bytes: [UInt8]) throws(Invalid) {
        guard (try? AemiJSON.parse(bytes))?.root.isObject == true else { throw Invalid() }
        self.bytes = bytes
    }

    /// Encodes an ordered JSON object map into validated UTF-8 bytes.
    public init(_ members: OrderedDictionary<String, JSONValue>) throws(Invalid) {
        guard let encoded = try? JSONValue.object(members).encodedBytes() else { throw Invalid() }
        self.bytes = encoded
    }

    /// Encodes a `JSONValue` that is an `.object` into validated UTF-8 bytes.
    public init(encoding value: JSONValue) throws(Invalid) {
        guard case .object = value, let encoded = try? value.encodedBytes() else { throw Invalid() }
        self.bytes = encoded
    }

    /// Parses this object's bytes as a `JSONValue`.
    public var jsonValue: JSONValue {
        guard let document = try? AemiJSON.parse(bytes) else { return .object([:]) }
        return JSONValue(document.root)
    }
}
