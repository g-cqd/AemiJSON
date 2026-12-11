import AemiJSONEngine
import Testing

@Suite("JSONLinesReader & AemiJSON.forEachJSONLine")
struct JSONLinesReaderTests {
    @Test("parses BOM, CRLF, blank lines, and no-trailing-newline records across chunk sizes 1..64")
    func parsesAcrossArbitraryChunkBoundaries() throws {
        let payload: [UInt8] =
            [0xEF, 0xBB, 0xBF]
            + Array("{\"id\":1}\r\n\r\n   \t  \n{\"id\":2,\"name\":\"caf\\u00e9\"}\n{\"id\":3}".utf8)

        for chunkSize in [1, 2, 3, 7, 19, 64] {
            var reader = JSONLinesReader()
            var seen: [(line: Int, id: Int?)] = []
            try payload.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < payload.count {
                    let len = min(chunkSize, payload.count - offset)
                    let span = unsafe RawSpan(_unsafeBytes: UnsafeRawBufferPointer(start: base + offset, count: len))
                    try reader.feed(span) { line, json in
                        seen.append((line, json["id"].int))
                    }
                    offset += len
                }
            }
            try reader.finish { line, json in
                seen.append((line, json["id"].int))
            }
            #expect(seen.count == 3, "chunkSize=\(chunkSize)")
            #expect(seen[0].line == 1 && seen[0].id == 1)
            #expect(seen[1].line == 4 && seen[1].id == 2)
            #expect(seen[2].line == 5 && seen[2].id == 3)
        }
    }

    @Test("strictly rejects multiple comma-separated values on one line and multi-line split objects")
    func enforcesOneValuePerLine() {
        let commaPair = Array("{\"ok\":1}\n{\"a\":1}, {\"b\":2}\n".utf8)
        do {
            try AemiJSON.forEachJSONLine(in: commaPair) { _, _ in }
            Issue.record("expected trailingData on line 2")
        } catch let err as JSONLineError {
            if case .syntax(let line, .trailingData) = err {
                #expect(line == 2)
            } else {
                Issue.record("unexpected JSONLineError: \(err)")
            }
        } catch {
            Issue.record("unexpected error: \(error)")
        }

        let splitObject = Array("{\"a\":\n1}\n".utf8)
        do {
            try AemiJSON.forEachJSONLine(in: splitObject) { _, _ in }
            Issue.record("expected unexpectedEndOfInput on line 1")
        } catch let err as JSONLineError {
            if case .syntax(let line, .unexpectedEndOfInput) = err {
                #expect(line == 1)
            } else {
                Issue.record("unexpected JSONLineError: \(err)")
            }
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("enforces maxLineBytes and maxTotalBytes without unbounded carry allocation")
    func enforcesBoundsOnHostileInput() {
        let longLine = Array((String(repeating: "a", count: 64) + "\n").utf8)
        do {
            try AemiJSON.forEachJSONLine(in: longLine, maxLineBytes: 32) { _, _ in }
            Issue.record("expected lineTooLong")
        } catch let err as JSONLineError {
            #expect(err == .lineTooLong(line: 1, limit: 32))
        } catch {
            Issue.record("unexpected error: \(error)")
        }

        let multi = Array("{\"a\":1}\n{\"b\":2}\n{\"c\":3}\n".utf8)
        do {
            try AemiJSON.forEachJSONLine(in: multi, maxTotalBytes: 12) { _, _ in }
            Issue.record("expected totalBytesExceeded")
        } catch let err as JSONLineError {
            #expect(err == .totalBytesExceeded(limit: 12))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test("supports non-strict options such as duplicate key rejection and zero-alloc forEachMemberUTF8")
    func supportsOptionsAndUTF8Members() throws {
        let dup = Array("{\"a\":1,\"a\":2}\n".utf8)
        var opts = JSONParseOptions.strict
        opts.duplicateKeys = .throwError
        #expect(throws: JSONLineError.self) {
            try AemiJSON.forEachJSONLine(in: dup, options: opts) { _, _ in }
        }

        let good = Array("{\"k\":42}\n{\"k\":99}\n".utf8)
        var values: [Int] = []
        try AemiJSON.forEachJSONLine(in: good) { _, json in
            json.forEachMemberUTF8 { key, val in
                if key.count == 1, key[0] == 0x6B, let v = val.int { values.append(v) }
            }
        }
        #expect(values == [42, 99])
    }
}
