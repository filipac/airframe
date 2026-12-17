@testable import AppBundle
import Foundation
import Testing

struct MCPMenuTest {
    private struct Configuration: Decodable {
        struct Server: Decodable {
            let command: String
            let args: [String]
        }
        let mcpServers: [String: Server]
    }

    @Test func readOnlyConfigurationUsesResolvedPathWithoutShellQuoting() throws {
        let bundle = URL(filePath: "/Applications/Builds/../Airframe \"Preview\".app")
        let setup = MCPClientSetup(bundleURL: bundle, macOSMajor: 15) { _ in true }
        #expect(setup.unavailableReason == nil)
        let json = try #require(try setup.configuration())
        let config = try JSONDecoder().decode(Configuration.self, from: Data(json.utf8))
        #expect(config.mcpServers.count == 1)
        let server = try #require(config.mcpServers["airframe"])
        #expect(server.command == "/Applications/Airframe \"Preview\".app/Contents/MacOS/airframe-mcp")
        #expect(server.args.isEmpty)
    }

    @Test func controlRequiresExplicitOptInAndStillOmitsTitles() throws {
        let setup = MCPClientSetup(bundleURL: URL(filePath: "/Applications/Airframe.app"), macOSMajor: 26) { _ in true }
        let json = try #require(try setup.configuration(allowControl: true))
        let config = try JSONDecoder().decode(Configuration.self, from: Data(json.utf8))
        let server = try #require(config.mcpServers["airframe"])
        #expect(server.command == setup.executable.path)
        #expect(server.args == ["--allow-control"])
        #expect(try setup.configuration()?.contains("--allow-control") == false)
    }

    @Test func unavailableHelpersNeverProduceActionableSettings() throws {
        let bundle = URL(filePath: "/Applications/Airframe.app")
        let legacy = MCPClientSetup(bundleURL: bundle, macOSMajor: 14) { _ in true }
        let missing = MCPClientSetup(bundleURL: bundle, macOSMajor: 15) { _ in false }
        #expect(legacy.unavailableReason?.contains("macOS 15") == true)
        #expect(missing.unavailableReason?.contains("build") == true)
        for setup in [legacy, missing] {
            #expect(try setup.configuration() == nil)
            #expect(try setup.configuration(allowControl: true) == nil)
        }
    }
}
