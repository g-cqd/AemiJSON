/// Scans raw JSON bytes for container nesting depth (`{`, `[`) without parsing or allocating, so callers can reject
/// hostile deeply nested payloads before handing them to recursive consumers.
public enum JSONNesting {
    /// Updates the deepest observed container nesting watermark monotonically.
    ///
    /// @fc:proof realizes smt2:updateDeepestNesting
    /// @fc:spec requires: depth >= 0
    /// @fc:spec requires: deepest >= 0
    /// @fc:spec ensures: result >= depth
    /// @fc:spec ensures: result >= deepest
    static func updateDeepestNesting(depth: Int, deepest: Int) -> Int {
        depth > deepest ? depth : deepest
    }

    /// Checks whether `deepest` has exceeded the configured nesting `limit`.
    ///
    /// @fc:proof realizes smt2:isExceedingNestingLimit
    /// @fc:spec requires: deepest >= 0
    /// @fc:spec requires: limit >= 0
    /// @fc:spec ensures: implies(result, deepest > limit)
    /// @fc:spec ensures: implies(deepest <= limit, !result)
    static func isExceedingNestingLimit(deepest: Int, limit: Int) -> Bool {
        deepest > limit
    }

    /// Returns the deepest container nesting in `bytes` outside string literals, stopping once `limit` is exceeded.
    /// - Complexity: O(*n*) in the bytes scanned before stopping.
    public static func depth(of bytes: [UInt8], stoppingAbove limit: Int) -> Int {
        var depth = 0
        var deepest = 0
        var inString = false
        var escaped = false
        for byte in bytes {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
                case UInt8(ascii: "\""):
                    inString = true
                case UInt8(ascii: "{"), UInt8(ascii: "["):
                    depth += 1
                    deepest = updateDeepestNesting(depth: depth, deepest: deepest)
                    if isExceedingNestingLimit(deepest: deepest, limit: limit) { return deepest }
                case UInt8(ascii: "}"), UInt8(ascii: "]"):
                    depth -= 1
                default:
                    break
            }
        }
        return deepest
    }
}
