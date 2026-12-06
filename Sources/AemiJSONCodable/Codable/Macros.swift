/// Generates a high-throughput, monomorphic fast path for a `Codable` `struct` or `enum` so that
/// `AemiJSON.JSONDecoder` / `AemiJSON.JSONEncoder` decode/encode it without generic container overhead.
/// Supports `@CodingKey`, `@DecodableAlias`, `@CodableDefault`, `@CodableBy`, `@EncodableBy`, `@DecodableBy`,
/// and inline property defaults.
@attached(
    extension,
    conformances: AemiJSONFastDecodable,
    AemiJSONFastEncodable,
    names: named(__adjsonDecode(_:)),
    named(__adjsonEncode(into:))
)
public macro JSONCodable() = #externalMacro(module: "AemiJSONMacros", type: "JSONCodableMacro")

/// Decode-only variant of ``JSONCodable()``: generates only `AemiJSONFastDecodable`.
@attached(extension, conformances: AemiJSONFastDecodable, names: named(__adjsonDecode(_:)))
public macro JSONDecodable() = #externalMacro(module: "AemiJSONMacros", type: "JSONDecodableMacro")

/// Encode-only variant of ``JSONCodable()``: generates only `AemiJSONFastEncodable`.
@attached(extension, conformances: AemiJSONFastEncodable, names: named(__adjsonEncode(into:)))
public macro JSONEncodable() = #externalMacro(module: "AemiJSONMacros", type: "JSONEncodableMacro")

/// Overrides the serialized JSON key for a stored property or enum case on the fast path.
@attached(peer)
public macro CodingKey(_ name: String) = #externalMacro(module: "AemiJSONMacros", type: "CodingKeyMarkerMacro")

/// Supplies a default decoding value when a property's key is absent or `null`.
@attached(peer)
public macro CodableDefault<T>(_ value: T) = #externalMacro(module: "AemiJSONMacros", type: "CodableDefaultMarkerMacro")

/// Accepts one or more alternate JSON keys when decoding a property or enum case.
@attached(peer)
public macro DecodableAlias(_ names: String...) =
    #externalMacro(module: "AemiJSONMacros", type: "DecodableAliasMarkerMacro")

/// Applies a custom bidirectional `AemiJSONCodingStrategy` to a property on the fast path.
@attached(peer)
public macro CodableBy<S: AemiJSONCodingStrategy>(_ strategy: S) =
    #externalMacro(module: "AemiJSONMacros", type: "CodableByMarkerMacro")

/// Applies a custom `AemiJSONDecodingStrategy` to a property on the fast decode path.
@attached(peer)
public macro DecodableBy<S: AemiJSONDecodingStrategy>(_ strategy: S) =
    #externalMacro(module: "AemiJSONMacros", type: "DecodableByMarkerMacro")

/// Applies a custom `AemiJSONEncodingStrategy` to a property on the fast encode path.
@attached(peer)
public macro EncodableBy<S: AemiJSONEncodingStrategy>(_ strategy: S) =
    #externalMacro(module: "AemiJSONMacros", type: "EncodableByMarkerMacro")
