import CoreGraphics
import Foundation

struct AWindow: Identifiable, Equatable {
    /// AeroSpace's id for the window: what its commands take.
    let id: Int
    /// The macOS window id (CGWindowID), for anything that talks to the system: previews, on-screen
    /// checks, browser scripting. Older AeroSpace builds use one number for both.
    let nativeId: Int
    let app: String
    let bundleId: String
    let title: String
    let workspace: String
    let layout: String
    let fullscreen: Bool

    var isFloating: Bool { layout == "floating" }
}

struct AWorkspace: Identifiable, Equatable {
    let name: String
    let monitorId: Int
    let focused: Bool
    let visible: Bool
    let rootLayout: String
    var id: String { name }
}

struct AMonitor: Identifiable, Equatable {
    let id: Int
    let name: String
    /// 1-based index into NSScreen.screens
    let screenIndex: Int
    let isMain: Bool
}

struct Snapshot: Equatable {
    var monitors: [AMonitor] = []
    var workspaces: [AWorkspace] = []
    var windows: [AWindow] = []
    var focusedWindowId: Int?
    var focusedMonitorId: Int?
    var mode: String = "main"
    var modes: [String] = []
    /// How many windows AeroSpace reported that were dropped as background tabs.
    var hiddenTabs = 0

    var focusedWindow: AWindow? { windows.first { $0.id == focusedWindowId } }
    var focusedWorkspace: AWorkspace? { workspaces.first { $0.focused } }
    func windows(in workspace: String) -> [AWindow] { windows.filter { $0.workspace == workspace } }
}

/// Thin wrapper around the `aerospace` CLI (one round-trip is ~15ms).
enum Aero {
    struct Result {
        let status: Int32
        let out: String
        let err: String
        var ok: Bool { status == 0 }
    }

    /// AeroSpace tracks every native macOS tab it has seen as its own window (upstream issue #68).
    /// When true, those background tabs are dropped from the snapshot. Set from the user's config.
    static var hidesBackgroundTabs = true

    /// Ids of the windows the window server currently draws. AeroSpace keeps windows of hidden workspaces
    /// on screen (parked in a corner), so the only tracked windows missing here are background tabs, plus
    /// minimized, hidden-app and native-fullscreen windows, which AeroSpace labels and callers exempt.
    private static func onScreenWindowIds() -> Set<Int>? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        return Set(list.compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    /// Whether this AeroSpace reports `%{window-id-native}` (builds with native tab support, where
    /// `%{window-id}` is AeroSpace's own counter). Unknown until the first query.
    private static var reportsNativeIds: Bool?
    private static let windowFormat =
        "%{window-id} %{app-name} %{app-bundle-id} %{window-title} %{workspace} %{window-layout} %{window-is-fullscreen}"

    static let binary: String = {
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/run/current-system/sw/bin"]
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in dirs {
            let path = dir + "/aerospace"
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/opt/homebrew/bin/aerospace"
    }()

    @discardableResult
    static func run(_ args: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch {
            return Result(status: 127, out: "", err: "Cannot run \(binary): \(error.localizedDescription)")
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(
            status: process.terminationStatus,
            out: String(decoding: outData, as: UTF8.self),
            err: String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func rows(_ result: Result?) -> [[String: Any]] {
        guard let result, result.ok, let data = result.out.data(using: .utf8) else { return [] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }

    /// Reads the whole AeroSpace state, all queries in parallel.
    static func fetch() -> Snapshot {
        let queries: [[String]] = [
            ["list-monitors", "--json", "--format",
             "%{monitor-id} %{monitor-name} %{monitor-appkit-nsscreen-screens-id} %{monitor-is-main}"],
            ["list-monitors", "--focused", "--json"],
            ["list-workspaces", "--all", "--json", "--format",
             "%{workspace} %{monitor-id} %{workspace-is-focused} %{workspace-is-visible} %{workspace-root-container-layout}"],
            ["list-windows", "--all", "--json", "--format",
             reportsNativeIds == false ? windowFormat : windowFormat + " %{window-id-native}"],
            ["list-windows", "--focused", "--json"],
            ["list-modes", "--current"],
            ["list-modes"],
        ]
        var results = [Result?](repeating: nil, count: queries.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: queries.count) { i in
            let result = run(queries[i])
            lock.lock(); results[i] = result; lock.unlock()
        }

        var snap = Snapshot()
        snap.monitors = rows(results[0]).compactMap { row in
            guard let id = row["monitor-id"] as? Int else { return nil }
            return AMonitor(
                id: id,
                name: row["monitor-name"] as? String ?? "Monitor \(id)",
                screenIndex: row["monitor-appkit-nsscreen-screens-id"] as? Int ?? 0,
                isMain: row["monitor-is-main"] as? Bool ?? false
            )
        }.sorted { $0.id < $1.id }
        snap.focusedMonitorId = rows(results[1]).first?["monitor-id"] as? Int
        snap.workspaces = rows(results[2]).compactMap { row in
            guard let name = row["workspace"] as? String else { return nil }
            return AWorkspace(
                name: name,
                monitorId: row["monitor-id"] as? Int ?? 0,
                focused: row["workspace-is-focused"] as? Bool ?? false,
                visible: row["workspace-is-visible"] as? Bool ?? false,
                rootLayout: row["workspace-root-container-layout"] as? String ?? ""
            )
        }
        if reportsNativeIds == nil {
            // An older AeroSpace rejects the unknown variable; ask again the old way and remember.
            reportsNativeIds = results[3]?.ok == true
            if reportsNativeIds == false {
                results[3] = run(["list-windows", "--all", "--json", "--format", windowFormat])
            }
        }
        // A failed query means AeroSpace is restarting, possibly into a different build: detect again next time.
        if results[3]?.ok != true { reportsNativeIds = nil }
        snap.windows = rows(results[3]).compactMap { row in
            guard let id = row["window-id"] as? Int else { return nil }
            return AWindow(
                id: id,
                nativeId: row["window-id-native"] as? Int ?? id,
                app: row["app-name"] as? String ?? "?",
                bundleId: row["app-bundle-id"] as? String ?? "",
                title: row["window-title"] as? String ?? "",
                workspace: row["workspace"] as? String ?? "",
                layout: row["window-layout"] as? String ?? "",
                fullscreen: row["window-is-fullscreen"] as? Bool ?? false
            )
        }.sorted { ($0.app.lowercased(), $0.id) < ($1.app.lowercased(), $1.id) }
        if hidesBackgroundTabs, let onScreen = onScreenWindowIds(), !onScreen.isEmpty {
            let before = snap.windows.count
            snap.windows.removeAll { !onScreen.contains($0.nativeId) && !$0.layout.hasPrefix("macos_native") }
            snap.hiddenTabs = before - snap.windows.count
        }
        snap.focusedWindowId = rows(results[4]).first?["window-id"] as? Int
        if let mode = results[5], mode.ok {
            snap.mode = mode.out.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let modes = results[6], modes.ok {
            snap.modes = modes.out.split(separator: "\n").map(String.init)
        }
        return snap
    }
}
