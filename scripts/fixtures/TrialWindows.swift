// Three independent NSWindows, plus a private on-disk stream of their actual AppKit frames.
// No user window receives an Accessibility request from this fixture.
import AppKit

let cli = Array(CommandLine.arguments.dropFirst())
if cli.count == 2, cli[0] == "--inventory" {
    let source = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let rows = source.compactMap { row -> [String: Any]? in
        guard row[kCGWindowLayer as String] as? Int == 0,
              let owner = row[kCGWindowOwnerPID as String] as? Int,
              let bounds = row[kCGWindowBounds as String] as? [String: Any],
              let id = row[kCGWindowNumber as String] as? Int else { return nil }
        return ["id": id, "pid": owner, "bounds": bounds]
    }
    let report: [String: Any] = ["frames": rows, "frontmost": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0]
    try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
        .write(to: URL(fileURLWithPath: cli[1]), options: .withoutOverwriting)
    exit(0)
}

guard let name = cli.first else { exit(2) }
let app = NSApplication.shared
let previous = NSWorkspace.shared.frontmostApplication
let isolated = ProcessInfo.processInfo.environment["AIRFRAME_TEST_RUN"] != nil
app.setActivationPolicy(isolated ? .accessory : .regular)
NSWindow.allowsAutomaticWindowTabbing = false
let windows: [NSWindow] = ["Browser A", "Browser B", "Editor"].enumerated().map { index, title in
    let window = NSWindow(contentRect: NSRect(x: 120 + 78 * index, y: 120 + 45 * index, width: 540, height: 320),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    // NSWindow can start on the currently active screen. Select the primary
    // display explicitly even if the user is working on a secondary monitor.
    if let primary = NSScreen.screens.first {
        let area = primary.visibleFrame
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2 + CGFloat(index * 28),
                                      y: area.midY - window.frame.height / 2 + CGFloat(index * 20)))
    }
    window.title = title
    window.identifier = NSUserInterfaceItemIdentifier(title)
    window.isReleasedWhenClosed = false
    window.tabbingMode = .disallowed
    window.backgroundColor = NSColor(srgbRed: 0.045 + CGFloat(index) * 0.035, green: 0.12, blue: 0.18, alpha: 1)
    let label = NSTextField(labelWithString: "Airframe   /   \(title)")
    label.font = .systemFont(ofSize: 24, weight: .medium)
    label.textColor = .white
    label.alignment = .center
    label.translatesAutoresizingMaskIntoConstraints = false
    let view = window.contentView!
    view.addSubview(label)
    NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                 label.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
    if isolated {
        // Keep real NSWindow and Accessibility behavior without ever becoming
        // frontmost, accepting clicks, or appearing in a regular app inventory.
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.collectionBehavior = [.managed, .ignoresCycle, .fullScreenPrimary]
        window.orderBack(nil)
    } else {
        window.makeKeyAndOrderFront(nil)
    }
    return window
}
let output = URL(fileURLWithPath: name)
FileManager.default.createFile(atPath: name, contents: nil, attributes: [.posixPermissions: 0o600])
let stream = try FileHandle(forWritingTo: output)

@MainActor
func report() {
    let height = NSScreen.screens.first?.frame.height ?? 0
    var items = [String: [CGFloat]]()
    for window in windows {
        let frame = window.frame
        items[String(window.windowNumber)] = [frame.minX, height - frame.maxY, frame.width, frame.height]
    }
    let record: [String: Any] = ["time": ProcessInfo.processInfo.systemUptime, "frames": items,
                                  "key": app.keyWindow?.windowNumber ?? -1]
    guard let line = try? JSONSerialization.data(withJSONObject: record, options: .sortedKeys) else { return }
    try? stream.write(contentsOf: line + Data([10]))
}

for event in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification] {
    _ = NotificationCenter.default.addObserver(forName: event, object: nil, queue: .main) { _ in
        MainActor.assumeIsolated { report() }
    }
}

signal(SIGTERM, SIG_IGN)
let quit = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
quit.setEventHandler {
    MainActor.assumeIsolated {
        if !isolated && app.isActive { previous?.activate() }
        app.terminate(nil)
    }
}
quit.resume()
DispatchQueue.main.async {
    if !isolated { app.activate() }
    report()
}
app.run()
