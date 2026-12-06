import Foundation
import Testing

@testable import AemiJSON
@testable import AemiJSONCodable

// MARK: - Marker macros: @CodingKey, @DecodableAlias, @CodableDefault, @CodableBy

private struct StringifiedInt64Strategy: AemiJSONCodingStrategy {
    typealias Value = Int64

    func decode(from cursor: _FastDecodeCursor) throws -> Int64 {
        let text = try cursor.currentString()
        guard let parsed = Int64(text) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: "Invalid Int64 string: \(text)")
            )
        }
        return parsed
    }

    func encode(_ value: Int64, into writer: inout _JSONByteWriter) throws {
        writer.string(String(value))
    }
}

private struct UppercaseStringStrategy: AemiJSONCodingStrategy {
    typealias Value = String

    func decode(from cursor: _FastDecodeCursor) throws -> String {
        try cursor.currentString().uppercased()
    }

    func encode(_ value: String, into writer: inout _JSONByteWriter) throws {
        writer.string(value.uppercased())
    }
}

@JSONCodable
private struct AnnotatedPost: Codable, Equatable {
    let id: Int
    @CodingKey("date_published")
    @DecodableAlias("publishedAt", "published_at")
    let publishDate: String
    @CodableDefault(0)
    let likes: Int
    var draft: Bool = false
    @CodableBy(StringifiedInt64Strategy())
    let authorId: Int64
    @CodableBy(UppercaseStringStrategy())
    let tag: String?
}

@JSONCodable
private enum JobStatus: Codable, Equatable {
    case pending
    @CodingKey("in_progress")
    @DecodableAlias("running")
    case active(percent: Int, note: String?)
    case finished(Int)
    case failed(code: Int, message: String)
}

@JSONCodable
private struct OuterContainer: Codable, Equatable {
    @JSONCodable
    struct SiblingLeaf: Codable, Equatable {
        let code: Int
        let label: String
    }

    @JSONCodable
    struct SiblingBranch: Codable, Equatable {
        let leaf: SiblingLeaf
        let leaves: [SiblingLeaf]
    }

    let branch: SiblingBranch
}

@Suite("AemiJSON enhanced macros and RawSpan API")
struct MacroFeaturesAndSpanTests {
    @Test func `CodingKey, DecodableAlias, CodableDefault, inline default, and CodableBy work on fast path`() throws {
        let postType: Any.Type = AnnotatedPost.self
        #expect(postType as? any AemiJSONFastDecodable.Type != nil)
        #expect(postType as? any AemiJSONFastEncodable.Type != nil)

        // Primary keys in declaration order (exercises expected-order fast path)
        let canonical =
            #"{"id":42,"date_published":"2026-12-06","likes":9,"draft":true,"authorId":"9007199254740993","tag":"swift"}"#
        let decoded = try AemiJSON.JSONDecoder().decode(AnnotatedPost.self, from: Array(canonical.utf8))
        #expect(
            decoded
                == AnnotatedPost(
                    id: 42,
                    publishDate: "2026-12-06",
                    likes: 9,
                    draft: true,
                    authorId: 9_007_199_254_740_993,
                    tag: "SWIFT"
                )
        )

