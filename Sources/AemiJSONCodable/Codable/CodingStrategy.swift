#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

/// Per-property fast decoding strategy used with `@DecodableBy` / `@CodableBy`.
public protocol AemiJSONDecodingStrategy {
    associatedtype Value
    func decode(from cursor: _FastDecodeCursor) throws -> Value
}

/// Per-property fast encoding strategy used with `@EncodableBy` / `@CodableBy`.
public protocol AemiJSONEncodingStrategy {
    associatedtype Value
    func encode(_ value: Value, into writer: inout _JSONByteWriter) throws
}

/// Per-property bidirectional fast coding strategy used with `@CodableBy`.
public protocol AemiJSONCodingStrategy: AemiJSONEncodingStrategy, AemiJSONDecodingStrategy {}

/// Built-in strategy representing any `LosslessStringConvertible` value as a JSON string.
public struct LosslessStringCodingStrategy<Value: LosslessStringConvertible>: AemiJSONCodingStrategy {
    public init() {}

    public func decode(from cursor: _FastDecodeCursor) throws -> Value {
        let raw = try cursor.currentString()
        guard let value = Value(raw) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Cannot convert '\(raw)' to \(Value.self)")
            )
        }
        return value
    }

    public func encode(_ value: Value, into writer: inout _JSONByteWriter) throws {
        writer.string(value.description)
    }
}

extension AemiJSONDecodingStrategy {
    /// Decodes a `LosslessStringConvertible` value from a JSON string.
    public static func losslessStringConversion<T: LosslessStringConvertible>() -> LosslessStringCodingStrategy<T>
    where Self == LosslessStringCodingStrategy<T> {
        LosslessStringCodingStrategy<T>()
    }
}
