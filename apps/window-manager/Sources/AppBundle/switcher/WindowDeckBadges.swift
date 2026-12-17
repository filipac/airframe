import AppKit

/// Dock labels belong to applications. They are never added to window
/// snapshots, workspace history, logs or the MCP protocol.
enum WindowDeckBadge: Equatable, Sendable {
    case dot
    case count(String)
    case text(String)

    init?(_ raw: String?) {
        guard let label = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !label.isEmpty, label.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if ["•", "●", "∙", "·", "⬤", "🔴", "."].contains(label) {
            self = .dot
        } else if label.allSatisfy(\.isNumber) {
            self = .count(label)
        } else {
            self = .text(label)
        }
    }

    var caption: String? {
        switch self {
            case .dot: nil
            case .count(let value): value.count > 4 ? "9999+" : value
            case .text(let value): value.count > 4 ? String(value.prefix(3)) + "…" : value
        }
    }

    var accessibilityLabel: String {
        switch self {
            case .dot: "Notification dot"
            case .count(let value), .text(let value): "Dock badge \(value)"
        }
    }
}

struct WindowDeckBadges: Equatable, Sendable {
    struct Application: Sendable {
        let pid: pid_t
        let bundleID: String
        let url: URL
    }

    struct Item: Sendable {
        let url: URL
        let badge: WindowDeckBadge
    }

    private struct Key: Hashable, Sendable {
        let pid: pid_t
        let bundleID: String
    }

    private var values: [Key: WindowDeckBadge] = [:]

    init(applications: [Application] = [], items: [Item] = []) {
        guard !items.isEmpty else { return }
        // The Dock owns the AX elements, so their PID would identify the Dock.
        // Match the actual application URL, never a possibly shared display name.
        var byPath: [String: WindowDeckBadge] = [:]
        for item in items where item.url.isFileURL {
            byPath[item.url.standardizedFileURL.path] = item.badge
        }
        for app in applications where app.url.isFileURL {
            if let badge = byPath[app.url.standardizedFileURL.path] {
                values[Key(pid: app.pid, bundleID: app.bundleID)] = badge
            }
        }
    }

    subscript(pid: pid_t, bundleID: String) -> WindowDeckBadge? {
        values[Key(pid: pid, bundleID: bundleID)]
    }

    @concurrent static func read(for pids: Set<pid_t>) async -> Self {
        guard !pids.isEmpty, !Task.isCancelled, AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              !dock.isTerminated else { return Self() }
        let items = readItems(dock.processIdentifier)
        guard !Task.isCancelled, !items.isEmpty, !dock.isTerminated else { return Self() }
        let applications = pids.compactMap { pid -> Application? in
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                  let url = app.bundleURL else { return nil }
            return Application(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? "", url: url)
        }
        return Self(applications: applications, items: items)
    }

    /// Read only the Dock's app tiles. A missing label, Dock restart or
    /// inaccessible list results in an empty snapshot, clearing any stale badge.
    private static func readItems(_ pid: pid_t) -> [Item] {
        let deadline = ContinuousClock.now + .milliseconds(200)
        func ready(_ element: AXUIElement) -> Bool {
            !Task.isCancelled && ContinuousClock.now < deadline &&
                AXUIElementSetMessagingTimeout(element, 0.06) == .success
        }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            var value: CFTypeRef?
            guard ready(element),
                  unsafe AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
                  let list = value as? [AXUIElement] else { return [] }
            return list
        }

        let attributes = [kAXSubroleAttribute, kAXURLAttribute, "AXStatusLabel"] as CFArray
        var results: [Item] = []
        for list in children(AXUIElementCreateApplication(pid)) {
            var role: CFTypeRef?
            guard ready(list),
                  unsafe AXUIElementCopyAttributeValue(list, kAXRoleAttribute as CFString, &role) == .success,
                  role as? String == kAXListRole else { continue }
            for tile in children(list) {
                guard ready(tile) else { return results }
                var response: CFArray?
                guard unsafe AXUIElementCopyMultipleAttributeValues(tile, attributes, [], &response) == .success,
                      let values = response as? [Any], values.count == 3,
                      values[0] as? String == kAXApplicationDockItemSubrole,
                      let url = values[1] as? URL,
                      let badge = WindowDeckBadge(values[2] as? String) else { continue }
                results.append(Item(url: url, badge: badge))
            }
        }
        return results
    }
}
