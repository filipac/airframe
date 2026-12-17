import CryptoKit
import Foundation
import MCP
import NIOCore
import NIOHTTP1
import NIOPosix
import Synchronization

private typealias HTTPConnection = NIOAsyncChannel<HTTPServerRequestPart, HTTPServerResponsePart>
private typealias HTTPWriter = NIOAsyncChannelOutboundWriter<HTTPServerResponsePart>
private let maxRequestBytes = 1 << 20

/// The command-line entry point calls this only when HTTP was explicitly requested.
func runHTTP(port: Int, token: String, makeServer: @escaping @Sendable () async -> Server) async throws {
    try await serveLoopbackHTTP(port: port, token: token, makeServer: makeServer) { _ in }
}

enum HTTPConfigurationError: Error {
    case invalidPort, invalidToken
}

func isValidHTTPToken(_ token: String) -> Bool {
    (32...4096).contains(token.utf8.count) && token.utf8.allSatisfy { (33...126).contains($0) && $0 != 44 }
}

/// Tests let the kernel choose an unused port and receive it through didBind.
func serveLoopbackHTTP(
    port: Int, token: String, makeServer: @escaping @Sendable () async -> Server,
    didBind: @Sendable (Int) -> Void
) async throws {
    guard (0...65535).contains(port) else { throw HTTPConfigurationError.invalidPort }
    let credentials = try BearerCredentials(token)
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    defer { group.shutdownGracefully { _ in } }
    let service = try await MCPEndpoint(makeServer: makeServer)
    do {
        let listener = try await ServerBootstrap(group: group)
            .bind(host: "127.0.0.1", port: port) { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.configureHTTPServerPipeline()
                    return try HTTPConnection(wrappingChannelSynchronously: channel)
                }
            }
        try await withTaskCancellationHandler {
            try await listener.executeThenClose { connections in
                guard let port = listener.channel.localAddress?.port else { throw HTTPConfigurationError.invalidPort }
                let active = Mutex(0)
                didBind(port)
                try await withThrowingDiscardingTaskGroup { tasks in
                    defer { tasks.cancelAll() }
                    tasks.addTask {
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .seconds(60)) } catch { return }
                            await service.expireIdleSessions()
                        }
                    }
                    for try await connection in connections {
                        let admitted = active.withLock { count in
                            guard count < 64 else { return false }
                            count += 1
                            return true
                        }
                        guard admitted else {
                            connection.channel.close(promise: nil)
                            continue
                        }
                        tasks.addTask {
                            defer { active.withLock { $0 -= 1 } }
                            // A malformed request or disconnected client ends this connection only.
                            try? await serve(connection, port: port, credentials: credentials, service: service)
                        }
                    }
                }
            }
        } onCancel: {
            listener.channel.close(promise: nil)
        }
    } catch {
        await service.stop()
        throw error
    }
    await service.stop()
}

private struct BearerCredentials: Sendable {
    private let key = SymmetricKey(size: .bits256)
    private let expected: HMAC<SHA256>.MAC

    init(_ token: String) throws {
        guard isValidHTTPToken(token) else {
            throw HTTPConfigurationError.invalidToken
        }
        expected = HMAC<SHA256>.authenticationCode(for: Data(token.utf8), using: key)
    }

    /// Reject ambiguous origins and credentials before allocating a body or creating a session.
    func rejection(for head: HTTPRequestHead, port: Int) -> MCP.HTTPResponse? {
        let hosts = head.headers["host"]
        let allowed = ["127.0.0.1:\(port)", "localhost:\(port)"] + (port == 80 ? ["127.0.0.1", "localhost"] : [])
        guard hosts.count == 1, allowed.contains(hosts[0].lowercased()) else { return .init(statusCode: 421) }
        let origins = head.headers["origin"]
        if !origins.isEmpty {
            guard origins.count == 1, origins[0].lowercased() == "http://" + hosts[0].lowercased() else {
                return .init(statusCode: 403)
            }
        }
        let auth = head.headers["authorization"]
        guard auth.count == 1, auth[0].prefix(7).lowercased() == "bearer ",
              HMAC<SHA256>.isValidAuthenticationCode(
                expected, authenticating: Data(auth[0].dropFirst(7).utf8), using: key
              ) else {
            return .init(statusCode: 401, headers: ["WWW-Authenticate": "Bearer realm=\"Airframe\""])
        }
        guard head.uri == "/mcp" else { return .init(statusCode: 404) }
        return nil
    }
}

/// A connection carries one response, including all of its SSE events. Sessions span connections.
private func serve(
    _ connection: HTTPConnection, port: Int, credentials: BearerCredentials, service: MCPEndpoint
) async throws {
    let timeout = connection.channel.eventLoop.scheduleTask(in: .seconds(15)) {
        connection.channel.close(promise: nil)
    }
    defer { timeout.cancel() }
    try await connection.executeThenClose { input, output in
        var head: HTTPRequestHead?
        var body = Data()
        var received = 0
        var oversized = false
        for try await part in input {
            switch part {
                case .head(let request):
                    if let rejection = credentials.rejection(for: request, port: port) {
                        return try await write(rejection, to: output)
                    }
                    if let size = request.headers.first(name: "content-length").flatMap(Int.init), size > maxRequestBytes {
                        if size > 2 * maxRequestBytes || request.headers.contains(name: "expect") {
                            return try await write(.init(statusCode: 413), to: output)
                        }
                        oversized = true
                    }
                    head = request
                case .body(let bytes):
                    // Closing a socket mid-upload can discard the 413 via TCP reset. Drain a bounded
                    // overrun without storing it, still subject to the original 15-second deadline.
                    received += bytes.readableBytes
                    guard received <= 2 * maxRequestBytes else {
                        return try await write(.init(statusCode: 413), to: output)
                    }
                    if received > maxRequestBytes { oversized = true }
                    if !oversized { body.append(contentsOf: bytes.readableBytesView) }
                case .end(let trailers):
                    timeout.cancel()
                    if oversized { return try await write(.init(statusCode: 413), to: output) }
                    guard let head, trailers == nil else { return try await write(.init(statusCode: 400), to: output) }
                    // Preserve individual field lines for the SDK's duplicate-header validation.
                    // Keep the secret out of the SDK's request context and tool handlers.
                    let fields = head.headers.filter { $0.name.lowercased() != "authorization" }
                    let request = MCP.HTTPRequest(method: head.method.rawValue, headerFields: fields,
                                                  body: body.isEmpty ? nil : body, path: head.uri)
                    let exchange = Task { try await service.respond(to: request, output: output) }
                    connection.channel.closeFuture.whenComplete { _ in exchange.cancel() }
                    return try await withTaskCancellationHandler {
                        try await exchange.value
                    } onCancel: {
                        exchange.cancel()
                    }
            }
        }
    }
}

