import Foundation
import MCP
import Testing
@testable import AirframeMCP

@Suite struct HTTPTests {
    private static let token = "airframe-fixture-\(UUID().uuidString)"
    private static let discovery = """
        {"jsonrpc":"2.0","id":9,"method":"server/discover","params":{"_meta":{
          "io.modelcontextprotocol/protocolVersion":"2026-07-28",
          "io.modelcontextprotocol/clientCapabilities":{}}}}
        """
    private static let initialize = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{
          "protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"fixture","version":"1"}}}
        """

    private struct Fixture {
        let port: Int
        let client: URLSession

        func request(
            _ body: String? = nil, method: String = "POST", path: String = "/mcp",
            token: String? = HTTPTests.token, headers: [String: String] = [:]
        ) async throws -> (http: HTTPURLResponse, text: String) {
            let url = try #require(URL(string: "http://127.0.0.1:\(port)\(path)"))
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.httpBody = body.map { Data($0.utf8) }
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            let (data, response) = try await client.data(for: request)
            return (try #require(response as? HTTPURLResponse), String(decoding: data, as: UTF8.self))
        }
    }

    private func withFixture(_ check: (Fixture) async throws -> Void) async throws {
        let (ports, ready) = AsyncThrowingStream<Int, Error>.makeStream()
        let listener = Task {
            do {
                try await serveLoopbackHTTP(port: 0, token: Self.token, makeServer: {
                    let server = Server(name: "dev.pacurar/fixture", version: "1.0")
                    await server.addTool(Tool(name: "fixture", description: "Return local fixture data",
                                              inputSchema: ["type": "object"])) { _, _ in
                        .text("workspace-C")
                    }
                    return server
                }, didBind: { ready.yield($0) })
                ready.finish()
            } catch {
                ready.finish(throwing: error)
                throw error
            }
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 10
        let client = URLSession(configuration: configuration)
        defer { client.invalidateAndCancel(); listener.cancel() }
        var iterator = ports.makeAsyncIterator()
        let port = try #require(try await iterator.next())
        try await check(Fixture(port: port, client: client))
        listener.cancel()
        _ = await listener.result
    }

    @Test func rejectsWeakOrMalformedTokens() {
        let valid = String(repeating: "x", count: 32)
        #expect(isValidHTTPToken(valid))
        #expect(isValidHTTPToken(String(repeating: "x", count: 4096)))
        for token in ["", String(valid.dropLast()), valid + " ", valid + ",", valid + "\n", valid + "é",
                      String(repeating: "x", count: 4097)] {
            #expect(!isValidHTTPToken(token))
        }
    }

    @Test func officialClientUsesBothProtocolModes() async throws {
        try await withFixture { fixture in
            let url = try #require(URL(string: "http://127.0.0.1:\(fixture.port)/mcp"))
            for mode in [Client.ProtocolMode.automatic, .handshake] {
                let transport = HTTPClientTransport(endpoint: url, requestModifier: { request in
                    request.setValue("Bearer \(Self.token)", forHTTPHeaderField: "Authorization")
                })
                let client = Client(name: "http-fixture", version: "1", configuration: .init(
                    protocolMode: mode, connectTimeout: .seconds(5)
                ))
                let connection = try await client.connect(transport: transport)
                #expect(connection.protocolVersion == (mode == .automatic ? "2026-07-28" : "2025-11-25"))
                let tools = try await client.listTools()
                #expect(tools.tools.map(\.name) == ["fixture"])
                let response = try await client.callTool(name: "fixture")
                #expect(response.content.first?.textValue == "workspace-C")
                await client.disconnect()
            }
        }
    }

    @Test func authenticatedDiscoveryWorksWithoutAHandshake() async throws {
        try await withFixture { fixture in
            let headers = [
                "Origin": "http://127.0.0.1:\(fixture.port)",
                "MCP-Protocol-Version": "2026-07-28",
                "Mcp-Method": "server/discover",
            ]
            let response = try await fixture.request(Self.discovery, headers: headers)
            #expect(response.http.statusCode == 200)
            #expect(response.http.value(forHTTPHeaderField: "MCP-Session-Id") == nil)
            #expect(response.text.contains("fixture"))
            #expect(!response.text.contains(Self.token))
            let unknown = try await fixture.request(Self.discovery, headers: [
                "MCP-Protocol-Version": "2099-01-01", "Mcp-Method": "server/discover",
            ])
            #expect(unknown.http.statusCode == 400)
            #expect(unknown.text.contains("-32022"))
        }
    }

    @Test func sessionAcceptsEventsAndStopsOnDelete() async throws {
        try await withFixture { fixture in
            let response = try await fixture.request(Self.initialize)
            #expect(response.http.statusCode == 200)
            #expect(response.http.mimeType == "text/event-stream")
            #expect(response.text.contains("fixture"))
            let id = try #require(response.http.value(forHTTPHeaderField: "MCP-Session-Id"))
            let headers = ["MCP-Session-Id": id, "MCP-Protocol-Version": "2025-11-25"]
            let notification = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
            let initialized = try await fixture.request(notification, headers: headers)
            #expect(initialized.http.statusCode == 202)
            let ping = #"{"jsonrpc":"2.0","id":2,"method":"ping"}"#
            let denied = try await fixture.request(ping, token: nil, headers: headers)
            #expect(denied.http.statusCode == 401)
            let pong = try await fixture.request(ping, headers: headers)
            #expect(pong.http.statusCode == 200)
            #expect(pong.text.contains("result"))
            let closed = try await fixture.request(method: "DELETE", headers: headers)
            #expect((200..<300).contains(closed.http.statusCode))
            let stale = try await fixture.request(ping, headers: headers)
            #expect(stale.http.statusCode == 404)
        }
    }

    @Test func rejectsUntrustedAndOversizedRequests() async throws {
        try await withFixture { fixture in
            let anonymous = try await fixture.request(Self.initialize, token: nil)
            #expect(anonymous.http.statusCode == 401)
            #expect(anonymous.http.value(forHTTPHeaderField: "WWW-Authenticate")?.hasPrefix("Bearer") == true)
            let wrong = try await fixture.request(Self.initialize, token: Self.token + "x")
            #expect(wrong.http.statusCode == 401)
            let foreign = try await fixture.request(Self.initialize, headers: ["Origin": "https://example.invalid"])
            #expect(foreign.http.statusCode == 403)
            let rebind = try await fixture.request(Self.initialize, headers: ["Host": "example.invalid:\(fixture.port)"])
            #expect(rebind.http.statusCode == 421)
            let unexpected = try await fixture.request(Self.initialize, path: "/other")
            #expect(unexpected.http.statusCode == 404)
            let noHandshake = try await fixture.request(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
            #expect(noHandshake.http.statusCode == 400)
            let oversized = try await fixture.request(String(repeating: "x", count: (1 << 20) + 1))
            #expect(oversized.http.statusCode == 413)
        }
    }
}
