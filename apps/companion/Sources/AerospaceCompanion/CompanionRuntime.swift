import Darwin
import Foundation

/// A bundled Airframe trial can run alongside the installed companion. They share saved
/// preferences, but a shortcut or quit request must reach only the requested daemon.
struct CompanionRuntime {
    static let preferencesDomain = "dev.aerospace-companion"
    static let airframeHelperID = "dev.pacurar.airframe.companion"
    static let current = CompanionRuntime(
        bundleID: Bundle.main.bundleIdentifier,
        executable: executablePath(),
        environment: ProcessInfo.processInfo.environment
    )

    /// Launching through a PATH shim can leave Bundle.main unbound or pointing to the outer
    /// manager app. Resolve the actual Mach-O path before inspecting the containing bundle.
    private static func executablePath() -> URL {
        var count: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &count)
        var path = [CChar](repeating: 0, count: Int(count))
        if _NSGetExecutablePath(&path, &count) == 0 { return URL(fileURLWithPath: String(cString: path)) }
        return Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    }

    let controlPort: String
    let executable: URL
    let environment: [String: String]
    private let app: URL?

    init(bundleID: String?, executable original: URL, environment inherited: [String: String]) {
        let executable = original.resolvingSymlinksInPath()
        self.executable = executable
        let macOS = executable.deletingLastPathComponent()
        let contents = macOS.deletingLastPathComponent()
        let bundle = contents.deletingLastPathComponent()
        app = macOS.lastPathComponent == "MacOS" && contents.lastPathComponent == "Contents"
            && bundle.pathExtension == "app" ? bundle : nil
        let actualID = app.flatMap { Bundle(url: $0)?.bundleIdentifier }
        let helper = bundleID == Self.airframeHelperID || actualID == Self.airframeHelperID
        controlPort = (helper ? Self.airframeHelperID : Self.preferencesDomain) + ".control"

        // Executable compatibility aliases are scoped to Airframe's own config hooks. A
        // long-lived daemon may later switch to AeroSpace. Its children must never inherit
        // a shim or a stale command target from whichever hotkey started the process.
        var environment = inherited
        var shimPaths = Set<String>()
        if let cli = inherited["AIRFRAME_CLI"] {
            let bin = URL(fileURLWithPath: cli).deletingLastPathComponent()
            if bin.path.hasSuffix(".app/Contents/Resources/bin") { shimPaths.insert(bin.path) }
        }
        if helper, let app {
            let owner = app.deletingLastPathComponent().deletingLastPathComponent()
            shimPaths.insert(owner.appendingPathComponent("Resources/bin").path)
        }
        if helper || !shimPaths.isEmpty {
            environment["AIRFRAME_CLI"] = nil
            environment["AIRFRAME_COMPANION"] = nil
            if let path = inherited["PATH"] {
                environment["PATH"] = path.components(separatedBy: ":").filter {
                    !shimPaths.contains($0.hasSuffix("/") ? String($0.dropLast()) : $0)
                }.joined(separator: ":")
            }
        }
        for key in ["AEROSPACE_WINDOW_ID", "AEROSPACE_WORKSPACE", "AEROSPACE_FOCUSED_WORKSPACE",
                    "AEROSPACE_PREV_WORKSPACE"] {
            environment[key] = nil
        }
        self.environment = environment
    }

    func childProcess() -> Process {
        let process = Process()
        process.environment = environment
        return process
    }

    func daemonProcess(show: Bool, browser: Bool) -> Process {
        let process = childProcess()
        let arguments = ["daemon"] + (show ? ["--show"] : []) + (browser ? ["--browser"] : [])
        if let app {
            // Launch the exact bundle containing this executable, including nested helpers.
            // LaunchServices gives the helper its own permission identity.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-g", "-n", app.path, "--args"] + arguments
        } else {
            process.executableURL = executable
            process.arguments = arguments
        }
        return process
    }
}
