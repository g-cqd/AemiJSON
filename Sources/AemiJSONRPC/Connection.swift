public import AemiJSONEngine
internal import AemiRuntime
internal import Synchronization

/// Where a connection writes its messages: a child process's standard input, a socket, a test's buffer.
public protocol JSONRPCSink: Sendable {
    /// Writes `bytes`, one framed message, whole: concurrent calls must not interleave.
    func write(_ bytes: [UInt8]) async throws
}

/// The notification a protocol cancels a request with, both ways: what a connection tells the peer about a request it stops waiting
/// for, at its deadline or when its caller is cancelled; and, for a connection that serves, which of the peer's requests the peer
/// cancels, whose work is then cancelled, and what it is answered.
public struct JSONRPCCancellation: Sendable {
    public let method: String
    public let params: @Sendable (JSONRPCID) -> JSONValue
    /// The member of the notification's params that names the request the peer cancels.
    public let idMember: String?
    /// The answer to a request the peer cancelled, its work's result dropped: LSP's `RequestCancelled`. Nil for a protocol whose
    /// cancelled requests are not answered (MCP).
    public let answer: JSONRPCError?

    public init(
        method: String,
        idMember: String? = nil,
        answer: JSONRPCError? = nil,
        params: @escaping @Sendable (JSONRPCID) -> JSONValue
    ) {
        self.method = method
        self.idMember = idMember
        self.answer = answer
        self.params = params
    }

    /// LSP: `$/cancelRequest` with `{"id": …}`; a cancelled request is answered with `RequestCancelled` (-32800).
    public static let languageServer = JSONRPCCancellation(
        method: "$/cancelRequest",
        idMember: "id",
        answer: JSONRPCError(code: JSONRPCError.requestCancelled, message: "the request was cancelled")
    ) { ["id": $0.jsonValue] }
    /// MCP: `notifications/cancelled` with `{"requestId": …}`; a cancelled request is not answered.
    public static let modelContextProtocol = JSONRPCCancellation(
        method: "notifications/cancelled",
        idMember: "requestId"
    ) {
        ["requestId": $0.jsonValue, "reason": "the client stopped waiting"]
    }

    /// The request a notification from the peer cancels, when it is this cancellation.
    func cancelled(by notification: JSONRPCNotification) -> JSONRPCID? {
        guard let idMember, notification.method == method, let params = notification.params else { return nil }
        return JSONRPCID(params[idMember])
    }
}

/// Why a request gave no result.
public enum JSONRPCConnectionError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The peer answered with an error.
    case response(JSONRPCError)
    /// No answer within the deadline.
    case timedOut(method: String, after: Duration)
    /// The peer's output ended or broke before the answer.
    case closed(reason: String)

    public var description: String {
        switch self {
            case .response(let error): "the peer answered with \(error)"
            case .timedOut(let method, let after): "the peer did not answer \(method) within \(after)"
            case .closed(let reason): "the connection closed: \(reason)"
        }
    }
}

/// JSON-RPC 2.0 over a byte stream: requests matched to their responses by id, any number in flight.
///
/// Transport-agnostic: messages go out through a ``JSONRPCSink`` and the peer's bytes come in through ``run(reading:)``. Every request
/// has a deadline. A request given up on, at its deadline or because its caller was cancelled, is forgotten, its late answer is dropped,
/// and the peer is told when a ``JSONRPCCancellation`` is set. Requests from the peer are answered by `onRequest`, each in its own child
/// task so the reader never waits on one, or with a null result when there is no handler, so the peer never waits on this side.
/// Notifications go to `onNotification` in order, on the reader: the handler must not wait on a response from this connection.
///
/// A connection that serves (``init(serving:framing:cancellation:admit:onNotification:)``) keeps the order its requests arrive in:
/// each is admitted on the reader, before the next message is read, and only the work its admission returns runs in a child task.
/// It also answers what it cannot read, as JSON-RPC asks of a server: a body that is not a message, and a line too long to read,
/// each get their error, with the id when one could be read.
public final class JSONRPCConnection: Sendable {
    public typealias RequestHandler = @Sendable (JSONRPCRequest) async -> Result<JSONValue, JSONRPCError>
    public typealias NotificationHandler = @Sendable (JSONRPCNotification) async -> Void
    /// The work that answers one request, run in a child task of the reader.
    public typealias RequestWork = @Sendable () async -> Result<JSONValue, JSONRPCError>
    /// Admits a request: called on the reader, in the order requests arrive, and returns the work that answers it. What it changes
    /// is seen by the admission of the next request and by the notifications after it, so a server whose requests depend on one
    /// another (nothing before `initialize`; a cancellation after the request it cancels) decides here and works in what it returns.
    /// Like a notification's handler, it must not wait on a response from this connection.
    public typealias RequestAdmission = @Sendable (JSONRPCRequest) async -> RequestWork

