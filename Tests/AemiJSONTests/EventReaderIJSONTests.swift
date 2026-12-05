import AemiJSON
import AemiJSONCore
import Testing

@Suite
struct EventReaderIJSONTests {
    @Test func `JSONEventReader enforces iJSON IEEE-754 number bounds and duplicate key rejection`() throws {
        // Out-of-range integer (> 2^53 - 1) and overflowing float (1e400) rejected under .iJSON
        for bad in ["9007199254740992", "-9007199254740992", "1e400", "-1e400"] {
            var reader = JSONEventReader(Array(bad.utf8), options: .iJSON)
            #expect(throws: JSONError.self, "iJSON pull reader should reject \(bad)") {
                while try reader.next() != nil {}
            }
            // `.strict` accepts them
            var strict = JSONEventReader(Array(bad.utf8), options: .strict)
            while try strict.next() != nil {}
        }

        // Exact boundary integers ±(2^53 - 1) accepted under .iJSON
        for ok in ["9007199254740991", "-9007199254740991", "1e308", "0.5"] {
            var reader = JSONEventReader(Array(ok.utf8), options: .iJSON)
            while try reader.next() != nil {}
        }

        // Duplicate keys rejected (including escaped form matching raw key), nested objects tracked independently
        for dup in [#"{"a":1,"a":2}"#, #"{"a":1,"\u0061":2}"#, #"{"outer":{"x":1,"x":2}}"#] {
            var reader = JSONEventReader(Array(dup.utf8), options: .iJSON)
            #expect(throws: JSONError.self, "iJSON pull reader should reject \(dup)") {
                while try reader.next() != nil {}
            }
        }
        // Same key in sibling objects is valid
        var siblings = JSONEventReader(Array(#"[{"a":1},{"a":2}]"#.utf8), options: .iJSON)
        while try siblings.next() != nil {}
    }

    @Test func `JSONEventStreamReader enforces iJSON IEEE-754 number bounds and duplicate key rejection`() throws {
        for bad in ["9007199254740992", "1e400", #"{"a":1,"a":2}"#, #"{"a":1,"\u0061":2}"#] {
            var stream = JSONEventStreamReader(options: .iJSON)
            #expect(throws: JSONError.self, "iJSON stream reader should reject \(bad)") {
                for byte in bad.utf8 { _ = try stream.feed([byte]) }
                _ = try stream.finish()
            }
        }
        var okStream = JSONEventStreamReader(options: .iJSON)
        for byte in #"{"x":9007199254740991,"y":[{"x":1},{"x":2}]}"#.utf8 {
            _ = try okStream.feed([byte])
        }
        _ = try okStream.finish()
    }
}
