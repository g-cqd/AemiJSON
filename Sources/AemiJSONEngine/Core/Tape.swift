// The tape is a flat [UInt64] preorder flattening of the document. One slot per
// scalar/key/container — no per-node heap allocation. Containers store their
// element count + the tape index *after* their whole subtree, giving O(1) skip.
//
// Slot layout (64 bits):
//   bits 60..63  tag (JSONKind)
//   bits 32..59  aux  (28 bits)
//   bits  0..31  low  (32 bits)
//
// Scalars (string/number/literal):  aux = (length << 2) | flags,  low = byte offset
//   string flags bit0 = hasEscape
//   number flags bit0 = isInteger
// Containers (object/array):         aux = element count,          low = next index
//
// A single container holds at most 2^28-1 (`Slot.auxMask`) elements and the whole input is capped
// at 4 GiB; a document exceeding either is rejected as `JSONError.documentTooLarge`
// (see `TapeBuilder.closeContainer`).

public enum JSONKind: UInt8 {
    case null = 0
    case boolFalse = 1
    case boolTrue = 2
    case number = 3
    case string = 4
    case object = 5
    case array = 6
}

public enum Slot {
    public static let auxMask: UInt64 = 0x0FFF_FFFF
    public static let maxLength = 0x3FF_FFFF  // 2^26 - 1, fits length << 2 in 28 bits

    /// Packs a 64-bit scalar tape slot (`tag` in bits 60..63, `(length << 2) | flags` in bits 32..59, `offset` in bits 0..31).
    ///
    /// @fc:proof realizes smt2:packScalarSlot
    /// @fc:spec requires: tag <= 15
    /// @fc:spec requires: offset <= 4_294_967_295
    /// @fc:spec requires: length <= 67_108_863
    /// @fc:spec requires: flags <= 3
    /// @fc:spec ensures: (result >> 60) == tag
    /// @fc:spec ensures: (result & 0xFFFF_FFFF) == offset
    /// @fc:spec ensures: ((result >> 34) & 0x3FF_FFFF) == length
    /// @fc:spec ensures: ((result >> 32) & 3) == flags
    @inline(__always)
    static func packScalarSlot(_ tag: UInt64, offset: UInt64, length: UInt64, flags: UInt64) -> UInt64 {
        (tag << 60) | (((length & 0x3FF_FFFF) << 34) | ((flags & 3) << 32)) | (offset & 0xFFFF_FFFF)
    }

    /// Packs a 64-bit container tape slot (`tag` in bits 60..63, `count` in bits 32..59, `next` in bits 0..31).
    ///
    /// @fc:proof realizes smt2:packContainerSlot
    /// @fc:spec requires: tag <= 15
    /// @fc:spec requires: count <= 268_435_455
    /// @fc:spec requires: next <= 4_294_967_295
    /// @fc:spec ensures: (result >> 60) == tag
    /// @fc:spec ensures: (result & 0xFFFF_FFFF) == next
    /// @fc:spec ensures: ((result >> 32) & 0x0FFF_FFFF) == count
    @inline(__always)
    static func packContainerSlot(_ tag: UInt64, count: UInt64, next: UInt64) -> UInt64 {
        (tag << 60) | ((count & 0x0FFF_FFFF) << 32) | (next & 0xFFFF_FFFF)
    }

    @inline(__always)
    public static func scalar(_ tag: UInt8, offset: Int, length: Int, flags: UInt64) -> UInt64 {
        packScalarSlot(
            UInt64(tag),
            offset: UInt64(UInt32(truncatingIfNeeded: offset)),
            length: UInt64(UInt32(truncatingIfNeeded: length)),
            flags: flags
        )
    }

    @inline(__always)
    public static func container(_ tag: UInt8, count: Int, next: Int) -> UInt64 {
        packContainerSlot(
            UInt64(tag),
            count: UInt64(UInt32(truncatingIfNeeded: count)),
            next: UInt64(UInt32(truncatingIfNeeded: next))
        )
    }

    /// Extracts the 4-bit tag from bits `60...63` of a tape slot.
    ///
    /// @fc:proof realizes smt2:rawTag
    /// @fc:spec ensures: result <= 15
    @inline(__always) static func rawTag(_ s: UInt64) -> UInt64 { s >> 60 }

    /// Extracts the 32-bit unsigned low payload (`offset` or `next` index) from bits `0...31`.
    ///
    /// @fc:proof realizes smt2:rawLow
    /// @fc:spec ensures: result <= 4_294_967_295
    @inline(__always) static func rawLow(_ s: UInt64) -> UInt64 { s & 0xFFFF_FFFF }

    /// Extracts the 28-bit unsigned auxiliary payload from bits `32...59`.
    ///
    /// @fc:proof realizes smt2:rawAux
    /// @fc:spec ensures: result <= 268_435_455
    @inline(__always) static func rawAux(_ s: UInt64) -> UInt64 { (s >> 32) & 0x0FFF_FFFF }

    /// Extracts the 26-bit scalar byte length from `aux(s) >> 2`.
    ///
    /// @fc:proof realizes smt2:rawLength
    /// @fc:spec ensures: result <= 67_108_863
    @inline(__always) static func rawLength(_ s: UInt64) -> UInt64 { ((s >> 32) & 0x0FFF_FFFF) >> 2 }

    /// Extracts the 2-bit scalar flags field from `aux(s) & 0x3`.
    ///
    /// @fc:proof realizes smt2:rawFlags
    /// @fc:spec ensures: result <= 3
    @inline(__always) static func rawFlags(_ s: UInt64) -> UInt64 { ((s >> 32) & 0x0FFF_FFFF) & 3 }

    @inline(__always) public static func tag(_ s: UInt64) -> UInt8 { UInt8(rawTag(s)) }
    @inline(__always) public static func low(_ s: UInt64) -> Int { Int(rawLow(s)) }
    @inline(__always) public static func aux(_ s: UInt64) -> Int { Int(rawAux(s)) }
    @inline(__always) public static func length(_ s: UInt64) -> Int { Int(rawLength(s)) }
    @inline(__always) public static func flags(_ s: UInt64) -> Int { Int(rawFlags(s)) }
    @inline(__always) public static func count(_ s: UInt64) -> Int { aux(s) }

    /// Index of the slot immediately after the value at `node`, given that value's slot `s`:
    /// containers store their post-subtree index in `low` (O(1) skip); scalars/keys advance by one.
    /// The single definition of forward tape navigation, shared by `JSON` and `DecodeContext`.
    @inline(__always)
    public static func next(after node: Int, _ s: UInt64) -> Int {
        let t = tag(s)
        return (t == JSONKind.object.rawValue || t == JSONKind.array.rawValue) ? low(s) : node + 1
    }
}
