import AemiJSONCodable
public import AemiJSONCore

#if canImport(FoundationEssentials)
    public import FoundationEssentials
#else
    public import Foundation
#endif

extension JSONPatch {
    /// Parse an RFC 6902 patch document from UTF-8 `Data`.
    public init(_ data: Data) throws { try self.init(AemiJSON.parse(data).root) }

    /// Apply this patch to a target encoded as UTF-8 `Data`, returning the patched document as `Data`.
    public func apply(toData data: Data) throws -> Data {
        try apply(to: JSONValue(parsing: data)).encoded()
    }
}

extension JSONMergePatch {
    /// Apply an RFC 7396 merge patch (`Data`) to a target (`Data`), returning the merged document.
    public static func apply(_ patchData: Data, toData targetData: Data) throws -> Data {
        try apply(JSONValue(parsing: patchData), to: JSONValue(parsing: targetData)).encoded()
    }
}