    private enum Slot {
        /// Sent; nobody waits yet.
        case pending
        case waiting(CheckedContinuation<JSON, any Error>)
        case answered(Result<JSON, JSONRPCConnectionError>)
    }

    /// A request of the peer's being worked on: its work, and whether the peer cancelled it.
    private struct Running {
        var work: Task<Result<JSONValue, JSONRPCError>, Never>
        var cancelled = false
    }

    private struct State {
        var nextID: Int64 = 1
        var slots: [Int64: Slot] = [:]
        /// The peer's requests being worked on, by id, in a connection that serves with a cancellation.
        var running: [JSONRPCID: Running] = [:]
        /// Set once the peer's output ends: every later request fails at once.
        var closed: JSONRPCConnectionError?
        var closeWaiters: [Int: CheckedContinuation<Void, Never>] = [:]
        var nextWaiter = 0
    }

    private let sink: any JSONRPCSink
    private let framing: JSONRPCFraming
    private let cancellation: JSONRPCCancellation?
    private let onRequest: RequestHandler?
    /// Set for a connection that serves: requests are admitted in order, and what cannot be read is answered.
    private let admit: RequestAdmission?
    private let onNotification: NotificationHandler?
    /// All of the connection's mutable state: every other stored property is a `let`. ThreadSanitizer does not model
    /// `Mutex` on Linux and reports accesses inside it as races, so CI suppresses this type there
    /// (`.ci/action.json`, `swift.linuxRaceSuppressions`); a new `var` here would need that entry revisited.
    private let state = Mutex(State())
    /// The clock a request's timeout runs on.
    private let clock: any Clock<Duration>

    public init(
        sink: any JSONRPCSink,
        framing: JSONRPCFraming,
        cancellation: JSONRPCCancellation? = nil,
        onRequest: RequestHandler? = nil,
        onNotification: NotificationHandler? = nil,
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.clock = clock
        self.sink = sink
        self.framing = framing
        self.cancellation = cancellation
        self.onRequest = onRequest
        admit = nil
        self.onNotification = onNotification
    }

    /// A connection in the server's role, writing to `sink`: each request from the peer is admitted by `admit` in the order it
    /// arrived, and a body that is not a message is answered with its error.
    public init(
        serving sink: any JSONRPCSink,
        framing: JSONRPCFraming,
        cancellation: JSONRPCCancellation? = nil,
        admit: @escaping RequestAdmission,
        onNotification: NotificationHandler? = nil,
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.clock = clock
        self.sink = sink
        self.framing = framing
        self.cancellation = cancellation
        onRequest = nil
        self.admit = admit
        self.onNotification = onNotification
    }

    // MARK: Sending

    /// Sends `method` with `params` and returns the response's `result`.
    ///
    /// - Throws: ``JSONRPCConnectionError`` for an error response, a closed connection or the deadline; the sink's error;
    ///   `CancellationError` when the caller is cancelled; an encoding error when `params` holds a number JSON cannot spell.
    public func request(_ method: String, _ params: JSONValue? = nil, timeout: Duration = .seconds(120)) async throws
        -> JSON
    {
        let id = try state.withLock { state throws(JSONRPCConnectionError) -> Int64 in
            if let closed = state.closed { throw closed }
            let id = state.nextID
            state.nextID += 1
            state.slots[id] = .pending
            return id
        }
        do {
            try await sink.write(framing.frame(JSONRPC.request(id: .number(id), method: method, params: params)))
            do {
                return try await withTimeLimit(timeout, clock: clock) { try await self.answer(id) }
            } catch is TimeLimitExceeded {
                throw JSONRPCConnectionError.timedOut(method: method, after: timeout)
            }
        } catch {
            abandon(id)
            if error is CancellationError || Self.isTimeout(error) {
                await tellPeer(abandoned: id)
            }
            throw error
        }
    }

