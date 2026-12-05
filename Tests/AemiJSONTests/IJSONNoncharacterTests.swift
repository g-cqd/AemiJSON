import AemiJSON
import AemiJSONCore
import Testing

@Suite
struct IJSONNoncharacterTests {
    /// All 66 Unicode noncharacters (Unicode Corrigendum #9 / RFC 7493 §2.1):
    /// U+FDD0...U+FDEF (32) and U+nFFFE / U+nFFFF for planes 0...16 (34).
    private static let allNoncharacters: [UInt32] = {
        var cps = Array(UInt32(0xFDD0) ... UInt32(0xFDEF))
        for plane in UInt32(0) ... UInt32(16) {
            cps.append((plane << 16) | 0xFFFE)
            cps.append((plane << 16) | 0xFFFF)
        }
        return cps
    }()

    /// Neighbors immediately adjacent to noncharacter ranges — must remain accepted under `.iJSON`.
    private static let adjacentValidScalars: [UInt32] = [
        0xFDCF, 0xFDF0, 0xFFFD, 0x1FFFD, 0x10FFFD
    ]

    private static func utf8Bytes(_ cp: UInt32) -> [UInt8] {
        guard let scalar = Unicode.Scalar(cp) else { preconditionFailure("invalid scalar \(cp)") }
        return Array(String(scalar).utf8)
    }

    private static func jsonEscape(_ cp: UInt32) -> String {
        if cp <= 0xFFFF {
            let hex = String(cp, radix: 16, uppercase: true)
            return "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
        }
        let v = cp - 0x10000
        let high = 0xD800 + (v >> 10)
        let low = 0xDC00 + (v & 0x3FF)
        let hHex = String(high, radix: 16, uppercase: true)
        let lHex = String(low, radix: 16, uppercase: true)
        return "\\u\(hHex)\\u\(lHex)"
    }

    @Test func `iJSON rejects all 66 noncharacters as raw UTF-8 in strings and object keys`() {
        #expect(Self.allNoncharacters.count == 66)
        for cp in Self.allNoncharacters {
            let payload: [UInt8] = [0x22] + Self.utf8Bytes(cp) + [0x22]  // "<cp>"
            #expect(throws: JSONError.self, "raw string U+\(String(cp, radix: 16, uppercase: true))") {
                _ = try AemiJSON.parse(payload, options: .iJSON)
            }
            let keyPayload: [UInt8] = [0x7B, 0x22] + Self.utf8Bytes(cp) + Array("\":1}".utf8)
            #expect(throws: JSONError.self, "raw key U+\(String(cp, radix: 16, uppercase: true))") {
                _ = try AemiJSON.parse(keyPayload, options: .iJSON)
            }
            // RFC 8259 `.strict` must still accept noncharacters (JSONTestSuite parity).
            #expect((try? AemiJSON.parse(payload, options: .strict)) != nil)
        }
    }

    @Test func `iJSON rejects all 66 noncharacters as unicode and surrogate-pair escapes`() {
        for cp in Self.allNoncharacters {
            let escaped = "\"\(Self.jsonEscape(cp))\""
            #expect(throws: JSONError.self, "escaped string U+\(String(cp, radix: 16, uppercase: true))") {
                _ = try AemiJSON.parse(escaped, options: .iJSON)
            }
            let escapedKey = "{\"\(Self.jsonEscape(cp))\":1}"
            #expect(throws: JSONError.self, "escaped key U+\(String(cp, radix: 16, uppercase: true))") {
                _ = try AemiJSON.parse(escapedKey, options: .iJSON)
            }
            // RFC 8259 `.strict` accepts escaped noncharacters.
            #expect((try? AemiJSON.parse(escaped, options: .strict)) != nil)
        }
    }

    @Test func `iJSON accepts valid scalars immediately adjacent to noncharacter ranges`() throws {
        for cp in Self.adjacentValidScalars {
            let raw: [UInt8] = [0x22] + Self.utf8Bytes(cp) + [0x22]
            _ = try AemiJSON.parse(raw, options: .iJSON)
            let escaped = "\"\(Self.jsonEscape(cp))\""
            _ = try AemiJSON.parse(escaped, options: .iJSON)
        }
    }

    @Test func `JSONEventReader and JSONEventStreamReader enforce rejectsNoncharacters identically`() throws {
        let samples: [[UInt8]] = [
            [0x22, 0xEF, 0xB7, 0x90, 0x22],  // raw U+FDD0
            [0x22, 0xEF, 0xBF, 0xBF, 0x22],  // raw U+FFFF
            [0x22, 0xF4, 0x8F, 0xBF, 0xBE, 0x22],  // raw U+10FFFE
            Array(#""\uFDEF""#.utf8),
            Array(#""\uDBFF\uDFFF""#.utf8)
        ]
        for bytes in samples {
            var pull = JSONEventReader(bytes, options: .iJSON)
            #expect(throws: JSONError.self) {
                while try pull.next() != nil {}
            }

            var stream = JSONEventStreamReader(options: .iJSON)
            #expect(throws: JSONError.self) {
                // Feed byte-by-byte to stress chunk boundary resumption.
                for byte in bytes { _ = try stream.feed([byte]) }
                _ = try stream.finish()
            }

            // `.strict` accepts the same inputs in both event readers.
            var strictPull = JSONEventReader(bytes, options: .strict)
            while try strictPull.next() != nil {}
        }
    }

    @Test func `rejectsNoncharacters can be toggled independently of .iJSON`() throws {
        let strictNoNonchar = JSONParseOptions(validation: .strict, rejectsNoncharacters: true)
        #expect(throws: JSONError.self) {
            _ = try AemiJSON.parse(#""\uFFFE""#, options: strictNoNonchar)
        }
        let relaxedIJSON = JSONParseOptions(
            validation: .strict,
            duplicateKeys: .throwError,
            restrictsNumbersToIEEE754: true,
            rejectsNoncharacters: false
        )
        #expect(try AemiJSON.parse(#""\uFFFE""#, options: relaxedIJSON).root.string == "\u{FFFE}")
    }
}
