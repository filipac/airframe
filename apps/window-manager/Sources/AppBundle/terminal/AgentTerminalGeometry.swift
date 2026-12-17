import AppKit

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
struct AgentTerminalIdentity: Equatable, Codable, Sendable {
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
        ]
    }
}
