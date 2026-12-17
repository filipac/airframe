import SwiftUI

/// The manager still supports macOS 14. Only the optional stdio executable needs macOS 15.
struct MCPClientSetup {
    let executable: URL
    let unavailableReason: String?

    init(bundleURL: URL, macOSMajor: Int, canRun: (URL) -> Bool) {
        executable = bundleURL.appending(path: "Contents/MacOS/airframe-mcp").resolvingSymlinksInPath()
        if macOSMajor < 15 {
            unavailableReason = "MCP requires macOS 15 or later."
        } else if !canRun(executable) {
            unavailableReason = "This build has no runnable MCP server."
        } else {
            unavailableReason = nil
        }
    }

    /// The client owns the process. Neither preset opts into window titles or a network listener.
    func configuration(allowControl: Bool = false) throws -> String? {
        guard unavailableReason == nil else { return nil }
        struct Server: Encodable {
            let command: String
            let args: [String]
        }
        let server = Server(command: executable.path, args: allowControl ? ["--allow-control"] : [])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(["mcpServers": ["airframe": server]])
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
struct MCPMenu: View {
    private static let setup = MCPClientSetup(
        bundleURL: Bundle.main.bundleURL,
        macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
    ) { url in
        let file = try? url.resourceValues(forKeys: [.isRegularFileKey, .isExecutableKey])
        return file?.isRegularFile == true && file?.isExecutable == true
    }

    var body: some View {
        Menu("MCP", systemImage: "puzzlepiece.extension") {
            if let reason = Self.setup.unavailableReason {
                Text(reason)
            } else {
                Text("Local stdio · Window titles hidden")
                Button("Copy Read-Only JSON", systemImage: "doc.on.doc") { copyConfiguration() }
                Button("Copy JSON with Window Control", systemImage: "macwindow") {
                    copyConfiguration(allowControl: true)
                }
                Button("Copy Executable Path", systemImage: "terminal") {
                    Self.setup.executable.path.copyToClipboard()
                }
            }
            Divider()
            Button("Connection Help…", systemImage: "questionmark.circle") { showHelp() }
        }
    }

    private func copyConfiguration(allowControl: Bool = false) {
        do {
            try Self.setup.configuration(allowControl: allowControl)?.copyToClipboard()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func showHelp() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Connect Airframe to an MCP client"
        let requirement = Self.setup.unavailableReason.map {
            "\($0) Use the combined Airframe build on macOS 15 or later.\n\n"
        } ?? ""
        alert.informativeText = requirement + """
            Local clients
            Copy the read-only JSON and merge its airframe entry into your client’s mcpServers settings. \
            The client starts Airframe’s server over stdio. Both presets hide window titles. \
            Choose Window Control only if the client should be able to change your layout.

            ChatGPT
            If your workspace supports OpenAI Secure MCP Tunnel, configure tunnel-client on this Mac \
            with the copied executable path as its stdio command. In ChatGPT Plugins, add a custom MCP \
            server and select Tunnel. No public port is needed.
            """
        alert.addButton(withTitle: "Done")
        alert.addButton(withTitle: "Open Tunnel Guide")
        if alert.runModal() == .alertSecondButtonReturn,
           let guide = URL(string: "https://developers.openai.com/api/docs/guides/secure-mcp-tunnels") {
            NSWorkspace.shared.open(guide)
        }
    }
}