        let encoded = try AemiJSON.JSONEncoder().encodeToBytes(decoded)
        #expect(
            String(decoding: encoded, as: UTF8.self)
                == #"{"id":42,"date_published":"2026-12-06","likes":9,"draft":true,"authorId":"9007199254740993","tag":"SWIFT"}"#
        )

        // Alternate alias + out-of-order keys + omitted defaults + unknown extra key
        let aliased = #"{"unknown_ignored":[1,{"x":true}],"authorId":"7","publishedAt":"2026-01-01","id":1}"#
        let fromAlias = try AemiJSON.JSONDecoder().decode(AnnotatedPost.self, from: Array(aliased.utf8))
        #expect(
            fromAlias
                == AnnotatedPost(
                    id: 1,
                    publishDate: "2026-01-01",
                    likes: 0,
                    draft: false,
                    authorId: 7,
                    tag: nil
                )
        )

        // Second alias + duplicate key last-value-wins
        let dup = #"{"id":1,"published_at":"old","date_published":"new","authorId":"5","id":2}"#
        let fromDup = try AemiJSON.JSONDecoder().decode(AnnotatedPost.self, from: Array(dup.utf8))
        #expect(fromDup.id == 2)
        #expect(fromDup.publishDate == "new")
        #expect(fromDup.authorId == 5)
    }

    @Test
    func `JSONCodable supports enums with unit cases, labeled and unlabeled associated values, keys, and aliases`()
        throws
    {
        let cases: [(JobStatus, String)] = [
            (.pending, #"{"pending":{}}"#),
            (.active(percent: 50, note: "halfway"), #"{"in_progress":{"percent":50,"note":"halfway"}}"#),
            (.active(percent: 10, note: nil), #"{"in_progress":{"percent":10}}"#),
            (.finished(200), #"{"finished":{"_0":200}}"#),
            (.failed(code: 500, message: "boom"), #"{"failed":{"code":500,"message":"boom"}}"#)
        ]
        let encoder = AemiJSON.JSONEncoder()
        let decoder = AemiJSON.JSONDecoder()
        for (value, expectedJSON) in cases {
            let encoded = try encoder.encodeToBytes(value)
            #expect(String(decoding: encoded, as: UTF8.self) == expectedJSON)
            let roundTripped = try decoder.decode(JobStatus.self, from: encoded)
            #expect(roundTripped == value)
        }
        // Alias on enum case
        let fromAlias = try decoder.decode(
            JobStatus.self,
            from: Array(#"{"running":{"percent":75}}"#.utf8)
        )
        #expect(fromAlias == .active(percent: 75, note: nil))

        // Unknown case fails cleanly with DecodingError.dataCorrupted
        #expect(throws: DecodingError.self) {
            _ = try decoder.decode(JobStatus.self, from: Array(#"{"mystery":{}}"#.utf8))
        }
    }

    @Test func `JSONCodable resolves nested sibling struct types cleanly`() throws {
        let value = OuterContainer(
            branch: .init(
                leaf: .init(code: 1, label: "a"),
                leaves: [.init(code: 2, label: "b"), .init(code: 3, label: "c")]
            )
        )
        let bytes = try AemiJSON.JSONEncoder().encodeToBytes(value)
        let decoded = try AemiJSON.JSONDecoder().decode(OuterContainer.self, from: bytes)
        #expect(decoded == value)
    }

    @Test func `RawSpan zero-copy encode and decode round-trip without Foundation Data`() throws {
        let value = OuterContainer(
            branch: .init(
                leaf: .init(code: 9, label: "span"),
                leaves: [.init(code: 10, label: "zero-copy")]
            )
        )
        let encoder = AemiJSON.JSONEncoder()
        let decoder = AemiJSON.JSONDecoder()
        let decoded = try encoder.encode(value) { (span: RawSpan) throws -> OuterContainer in
            #expect(span.byteCount > 0)
            return try decoder.decode(OuterContainer.self, from: span)
        }
        #expect(decoded == value)
    }

    @Test func `RawSpan withParsed rejects malformed and empty input with typed JSONError`() {
        let empty: [UInt8] = []
        _ = empty.withUnsafeBytes { raw in
            #expect(throws: JSONError.self) {
                try AemiJSON.withParsed(RawSpan(_unsafeBytes: raw)) { doc in doc.root.kind }
            }
        }
        let bad = Array("{bad".utf8)
        _ = bad.withUnsafeBytes { raw in
            #expect(throws: JSONError.self) {
                try AemiJSON.withParsed(RawSpan(_unsafeBytes: raw)) { doc in doc.root.kind }
            }
        }
    }
}
