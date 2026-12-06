import AemiKernel

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

extension AemiJSON.JSONDecoder {
    /// Decodes a value directly from a borrowed `RawSpan` without copying input bytes or requiring `Data`.
    public func decode<T: Decodable>(_ type: T.Type, from span: RawSpan) throws -> T {
        try AemiJSON.withParsed(span, options: options) { doc in
            try decode(type, from: doc)
        }
    }
}

extension AemiJSON.JSONEncoder {
    /// Encodes `value` and hands the resulting UTF-8 JSON bytes to `body` as a zero-copy `RawSpan`.
    /// On the fast `@JSONCodable` / `@JSONEncodable` path this avoids any `[UInt8]` or `Data` copy.
    public func encode<T: Encodable, R>(_ value: T, into body: (RawSpan) throws -> R) throws -> R {
        if let fast = fastEncodableIfEligible(value) {
            var writer = _JSONByteWriter(capacity: 1024, options: options, maxDepth: maxEncodingDepth)
            try fast.__adjsonEncode(into: &writer)
            return try writer.sink.withRawSpan(body)
        }
        let bytes = try encodeToBytes(value)
        defer { EncoderBufferPool.recycle(bytes) }
        return try bytes.withUnsafeBytes { raw in
            try body(RawSpan(_unsafeBytes: raw))
        }
    }

    internal func fastEncodableIfEligible<T: Encodable>(_ value: T) -> (any AemiJSONFastEncodable)? {
        guard options.nilStrategy == .omit,
            options.keyOrder != .sorted,
            !(options.prettyPrinted || prettyPrinted),
            case .useDefaultKeys = keyEncodingStrategy
        else { return nil }
        return value as? any AemiJSONFastEncodable
    }
}
