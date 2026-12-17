import AirframeProtocol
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
    /// Extra browsers by bundle ID or app name. Supported values include chromium, ardia and safari.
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
    /// Missing on legacy scenes. IDs may only be reused in the verified originating session.
    var sessionKey: String?
    var id: String { name }

    init(name: String, snapshot: Snapshot) {
        self.name = name
        sessionKey = snapshot.session?.key
        entries = snapshot.windows.map {
            Entry(windowId: $0.id, bundleId: $0.bundleId, title: $0.title, workspace: $0.workspace)
        }
    }

    struct Plan: Equatable {
        var commands: [[String]] = []
        var ambiguous = 0
        var missing = 0
        var skipped: String {
            var notes: [String] = []
            if ambiguous > 0 { notes.append("\(ambiguous) ambiguous") }
            if missing > 0 { notes.append("\(missing) unmatched") }
            return notes.isEmpty ? "" : " · skipped " + notes.joined(separator: ", ")
        }
    }

    /// Match in passes so a weak app-only candidate cannot take a later exact match. Every
    /// pass requires a unique match in *both* directions, including old scenes without a key.
    func plan(in snapshot: Snapshot) -> Plan {
        var windows = snapshot.windows
        var remaining = entries
        var plan = Plan()
        func match(_ predicate: (Entry, AWindow) -> Bool) {
            var next: [Entry] = []
            for entry in remaining {
                let matches = windows.indices.filter { predicate(entry, windows[$0]) }
                guard matches.count == 1, let index = matches.first,
                      remaining.filter({ predicate($0, windows[index]) }).count == 1
                else { next.append(entry); continue }
                let window = windows.remove(at: index)
                if window.workspace != entry.workspace {
                    plan.commands.append(["move-node-to-workspace", "--window-id", String(window.id), entry.workspace])
                }
            }
            remaining = next
        }
        if let sessionKey, sessionKey == snapshot.session?.key {
            match { $0.windowId == $1.id && $0.bundleId == $1.bundleId }
        }
        match { !$0.bundleId.isEmpty && $0.bundleId == $1.bundleId && !$0.title.isEmpty && $0.title == $1.title }
        match { !$0.bundleId.isEmpty && $0.bundleId == $1.bundleId }
        for entry in remaining {
            if windows.contains(where: { $0.bundleId == entry.bundleId }) { plan.ambiguous += 1 }
            else { plan.missing += 1 }
        }
        return plan
    }
}

// MARK: Home workspaces from the active config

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

    private struct JSONConfig: Decodable {
        enum CodingKeys: String, CodingKey { case rules = "on-window-detected" }
        let rules: [Rule]

        struct Rule: Decodable {
            enum CodingKeys: String, CodingKey { case conditions = "if", run }
            let assignment: HomeRule?

            init(from decoder: Decoder) throws {
                let row = try decoder.container(keyedBy: CodingKeys.self)
                guard let conditions = try? row.decode([String: String].self, forKey: .conditions),
                      !conditions.isEmpty, conditions.keys.allSatisfy({ ["app-id", "app-name-regex-substring"].contains($0) })
                else { assignment = nil; return }
                let commands = (try? row.decode([String].self, forKey: .run))
                    ?? (try? row.decode(String.self, forKey: .run)).map { [$0] } ?? []
                for command in commands {
                    let words = Store.tokenize(command)
                    guard words.first == "move-node-to-workspace" else { continue }
                    let names = words.dropFirst().filter { !$0.hasPrefix("--") }
                    guard names.count == 1, let name = names.first, !name.isEmpty,
                          name != "next", name != "prev" else { continue }
                    assignment = HomeRule(appId: conditions["app-id"],
                                          appNamePattern: conditions["app-name-regex-substring"], workspace: name)
                    return
                }
                assignment = nil
            }
        }
    }

    static func jsonRules(_ text: String) -> [HomeRule] {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let config = try? decoder.decode(JSONConfig.self, from: Data(text.utf8))
        return config?.rules.compactMap(\.assignment) ?? []
    }

    static func load(path: String) -> [HomeRule] {
        guard !path.isEmpty, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        if ["json", "json5"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()) { return jsonRules(text) }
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
