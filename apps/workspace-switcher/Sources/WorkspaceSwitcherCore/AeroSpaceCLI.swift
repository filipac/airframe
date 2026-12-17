import Foundation

public protocol AeroSpaceCLIProtocol: Sendable {
    func runCommand(_ args: [String]) -> String?
}

public final class AeroSpaceCLI: AeroSpaceCLIProtocol {
    private let binaryPath: String?

    public init() {
        self.binaryPath = AeroSpaceCLI.resolvePath()
    }

    public init(binaryPath: String) {
        self.binaryPath = binaryPath
    }

    public func runCommand(_ args: [String]) -> String? {
        guard let path = binaryPath else { return nil }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            // Drain the pipe before waiting. A large window list can fill it and block the child.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .newlines)
        } catch { return nil }
    }

    static func resolvePath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        // A broken override must never send a command to a different window manager.
        if let path = environment["AIRFRAME_CLI"] {
            var directory: ObjCBool = false
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &directory),
                  !directory.boolValue, FileManager.default.isExecutableFile(atPath: path) else { return nil }
            return path
        }
        let candidates = [
            "/opt/homebrew/bin/aerospace",
            "/usr/local/bin/aerospace",
            "/Applications/AeroSpace.app/Contents/MacOS/aerospace",
            environment["HOME"].map { "\($0)/.local/bin/aerospace" },
        ].compactMap { $0 }

        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }

        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            let path = "\(directory)/aerospace"
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }
}

public func fetchWorkspaces(cli: AeroSpaceCLIProtocol) -> [WorkspaceInfo] {
    WorkspaceParser.buildWorkspaces(
        allOutput: cli.runCommand(["list-workspaces", "--all"]),
        focusedOutput: cli.runCommand(["list-workspaces", "--focused"]),
        visibleOutput: cli.runCommand(["list-workspaces", "--monitor", "all", "--visible"]),
        windowsOutput: cli.runCommand(["list-windows", "--all", "--format", "%{app-name}\t%{window-title}\t%{workspace}"])
    )
}

@discardableResult
public func switchToWorkspace(_ name: String, cli: AeroSpaceCLIProtocol) -> Bool {
    cli.runCommand(["workspace", name]) != nil
}
