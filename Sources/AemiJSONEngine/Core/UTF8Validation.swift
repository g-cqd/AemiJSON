import AemiKernel

// RFC 3629 UTF-8 well-formedness, delegating to ``AemiKernel/UTF8Validation`` (the single
// implementation). This thin wrapper keeps the scanner/tokenizer hot path's throwing API:
// a malformed sequence maps to `JSONError.invalidUTF8(at:)`.
enum JSONUTF8 {
    /// The expected byte length (2–4) of a multi-byte sequence from its lead byte, or `nil` for an
    /// invalid lead. Lets a resumable scanner decide how many bytes it must wait for.
    @inline(__always)
    static func leadLength(_ b: UInt8) -> Int? { UTF8Validation.leadLength(b) }

    /// Validate the multi-byte UTF-8 sequence starting at `j` (where `p[j] >= 0x80`), returning its
    /// length in bytes. Throws `JSONError.invalidUTF8` if malformed.
    @inline(__always)
    static func sequenceLength(_ p: UnsafePointer<UInt8>, _ j: Int, _ n: Int) throws(JSONError) -> Int {
        guard let length = unsafe UTF8Validation.sequenceLength(p, j, n) else { throw JSONError.invalidUTF8(at: j) }
        return length
    }

    /// Returns `true` when `scalar` is one of the 66 Unicode noncharacters (Unicode Corrigendum #9 /
    /// RFC 7493 §2.1): `U+FDD0...U+FDEF` or `U+nFFFE`/`U+nFFFF` for planes `0...16`.
    @inline(__always)
    static func isNoncharacter(_ scalar: UInt32) -> Bool {
        (scalar >= 0xFDD0 && scalar <= 0xFDEF) || (scalar & 0xFFFE) == 0xFFFE
    }

    /// Returns `true` when the already-validated multi-byte UTF-8 sequence `p[j ..< j + length]`
    /// encodes one of the 66 Unicode noncharacters (zero scalar decoding on non-matching leads).
    @inline(__always)
    static func isNoncharacterUTF8(_ p: UnsafePointer<UInt8>, _ j: Int, length: Int) -> Bool {
        if length == 3 {
            // U+FDD0...U+FDEF -> EF B7 90..AF; U+FFFE/U+FFFF -> EF BF BE..BF
            guard unsafe p[j] == 0xEF else { return false }
            let b1 = unsafe p[j &+ 1]
            let b2 = unsafe p[j &+ 2]
            return (b1 == 0xB7 && b2 >= 0x90 && b2 <= 0xAF) || (b1 == 0xBF && b2 >= 0xBE)
        }
        if length == 4 {
            // Planes 1...16: U+nFFFE -> .. 8F/9F/AF/BF BF BE; U+nFFFF -> .. BF BF.
            // Specifically bits 0..15 == 0xFFFE/0xFFFF means (b1 & 0x0F) == 0x0F && b2 == 0xBF && b3 >= 0xBE.
            return unsafe (p[j &+ 1] & 0x0F) == 0x0F && p[j &+ 2] == 0xBF && p[j &+ 3] >= 0xBE
        }
        return false
    }
}

extension JSONUTF8 {
    /// Combines a validated UTF-16 surrogate pair (`0xD800...0xDBFF`, `0xDC00...0xDFFF`) into its Unicode scalar.
    @inline(__always)
    static func surrogatePairScalar(high: UInt16, low: UInt16) -> UInt32 {
        0x10000 &+ ((UInt32(high) &- 0xD800) << 10) &+ (UInt32(low) &- 0xDC00)
    }
}