    /// Sends a notification: no id, no answer.
    public func notify(_ method: String, _ params: JSONValue? = nil) async throws {
        try await sink.write(framing.frame(JSONRPC.notification(method: method, params: params)))
    }

    private static func isTimeout(_ error: any Error) -> Bool {
        if case .timedOut = error as? JSONRPCConnectionError { return true }
        return false
    }

    /// Tells the peer that request `id` is no longer awaited, when the connection knows how and is still open.
    private func tellPeer(abandoned id: Int64) async {
        guard let cancellation, state.withLock({ $0.closed == nil }) else { return }
        let params = cancellation.params(.number(id))
        guard let body = try? JSONRPC.notification(method: cancellation.method, params: params) else { return }
        try? await sink.write(framing.frame(body))
    }

    /// Waits for the answer to `id`, or for cancellation.
    private func answer(_ id: Int64) async throws -> JSON {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSON, any Error>) in
                enum Next {
                    case wait
                    case deliver(Result<JSON, JSONRPCConnectionError>)
                    case abandoned
                }
                let next = state.withLock { state -> Next in
                    switch state.slots[id] {
                        case .pending:
                            state.slots[id] = .waiting(continuation)
                            return .wait
                        case .answered(let result):
                            state.slots[id] = nil
                            return .deliver(result)
                        case .waiting, nil:
                            return .abandoned
                    }
                }
                switch next {
                    case .wait: break
                    case .deliver(let result): continuation.resume(with: result)
                    case .abandoned: continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            abandon(id)
        }
    }

    /// Forgets `id`; a waiter is resumed with `CancellationError`.
    private func abandon(_ id: Int64) {
        let waiter = state.withLock { state -> CheckedContinuation<JSON, any Error>? in
            defer { state.slots[id] = nil }
            if case .waiting(let continuation) = state.slots[id] { return continuation }
            return nil
        }
        waiter?.resume(throwing: CancellationError())
    }

    // MARK: Receiving

    /// Reads the peer's output until it ends, delivering each message, then waits for the peer's requests in progress to be answered.
    ///
    /// When the output ends or is not framed, every request in flight fails with ``JSONRPCConnectionError/closed(reason:)``, and so does
    /// every later one. A body that is not a message, and a line too long to read, are dropped.
    public func run(reading chunks: some AsyncSequence<[UInt8], any Error>) async {
        await withTaskGroup(of: Void.self) { group in
            var reason = "the peer's output ended"
            do {
                switch framing {
                    case .contentLength:
                        var decoder = ContentLengthFraming()
                        for try await chunk in chunks {
                            for body in try decoder.append(chunk) { await receive(body, &group) }
                        }
                    case .lines:
                        var decoder = LineFraming()
                        for try await chunk in chunks {
                            for line in decoder.append(chunk) {
                                switch line {
                                    case .message(let body): await receive(body, &group)
                                    case .tooLong: await refuse(.lineTooLong(decoder.maximumLineLength))
                                }
                            }
                        }
                }
            } catch {
                reason = String(describing: error)
            }
            close(reason: reason)
        }
    }

    /// Delivers one message.
    private func receive(_ body: [UInt8], _ group: inout TaskGroup<Void>) async {
        let message: JSONRPCMessage
        do {
            message = try JSONRPCMessage(parsing: body)
        } catch {
            await refuse(error)
            return
        }
        switch message {
            case .request(let request):
                if let admit {
                    let work = await admit(request)
                    guard let cancellation, cancellation.idMember != nil else {
                        group.addTask { await self.write(work(), answering: request) }
                        return
                    }
                    // Registered on the reader, before the next message, so a cancellation read after the request finds it.
                    let running = Task { await work() }
                    state.withLock { $0.running[request.id] = Running(work: running) }
                    group.addTask { await self.finish(request, running, cancellation) }
                } else {
                    group.addTask { await self.answer(request) }
                }
            case .notification(let notification):
                if admit != nil, let id = cancellation?.cancelled(by: notification) {
                    cancel(id)
                    return
                }
                await onNotification?(notification)
            case .response(let id, let result):
                guard case .number(let number) = id else { return }
                deliver(number, result.mapError(JSONRPCConnectionError.response))
        }
    }

    /// Answers what could not be read with its error, when this connection serves; otherwise says nothing, since a client's peer
    /// may print lines that are not messages.
    private func refuse(_ invalid: JSONRPCMessage.Invalid) async {
        guard admit != nil, let body = try? invalid.response() else { return }
        try? await sink.write(framing.frame(body))
    }

    /// Waits for the work on a request of the peer's, and answers it: with the work's result, or, when the peer cancelled it, as
    /// `cancellation` answers a cancelled request, or not at all.
    private func finish(
        _ request: JSONRPCRequest,
        _ running: Task<Result<JSONValue, JSONRPCError>, Never>,
        _ cancellation: JSONRPCCancellation
    ) async {
        let outcome = await withTaskCancellationHandler {
            await running.value
        } onCancel: {
            running.cancel()
        }
        let cancelled = state.withLock { $0.running.removeValue(forKey: request.id)?.cancelled ?? false }
        guard cancelled else {
            await write(outcome, answering: request)
            return
        }
        if let answer = cancellation.answer { await write(.failure(answer), answering: request) }
    }

    /// Cancels the work on the peer's request `id`; a request already answered, or never asked, is left alone.
    private func cancel(_ id: JSONRPCID) {
        let work = state.withLock { state -> Task<Result<JSONValue, JSONRPCError>, Never>? in
            guard state.running[id] != nil else { return nil }
            state.running[id]?.cancelled = true
            return state.running[id]?.work
        }
        work?.cancel()
    }

    /// Answers a request from the peer.
    private func answer(_ request: JSONRPCRequest) async {
        await write(await onRequest?(request) ?? .success(.null), answering: request)
    }

    /// Writes `outcome` as the response to `request`.
    private func write(_ outcome: Result<JSONValue, JSONRPCError>, answering request: JSONRPCRequest) async {
        let body: [UInt8]?
        switch outcome {
            case .success(let result): body = try? JSONRPC.response(id: request.id, result: result)
            case .failure(let error): body = try? JSONRPC.response(id: request.id, error: error)
        }
        let internalError = JSONRPCError(code: JSONRPCError.internalError, message: "the result could not be written")
        guard let bytes = try? body ?? JSONRPC.response(id: request.id, error: internalError) else { return }
        try? await sink.write(framing.frame(bytes))
    }

    private func deliver(_ id: Int64, _ result: Result<JSON, JSONRPCConnectionError>) {
        let waiter = state.withLock { state -> CheckedContinuation<JSON, any Error>? in
            switch state.slots[id] {
                case .pending:
                    state.slots[id] = .answered(result)
                    return nil
                case .waiting(let continuation):
                    state.slots[id] = nil
                    return continuation
                case .answered, nil:
                    return nil
            }
        }
        waiter?.resume(with: result)
    }

    /// Returns once the peer's output has ended, or the caller is cancelled.
    public func waitUntilClosed() async {
        let key = state.withLock { state -> Int in
            state.nextWaiter += 1
            return state.nextWaiter
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = state.withLock { state -> Bool in
                    if state.closed != nil || Task.isCancelled { return true }
                    state.closeWaiters[key] = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            state.withLock { $0.closeWaiters.removeValue(forKey: key) }?.resume()
        }
    }

    private func close(reason: String) {
        let error = JSONRPCConnectionError.closed(reason: reason)
        let (waiters, closeWaiters) = state.withLock {
            state -> ([CheckedContinuation<JSON, any Error>], [CheckedContinuation<Void, Never>]) in
            state.closed = error
            let closeWaiters = Array(state.closeWaiters.values)
            state.closeWaiters = [:]
            var waiters: [CheckedContinuation<JSON, any Error>] = []
            for (id, slot) in state.slots {
                switch slot {
                    case .waiting(let continuation):
                        waiters.append(continuation)
                        state.slots[id] = nil
                    case .pending:
                        state.slots[id] = .answered(.failure(error))
                    case .answered:
                        break
                }
            }
            return (waiters, closeWaiters)
        }
        for waiter in waiters { waiter.resume(throwing: error) }
        for waiter in closeWaiters { waiter.resume() }
    }
}