private func write(_ response: MCP.HTTPResponse, to output: HTTPWriter) async throws {
    var headers = HTTPHeaders(response.headers.map { ($0.key, $0.value) })
    headers.replaceOrAdd(name: "Connection", value: "close")
    headers.replaceOrAdd(name: "Cache-Control", value: "no-store")
    if case .stream = response.body {
        headers.replaceOrAdd(name: "Transfer-Encoding", value: "chunked")
    } else {
        headers.replaceOrAdd(name: "Content-Length", value: String(response.bodyData?.count ?? 0))
    }
    let head = HTTPResponseHead(version: .http1_1, status: .init(statusCode: response.statusCode), headers: headers)
    try await output.write(.head(head))
    switch response.body {
        case .empty: break
        case .data(let data):
            try await output.write(.body(.byteBuffer(ByteBuffer(bytes: data))))
        case .stream(let events):
            for try await event in events {
                try Task.checkCancellation()
                try await output.write(.body(.byteBuffer(ByteBuffer(bytes: event))))
            }
    }
    try await output.write(.end(nil))
}

/// Routing follows the Swift MCP SDK's two protocol eras.
/// https://github.com/modelcontextprotocol/swift-sdk/blob/1.0.0/docs/protocol.md#routing-both-eras-on-one-endpoint
/// Stateless calls share one Server. Each negotiated handshake gets its own Server.
private actor MCPEndpoint {
    private struct Session {
        let server: Server
        let transport: StatefulHTTPServerTransport
        var active = 0
        var lastUse = ContinuousClock.now
    }
    private struct Envelope: Decodable { let method: String }
    private let makeServer: @Sendable () async -> Server
    private let shared: Server
    private let stateless = StatelessHTTPServerTransport()
    private var sessions: [String: Session] = [:]
    private var opening = 0

    init(makeServer: @escaping @Sendable () async -> Server) async throws {
        self.makeServer = makeServer
        shared = await makeServer()
        try await shared.start(transport: stateless)
    }

    func respond(to request: MCP.HTTPRequest, output: HTTPWriter) async throws {
        if request.statelessProtocolVersion != nil {
            return try await write(await stateless.handleRequest(request), to: output)
        }
        let ids = request.values(forHeader: HTTPHeaderName.sessionID)
        if let id = ids.first {
            guard ids.count == 1, !id.contains(",") else { return try await write(.init(statusCode: 400), to: output) }
            guard let transport = sessions[id]?.transport else {
                return try await write(.error(statusCode: 404, .invalidRequest("Unknown session")), to: output)
            }
            sessions[id]?.active += 1
            defer { finished(id) }
            let response = await transport.handleRequest(request)
            if request.method == "DELETE", (200..<300).contains(response.statusCode) {
                await sessions.removeValue(forKey: id)?.server.stop()
            }
            return try await write(response, to: output)
        }
        guard request.method == "POST", let data = request.body,
              (try? JSONDecoder().decode(Envelope.self, from: data))?.method == "initialize" else {
            return try await write(.error(statusCode: 400, .invalidRequest("Initialize a session first")), to: output)
        }
        guard sessions.count + opening < 32 else { return try await write(.init(statusCode: 503), to: output) }
        opening += 1
        let session = Session(server: await makeServer(), transport: StatefulHTTPServerTransport(
            eventStoreCapacity: 64, eventStoreByteCapacity: 1 << 20
        ))
        do {
            try await session.server.start(transport: session.transport)
        } catch {
            opening -= 1
            return try await write(.init(statusCode: 500), to: output)
        }
        let response = await session.transport.handleRequest(request)
        opening -= 1
        guard let id = response.headers[HTTPHeaderName.sessionID], response.statusCode == 200 else {
            await session.server.stop()
            return try await write(response, to: output)
        }
        sessions[id] = session
        sessions[id]?.active = 1
        defer { finished(id) }
        try await write(response, to: output)
    }

    private func finished(_ id: String) {
        sessions[id]?.active -= 1
        sessions[id]?.lastUse = .now
    }

    func expireIdleSessions() async {
        let cutoff = ContinuousClock.now - .seconds(600)
        let expired = sessions.compactMap { id, session in
            session.active == 0 && session.lastUse < cutoff ? id : nil
        }
        let servers = expired.compactMap { sessions.removeValue(forKey: $0)?.server }
        for server in servers { await server.stop() }
    }

    func stop() async {
        await shared.stop()
        let current = sessions.values
        sessions.removeAll()
        for session in current { await session.server.stop() }
    }
}
