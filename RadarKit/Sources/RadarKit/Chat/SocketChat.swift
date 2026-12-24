import Foundation
import Network

enum Frame: Sendable {
    case text(String), data([UInt8])
    var bytes: [UInt8] { switch self { case .text(let text): Array(text.utf8); case .data(let data): data } }
    var string: String { switch self { case .text(let text): text; case .data(let data): String(decoding: data, as: UTF8.self) } }
}

struct Decoded: Sendable {
    var events = [ChatEvent]()
    var replies = [Frame]()
}

/// One connection's address, greeting, heartbeat and reader.
struct SocketPlan: Sendable {
    var url: URL
    var headers: [String: String] = [:]
    var hello: [Frame] = []
    var heartbeat: Frame?
    var every: Double = 30
    /// Drop the connection when nothing at all arrives for this long.
    var silence: Double = 90
    /// Some servers break the compression that URLSession always offers. This way never offers it.
    var plain = false
    /// What was already up before anyone connected.
    var before: [ChatEvent] = []
    var read: @Sendable (Frame) throws -> Decoded
}

public enum SocketChat {
    /// Set by radar-probe to see what arrives.
    nonisolated(unsafe) public static var trace: (@Sendable (String) -> Void)?

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config)
    }()

    /// `plan` runs again for every attempt, since most platforms hand out short-lived tokens.
    static func stream(_ plan: @escaping @Sendable () async throws -> SocketPlan) -> AsyncStream<ChatEvent> {
        AsyncStream(bufferingPolicy: .bufferingNewest(2000)) { output in
            let task = Task {
                var wait = 1
                while !Task.isCancelled {
                    let began = ContinuousClock.now
                    var reason = "连接已断开"
                    do {
                        let ready = try await plan()
                        try await run(ready, output)
                    } catch let error as LiveError {
                        if case .unsupported(let why) = error {
                            output.yield(.unavailable(why))
                            break
                        }
                        reason = error.localizedDescription
                    } catch { reason = error.localizedDescription }
                    if Task.isCancelled { break }
                    if ContinuousClock.now - began > .seconds(60) { wait = 1 }
                    output.yield(.waiting(seconds: wait, reason: reason))
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(30, wait * 2)
                }
                output.finish()
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    /// A short talk with a beginning and an end. `step` answers what comes in, until it has a result.
    static func talk<Result: Sendable>(_ plan: SocketPlan, within seconds: Double, _ step: @Sendable (Frame) throws -> (replies: [Frame], result: Result?)) async throws -> Result {
        let socket: any Wire = plan.plain ? PlainWire(plan) : SessionWire(plan, session)
        // Waiting on the socket does not end with its task, only with the socket.
        let late = Task { try await Task.sleep(for: .seconds(seconds)); socket.close() }
        defer { late.cancel(); socket.close() }
        for frame in plan.hello { try await socket.send(frame) }
        while true {
            let next = try step(try await socket.receive())
            for reply in next.replies { try await socket.send(reply) }
            if let result = next.result { return result }
        }
    }

    private static func run(_ plan: SocketPlan, _ output: AsyncStream<ChatEvent>.Continuation) async throws {
        let socket: any Wire = plan.plain ? PlainWire(plan) : SessionWire(plan, session)
        let heard = Stamp()
        try await withTaskCancellationHandler {
            defer { socket.close() }
            for frame in plan.hello { try await socket.send(frame) }
            for event in plan.before { output.yield(event) }
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    while true {
                        let frame = try await socket.receive()
                        heard.touch()
                        // One unreadable packet never ends the conversation.
                        let decoded: Decoded
                        do { decoded = try plan.read(frame) } catch {
                            trace?("unreadable \(error) \(frame.bytes.prefix(48).map { String(format: "%02x", $0) }.joined())")
                            continue
                        }
                        trace?("\(frame.bytes.count) bytes, \(decoded.events.count) events")
                        for event in decoded.events { output.yield(event) }
                        for reply in decoded.replies { try await socket.send(reply) }
                    }
                }
                group.addTask {
                    while true {
                        try await Task.sleep(for: .seconds(plan.every))
                        if heard.age > plan.silence { throw LiveError.refused("聊天服务器没有响应") }
                        if let beat = plan.heartbeat { try await socket.send(beat) }
                    }
                }
                defer { group.cancelAll() }
                try await group.next()
            }
        } onCancel: { socket.close() }
    }
}

private protocol Wire: Sendable {
    func send(_ frame: Frame) async throws
    func receive() async throws -> Frame
    func close()
}

private struct SessionWire: Wire {
    let task: URLSessionWebSocketTask
    init(_ plan: SocketPlan, _ session: URLSession) {
        var request = URLRequest(url: plan.url)
        for (name, value) in plan.headers { request.setValue(value, forHTTPHeaderField: name) }
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 8 << 20
        task.resume()
    }
    func send(_ frame: Frame) async throws {
        switch frame {
        case .text(let text): try await task.send(.string(text))
        case .data(let data): try await task.send(.data(Data(data)))
        }
    }
    func receive() async throws -> Frame {
        switch try await task.receive() {
        case .string(let text): .text(text)
        case .data(let data): .data([UInt8](data))
        @unknown default: .text("")
        }
    }
    func close() { task.cancel(with: .goingAway, reason: nil) }
}

private struct PlainWire: Wire {
    let link: NWConnection
    init(_ plan: SocketPlan) {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = 8 << 20
        options.setAdditionalHeaders(plan.headers.map { (name: $0.key, value: $0.value) })
        let how = NWParameters(tls: .init(), tcp: .init())
        how.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        link = NWConnection(to: .url(plan.url), using: how)
        // Without a network it would wait for ever; the caller tries again by itself.
        link.stateUpdateHandler = { [weak link] in if case .waiting = $0 { link?.cancel() } }
        link.start(queue: .global(qos: .userInitiated))
    }
    func send(_ frame: Frame) async throws {
        let kind: NWProtocolWebSocket.Opcode = if case .text = frame { .text } else { .binary }
        let context = NWConnection.ContentContext(identifier: "chat", metadata: [NWProtocolWebSocket.Metadata(opcode: kind)])
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            link.send(content: Data(frame.bytes), contentContext: context, completion: .contentProcessed { if let error = $0 { done.resume(throwing: error) } else { done.resume() } })
        }
    }
    func receive() async throws -> Frame {
        while true {
            let (data, context): (Data?, NWConnection.ContentContext?) = try await withCheckedThrowingContinuation { done in
                link.receiveMessage { data, context, _, error in if let error { done.resume(throwing: error) } else { done.resume(returning: (data, context)) } }
            }
            let kind = (context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata)?.opcode
            switch kind {
            case .text: return .text(String(decoding: data ?? Data(), as: UTF8.self))
            case .binary: return .data([UInt8](data ?? Data()))
            case .close, nil: throw URLError(.networkConnectionLost)
            default: continue
            }
        }
    }
    func close() { link.cancel() }
}

/// When something last happened, shared between two tasks.
final class Stamp: @unchecked Sendable {
    private let lock = NSLock()
    private var last = ProcessInfo.processInfo.systemUptime
    func touch() { lock.withLock { last = ProcessInfo.processInfo.systemUptime } }
    var age: Double { lock.withLock { ProcessInfo.processInfo.systemUptime - last } }
}
