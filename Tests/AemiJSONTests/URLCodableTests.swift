import AemiJSON
import Foundation
import Testing

@Suite("URL Codable Foundation parity")
struct URLCodableTests {
    struct Envelope: Codable, Equatable {
        let link: URL
        let optional: URL?
        let list: [URL]
    }

    @Test func urlEncodesAndDecodesAsJSONString() throws {
        let sample = Envelope(
            link: URL(string: "https://example.com/a/b?x=1")!,
            optional: URL(string: "https://github.com/g-cqd/AemiJSON")!,
            list: [URL(string: "https://a.example/")!, URL(string: "https://b.example/path")!]
        )
        let bytes = try AemiJSON.JSONEncoder().encodeToBytes(sample)
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(text.contains(#""https://example.com/a/b?x=1""#))

        let decoded = try AemiJSON.JSONDecoder().decode(Envelope.self, from: bytes)
        #expect(decoded == sample)

        // Also via JSONValueDecoder
        let value = try JSONValue(parsing: Data(bytes))
        let fromValue = try AemiJSON.JSONDecoder().decode(Envelope.self, from: value)
        #expect(fromValue == sample)
    }
}
