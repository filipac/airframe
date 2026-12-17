import AppKit
import ApplicationServices

// MARK: User config

/// An app in the launcher: `space` then `key` focuses its window, or launches it when it is not running.
struct AppEntry: Codable, Equatable, Identifiable {
    var key: String
    /// App name as AeroSpace reports it, also used for `open -a`.
    var name: String
    var bundleId: String?
    /// Extra arguments passed to the app when launching.
    var args: [String]?
    var id: String { key + name }
}

/// A user-defined button: either a shell command or an aerospace command.
struct CustomCommand: Codable, Equatable {
    var title: String
    /// e.g. "i", "shift-i", "cmd-k". Overrides a built-in key when they collide.
    var key: String?
    var shell: String?
    var aerospace: String?
    /// Close the overlay when run. Defaults to true for shell, false for aerospace.
    var close: Bool?
}

struct Config: Codable, Equatable {
    var apps: [AppEntry]?
    var commands: [CustomCommand]?
    /// Set to false to list background tabs of native macOS tab groups as separate windows again.
    var hideBackgroundTabs: Bool?
    /// Set to false to leave the pointer where it is when the overlay opens.
    var moveMouse: Bool?
    /// Set to false to hide the Spark unread-mail widget.
    var mail: Bool?
    /// Set to false to hide the lemon-money earnings widget.
    var lemon: Bool?
    /// Google account to open interview Meet links with (added as `?authuser=`).
    var lemonAuthUser: String?
    /// Account addresses whose mail the widget leaves out, e.g. ["someone@example.com"].
    var mailIgnore: [String]?
    /// Extra browsers for browser mode: bundle id → "chromium" or "safari".
    var browsers: [String: String]?

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/aerospace-companion/config.json")

    /// Returns the config and, when the file exists but cannot be parsed, why.
    static func load() -> (Config, String?) {
        guard let data = try? Data(contentsOf: url) else { return (Config(), nil) }
        do { return (try JSONDecoder().decode(Config.self, from: data), nil) } catch {
            return (Config(), "config.json: \(error.localizedDescription)")
        }
    }
}

// MARK: Scenes

/// A saved arrangement: which window lives on which workspace.
struct Scene: Codable, Equatable, Identifiable {
    struct Entry: Codable, Equatable {
        var windowId: Int
        var bundleId: String
        var title: String
        var workspace: String
    }

    var name: String
    var entries: [Entry]
    var id: String { name }

    init(name: String, snapshot: Snapshot) {
        self.name = name
        entries = snapshot.windows.map {
            Entry(windowId: $0.id, bundleId: $0.bundleId, title: $0.title, workspace: $0.workspace)
        }
    }

    /// Commands that put today's windows back where the scene had them. Windows are matched by id,
    /// then by app and title, then by app alone, so a scene survives app restarts.
    func restoreCommands(in snapshot: Snapshot) -> [[String]] {
        var unused = snapshot.windows
        var commands: [[String]] = []
        func take(_ match: (AWindow) -> Bool) -> AWindow? {
            guard let index = unused.firstIndex(where: match) else { return nil }
            return unused.remove(at: index)
        }
        var remaining: [Entry] = []
        var placed: [(AWindow, String)] = []
        for entry in entries {
            if let window = take({ $0.id == entry.windowId && $0.bundleId == entry.bundleId }) {
                placed.append((window, entry.workspace))
            } else { remaining.append(entry) }
        }
        var loose: [Entry] = []
        for entry in remaining {
            if let window = take({ $0.bundleId == entry.bundleId && $0.title == entry.title }) {
                placed.append((window, entry.workspace))
            } else { loose.append(entry) }
        }
        for entry in loose {
            if let window = take({ $0.bundleId == entry.bundleId }) { placed.append((window, entry.workspace)) }
        }
        for (window, workspace) in placed where window.workspace != workspace {
            commands.append(["move-node-to-workspace", "--window-id", String(window.id), workspace])
        }
        return commands
    }
}

// MARK: Home workspaces from the AeroSpace config

/// The `[[on-window-detected]]` rules that send an app to a workspace, used by "Tidy windows".
struct HomeRule {
    var appId: String?
    var appNamePattern: String?
    var workspace: String

    func matches(_ window: AWindow) -> Bool {
        if let appId, appId != window.bundleId { return false }
        if let appNamePattern,
           window.app.range(of: appNamePattern, options: [.regularExpression, .caseInsensitive]) == nil {
            return false
        }
        return appId != nil || appNamePattern != nil
    }

    static func load() -> [HomeRule] {
        let path = Aero.run(["config", "--config-path"]).out.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var rules: [HomeRule] = []
        var block: [String]?
        func finish() {
            guard let lines = block else { return }
            block = nil
            let body = lines.joined(separator: "\n")
            func value(_ key: String) -> String? {
                let pattern = NSRegularExpression.escapedPattern(for: key) + #"\s*=\s*["']([^"']+)["']"#
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
                      let range = Range(match.range(at: 1), in: body) else { return nil }
                return String(body[range])
            }
            // Rules with conditions this parser does not model are skipped rather than half-applied.
            let conditions = lines.compactMap { line -> String? in
                guard line.hasPrefix("if.") else { return nil }
                return line.split(separator: "=").first.map { $0.trimmingCharacters(in: .whitespaces) }
            }
            guard conditions.allSatisfy({ $0 == "if.app-id" || $0 == "if.app-name-regex-substring" }) else { return }
            let target = #"move-node-to-workspace(?:\s+--[\w-]+)*\s+([^\s'",\]]+)"#
            guard let regex = try? NSRegularExpression(pattern: target),
                  let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
                  let range = Range(match.range(at: 1), in: body) else { return }
            rules.append(HomeRule(appId: value("if.app-id"),
                                  appNamePattern: value("if.app-name-regex-substring"),
                                  workspace: String(body[range])))
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            if line == "[[on-window-detected]]" { finish(); block = [] }
            else if line.hasPrefix("[") && block != nil && !line.contains("=") { finish() }
            else { block?.append(line) }
        }
        finish()
        return rules
    }
}

// MARK: Dock badges

/// Unread counts as shown on Dock icons, read through the Accessibility API.
/// Without the Accessibility permission this returns nothing and badges are simply not shown.
enum Badges {
    static var permitted: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    /// Bundle id → badge text.
    static func fetch() -> [String: String] {
        guard permitted, let dock = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        var badges: [String: String] = [:]
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        for list in attribute(app, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            for item in attribute(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                guard let label = attribute(item, "AXStatusLabel") as? String, !label.isEmpty,
                      let url = attribute(item, kAXURLAttribute) as? URL,
                      let bundleId = Bundle(url: url)?.bundleIdentifier else { continue }
                badges[bundleId] = label
            }
        }
        return badges
    }
}

// MARK: Focus history

/// Follows `aerospace subscribe focus-changed` so the overlay knows the most recently used windows.
final class FocusHistory {
    private var process: Process?
    private var buffer = Data()
    private let onFocus: (Int) -> Void

    init(onFocus: @escaping (Int) -> Void) {
        self.onFocus = onFocus
        start()
    }

    private func start() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Aero.binary)
        process.arguments = ["subscribe", "focus-changed"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            DispatchQueue.main.async { self?.consume(data) }
        }
        // AeroSpace restarting ends the stream; reconnect after a pause.
        process.terminationHandler = { [weak self] _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.start() }
        }
        do { try process.run(); self.process = process } catch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.start() }
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            if let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
               let id = event["windowId"] as? Int {
                onFocus(id)
            }
        }
    }

    /// Ends the subscription for good (no reconnect).
    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }

    deinit { stop() }
}
