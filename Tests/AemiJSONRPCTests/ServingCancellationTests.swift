import AemiJSONCore
import AemiJSONRPC
import Synchronization
import Testing

/// What a serving connection wrote, as one message a line.
private final class Lines: JSONRPCSink {
    private let bytes = Mutex<[UInt8]>([])

    func write(_ bytes: [UInt8]) async throws { self.bytes.withLock { $0 += bytes } }

    var responses: [(id: JSONRPCID?, outcome: Result<JSON, JSONRPCError>)] {
        var framing = LineFraming()
        return framing.append(bytes.withLock { $0 })
            .compactMap { line in
                guard case .message(let body) = line,
                    case .response(let id, let outcome)? = try? JSONRPCMessage(parsing: body)
                else { return nil }
                return (id, outcome)
            }
    }
}

private func stream(_ lines: [String]) -> AsyncThrowingStream<[UInt8], any Error> {
    let (stream, feed) = AsyncThrowingStream<[UInt8], any Error>.makeStream()
    feed.yield(lines.flatMap { Array($0.utf8) + [UInt8(ascii: "\n")] })
    feed.finish()
    return stream
}

/// Work that runs until it is cancelled, then says so.
private let untilCancelled: JSONRPCConnection.RequestWork = {
    try? await Task.sleep(for: .seconds(60))
    return Task.isCancelled ? .success("stopped") : .success("ran out")
}

/// A serving connection given a cancellation with an id member cancels the work on the request the peer names, and answers it as
/// the protocol asks: LSP with `RequestCancelled`, MCP not at all.
@Suite(.timeLimit(.minutes(1))) struct JSONRPCServingCancellationTests {
    @Test func `LSP: the cancelled request is answered with RequestCancelled, the others with their results`() async {
        let written = Lines()
        let connection = JSONRPCConnection(serving: written, framing: .lines, cancellation: .languageServer) {
            request in
            if request.method == "slow" { return untilCancelled }
            return { @Sendable in .success("quick") }
        }
        let started = ContinuousClock.now
        await connection.run(
            reading: stream([
                #"{"jsonrpc":"2.0","id":1,"method":"slow"}"#,
                #"{"jsonrpc":"2.0","id":"two","method":"quick"}"#,
                #"{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":1}}"#
            ])
        )
        // lint:allow verifies cancellation interrupts 60s sleep early
        #expect(ContinuousClock.now - started < .seconds(30))
        let responses = written.responses
        #expect(responses.count == 2)
        let cancelled = responses.first { $0.id == .number(1) }
        guard case .failure(let error)? = cancelled?.outcome else {
            Issue.record("request 1 was not answered with an error")
            return
        }
        #expect(error.code == JSONRPCError.requestCancelled)
        #expect(responses.contains { $0.id == .string("two") && (try? $0.outcome.get().string) == "quick" })
    }

    @Test func `MCP: the cancelled request is not answered`() async {
        let written = Lines()
        let connection = JSONRPCConnection(serving: written, framing: .lines, cancellation: .modelContextProtocol) {
            _ in
            untilCancelled
        }
        await connection.run(
            reading: stream([
                #"{"jsonrpc":"2.0","id":7,"method":"tools/call"}"#,
                #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7,"reason":"gone"}}"#
            ])
        )
        #expect(written.responses.isEmpty)
    }

    @Test
    func
        `a cancellation of a request answered or never asked changes nothing, and is not a notification for the handler`()
        async
    {
        let written = Lines()
        let notified = Mutex<[String]>([])
        let connection = JSONRPCConnection(
            serving: written,
            framing: .lines,
            cancellation: .languageServer,
            admit: { _ in { .success(true) } },
            onNotification: { notification in notified.withLock { $0.append(notification.method) } }
        )
        await connection.run(
            reading: stream([
                #"{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":99}}"#,
                #"{"jsonrpc":"2.0","id":1,"method":"a"}"#,
                #"{"jsonrpc":"2.0","method":"other"}"#
            ])
        )
        #expect(written.responses.count == 1)
        #expect((try? written.responses.first?.outcome.get().bool) == true)
        #expect(notified.withLock { $0 } == ["other"])
    }

    @Test func `without an id member, a cancellation goes to the handler as before`() async {
        let notified = Mutex<[String]>([])
        let connection = JSONRPCConnection(
            serving: Lines(),
            framing: .lines,
            cancellation: JSONRPCCancellation(method: "$/cancelRequest") { ["id": $0.jsonValue] },
            admit: { _ in { .success(true) } },
            onNotification: { notification in notified.withLock { $0.append(notification.method) } }
        )
        await connection.run(reading: stream([#"{"jsonrpc":"2.0","method":"$/cancelRequest","params":{"id":1}}"#]))
        #expect(notified.withLock { $0 } == ["$/cancelRequest"])
    }
}
