import AppKit

struct AgentTerminalDisplay: Equatable, Sendable {
    let id: String
    let bounds: CGRect

    init(id: String, bounds: CGRect) {
        self.id = id
        self.bounds = bounds
    }

    @MainActor init(_ monitor: MonitorInfo) {
        let screens = NSScreen.screens
        let index = monitor.monitorAppKitNsScreenScreensId - 1
        let uuid = screens.indices.contains(index) ? screens[index].airframeDisplayUUID : nil
        let rect = monitor.visibleRect
        self.init(
            id: uuid ?? "display:\(monitor.name):\(index)",
            bounds: CGRect(origin: rect.topLeftCorner.asCGPoint, size: rect.size),
        )
    }
}

/// A physical display keeps its size even if it is unplugged, reordered or
/// temporarily scaled. Displays of the same model can have different sizes.
struct AgentTerminalSizes: Sendable {
    private(set) var preferred: [String: CGSize] = [:]

    init() {}

    init(stored: Data?, legacy: Data?, main: AgentTerminalDisplay) {
        if let stored, let sizes = try? JSONDecoder().decode([String: CGSize].self, from: stored) {
            preferred = sizes.compactMapValues { AgentTerminalGeometry(preferred: $0).preferred }
        } else if let legacy, let old = try? JSONDecoder().decode(CGSize.self, from: legacy),
                  old.width <= main.bounds.width, old.height <= main.bounds.height {
            // The first trial had one preference. Never apply it to every display.
            preferred[main.id] = AgentTerminalGeometry(preferred: old).preferred
        }
    }

    func target(on display: AgentTerminalDisplay, settings: AgentTerminalConfig) -> CGRect {
        AgentTerminalGeometry(preferred: preferred[display.id]).target(on: display.bounds, settings: settings)
    }

    mutating func recordResize(to actual: CGSize, from displayed: CGSize, on display: AgentTerminalDisplay) -> Bool {
        var geometry = AgentTerminalGeometry(preferred: preferred[display.id])
        guard geometry.recordResize(to: actual, from: displayed) else { return false }
        preferred[display.id] = geometry.preferred
        return true
    }
}

/// All frames use AX coordinates: positive y points down from the primary display.
struct AgentTerminalGeometry: Sendable {
    private(set) var preferred: CGSize?

    init(preferred: CGSize? = nil) {
        if let preferred, Self.usable(preferred) { self.preferred = preferred }
    }

    private static func usable(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width >= 100 && size.height >= 60
    }

    func target(on screen: CGRect, settings: AgentTerminalConfig) -> CGRect {
        let desired = preferred ?? CGSize(
            width: screen.width * CGFloat(settings.widthPercent) / 100,
            height: screen.height * CGFloat(settings.heightPercent) / 100,
        )
        return Self.centered(desired, in: screen)
    }

    static func centered(_ size: CGSize, in screen: CGRect) -> CGRect {
        let width = min(screen.width, size.width.rounded())
        let height = min(screen.height, size.height.rounded())
        return CGRect(x: (screen.midX - width / 2).rounded(), y: (screen.midY - height / 2).rounded(),
                      width: width, height: height)
    }

    /// The centered frame may be clamped on a laptop. A resize of only one
    /// edge must not replace the other dimension with the temporary clamp.
    mutating func recordResize(to actual: CGSize, from displayed: CGSize) -> Bool {
        guard Self.usable(actual) else { return false }
        let changedWidth = abs(actual.width - displayed.width) >= 1
        let changedHeight = abs(actual.height - displayed.height) >= 1
        guard changedWidth || changedHeight else { return false }
        preferred = CGSize(width: changedWidth ? actual.width : (preferred?.width ?? actual.width),
                           height: changedHeight ? actual.height : (preferred?.height ?? actual.height))
        return true
    }

    static func zoom(_ full: CGRect, progress: Double) -> CGRect {
        if progress >= 1 { return full }
        let scale = 1 - 0.12 * pow(1 - max(0, progress), 3)
        return centered(CGSize(width: full.width * scale, height: full.height * scale), in: full)
    }
}

/// A dedicated Ghostty process owns the session. A PID or bundle ID alone
/// cannot distinguish an ordinary terminal after a restart or PID reuse.
struct AgentTerminalIdentity: Hashable, Codable, Sendable {
    static let bundleID = "com.mitchellh.ghostty"
    static let identifier = bundleID + ".quickTerminal"
    let pid: pid_t
    let launched: Date

    init?(pid: pid_t, launched: Date?, bundleID: String?) {
        guard pid > 1, let launched, bundleID == Self.bundleID else { return nil }
        self.pid = pid
        self.launched = launched
    }

    init?(_ app: NSRunningApplication) {
        guard !app.isTerminated else { return nil }
        self.init(pid: app.processIdentifier, launched: app.launchDate, bundleID: app.bundleIdentifier)
    }

    static func arguments(initial: CGSize, screen: CGSize) -> [String] {
        // Ghostty's centered size is primary axis, secondary axis. Its macOS
        // implementation chooses the longer display axis first.
        let landscape = screen.width >= screen.height
        let first = Int((landscape ? initial.width : initial.height).rounded())
        let second = Int((landscape ? initial.height : initial.width).rounded())
        return [
            "--initial-window=false", "--window-save-state=never", "--quit-after-last-window-closed=false",
            "--macos-hidden=always", "--quick-terminal-position=center", "--quick-terminal-screen=main",
            "--quick-terminal-size=\(first)px,\(second)px", "--quick-terminal-animation-duration=0",
            "--quick-terminal-autohide=false", "--quick-terminal-space-behavior=move",
            "--keybind=f20=toggle_quick_terminal",
            // On the alternate screen Ghostty cannot clear the inner TUI.
            // Forward ⌘K there so Herdr can clear just the focused pane.
            "--keybind=performable:super+k=clear_screen",
        ]
    }
}
