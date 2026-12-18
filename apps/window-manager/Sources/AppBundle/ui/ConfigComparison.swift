import AppKit
import Common

/// Compare the original source, never the expanded execution environment.
/// Only an unchanged, active user file may be an editable side of the diff.
struct ConfigComparison: Sendable {
    let directory: URL
    let baseline: URL
    let loaded: URL
    let usesSnapshot: Bool

    static func template(for url: URL) -> URL {
        url.isJSONConfig ? airframeConfigTemplateURL : defaultConfigUrl
    }

    init?(active: URL, source: String) throws {
        let template = Self.template(for: active)
        let defaults = try Data(contentsOf: template)
        let accepted = Data(source.utf8)
        guard defaults != accepted else { return nil }

        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "Airframe-Diff-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        directory = folder
        func snapshot(_ name: String, _ data: Data) throws -> URL {
            let url = folder.appending(path: name).appendingPathExtension(template.pathExtension)
            try data.write(to: url, options: .withoutOverwriting)
            try files.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
            return url
        }
        do {
            // VS Code can write either side of a diff. Never hand it a signed resource.
            baseline = try snapshot("Airframe Defaults", defaults)
            usesSnapshot = (try? Data(contentsOf: active)) != accepted
            loaded = usesSnapshot ? try snapshot("Last Loaded", accepted) : active
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    func close() { try? FileManager.default.removeItem(at: directory) }

    /// Menu bar apps do not inherit the user's shell PATH. Use the launcher
    /// inside the editor bundle, favoring the user's current VS Code variant.
    @MainActor static func codeLauncher(for url: URL) -> URL? {
        let workspace = NSWorkspace.shared
        let ids = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"]
        let preferred = workspace.urlForApplication(toOpen: url)
        let running = workspace.runningApplications.filter { ids.contains($0.bundleIdentifier ?? "") }.compactMap(\.bundleURL)
        let installed = ids.compactMap { workspace.urlForApplication(withBundleIdentifier: $0) }
        let candidates = running + installed
        for app in candidates.sorted(by: { $0 == preferred && $1 != preferred }) {
            for name in ["code", "code-insiders"] {
                let cli = app.appending(path: "Contents/Resources/app/bin/\(name)")
                if FileManager.default.isExecutableFile(atPath: cli.path) { return cli }
            }
        }
        return nil
    }

    var arguments: [String] { ["--reuse-window", "--wait", "--diff", baseline.path, loaded.path] }

    func openEditor(_ executable: URL) async -> Bool {
        let editor = Process()
        editor.executableURL = executable
        editor.arguments = arguments
        // A terminal launched inside a remote VS Code session can redirect the CLI.
        editor.environment = ProcessInfo.processInfo.environment.filter { $0.key != "VSCODE_IPC_HOOK_CLI" }
        editor.standardOutput = FileHandle.nullDevice
        editor.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { result in
            editor.terminationHandler = { process in result.resume(returning: process.terminationStatus == 0) }
            do { try editor.run() }
            catch { result.resume(returning: false) }
        }
    }

    @concurrent func unifiedDiff() async throws -> String {
        let diff = Process()
        let pipe = Pipe()
        diff.executableURL = URL(filePath: "/usr/bin/diff")
        diff.arguments = ["-u", "-L", baseline.lastPathComponent, "-L", loaded.lastPathComponent, baseline.path, loaded.path]
        diff.standardOutput = pipe
        try diff.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        diff.waitUntilExit()
        guard diff.terminationStatus == 0 || diff.terminationStatus == 1 else { throw CocoaError(.fileReadUnknown) }
        return String(decoding: data, as: UTF8.self)
    }

    @MainActor static func show() async {
        do {
            guard let files = try ConfigComparison(active: configUrl, source: config.sourceText) else {
                ConfigReloadHUD.shared.show(title: "Loaded config matches the default", details: [configUrl.lastPathComponent], isError: false)
                return
            }
            defer { files.close() }
            if files.usesSnapshot {
                ConfigReloadHUD.shared.show(title: "Comparing the last loaded config",
                                            details: ["The file on disk has changed."], isError: false)
            }
            if let editor = codeLauncher(for: configUrl), await files.openEditor(editor) { return }
            let text = try await files.unifiedDiff()
            let alert = NSAlert()
            alert.messageText = "Default and loaded configuration"
            alert.informativeText = "− Default     + Loaded"
            let scroll = NSTextView.scrollableTextView()
            scroll.frame.size = NSSize(width: 720, height: 420)
            if let view = scroll.documentView as? NSTextView {
                view.isEditable = false
                view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
                view.string = text
            }
            alert.accessoryView = scroll
            alert.addButton(withTitle: "Close")
            alert.runModal()
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
