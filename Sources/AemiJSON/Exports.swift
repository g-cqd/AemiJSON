// The umbrella `AemiJSON` module layers Foundation interop, Codable (`AemiJSONCodable`),
// Schema (`AemiJSONSchema`), and the query/core engine (`AemiJSONCore`) into one flat API.
// Codable-only consumers that do not need JSONPath or JSON Schema can depend directly on
// `AemiJSONCodable` (which does not link `AemiRegex`).
@_exported public import AemiJSONCodable
@_exported public import AemiJSONCore
@_exported public import AemiJSONSchema
@_exported public import OrderedCollections
