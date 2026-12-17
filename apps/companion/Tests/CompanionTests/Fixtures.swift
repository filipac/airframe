import AirframeProtocol
import Foundation
import os
@testable import aerospace_companion

enum Fixtures {
    static let legacy = ManagerSession.aerospace(pid: 70)
    static let instance = UUID()
    static let airframe = ManagerSession.airframe(pid: 71, instance: instance)

    static func desktop(zoomed: Bool = true, revision: UInt64 = 10,
                        role: ManagerStatus.Role = .managing, instance: UUID = instance) -> DesktopSnapshot {
        var state = DesktopSnapshot(status: ManagerStatus(instance: instance, role: role))
        state.revision = revision
        state.monitors = [.init(id: 1, name: "Studio Display", screenIndex: 1, isMain: true)]
        state.focusedMonitor = 1
        state.focusedWindow = 22
        state.mode = "main"
        state.modes = ["main", "resize"]
        state.workspaces = [
            .init(name: "C", monitor: 1, focused: true, visible: true, layout: "h_tiles",
                  groups: [.init(windows: [21, 22], recent: 22, layout: "v_accordion", weight: 55),
                           .init(windows: [23], recent: 23, layout: "window", weight: 45)],
                  activeGroup: 0, zoomed: zoomed),
            .init(name: "Notes", monitor: 1, focused: false, visible: false, layout: "h_tiles",
                  groups: [], activeGroup: nil, zoomed: false),
        ]
        state.windows = [
            .init(id: 21, nativeId: 1021, pid: 101, app: "Helium", bundleId: "net.imput.helium",
                  title: "Architecture", workspace: "C", layout: "v_accordion", fullscreen: false, suppressedByZoom: false),
            .init(id: 22, nativeId: 1022, pid: 101, app: "Helium", bundleId: "net.imput.helium",
                  title: "Design review", workspace: "C", layout: "v_accordion", fullscreen: false, suppressedByZoom: false),
            .init(id: 23, nativeId: nil, pid: 102, app: "Code", bundleId: "com.microsoft.VSCodeInsiders",
                  title: "Workspace.swift", workspace: "C", layout: "h_tiles", fullscreen: false, suppressedByZoom: zoomed),
        ]
        return state
    }

    static func reply(_ text: String, exit: Int32 = 0) -> ManagerReply {
        ManagerReply(exitCode: exit, stdout: text, stderr: exit == 0 ? "" : "invalid format")
    }

    static func airframeClient(_ desktop: DesktopSnapshot = desktop()) -> ManagerClient {
        let response = String(decoding: try! JSONEncoder().encode(desktop), as: UTF8.self)
        return ManagerClient(detect: { .connected(airframe) }, send: { _, args in
            args == ["snapshot", "--json"] ? reply(response) : reply("")
        }, onScreen: { [] })
    }

    static func legacyReply(_ args: [String], modern: Bool = true) -> ManagerReply {
        let focused = args.contains("--focused")
        switch args.first {
        case "list-monitors":
            return reply(#"[{"monitor-id":1,"monitor-name":"Studio Display","monitor-appkit-nsscreen-screens-id":1,"monitor-is-main":true}]"#)
        case "list-workspaces":
            return reply(#"[{"workspace":"C","monitor-id":1,"workspace-is-focused":true,"workspace-is-visible":true,"workspace-root-container-layout":"h_tiles"}]"#)
        case "list-windows" where focused:
            return reply(#"[{"window-id":22}]"#)
        case "list-windows":
            if args.last?.contains("window-id-native") == true {
                guard modern else { return reply("", exit: 1) }
                return reply("""
                [
                    {"window-id":21,"window-id-native":1021,"app-name":"Helium","app-bundle-id":"net.imput.helium","window-title":"Architecture","workspace":"C"},
                    {"window-id":22,"window-id-native":1022,"app-name":"Helium","app-bundle-id":"net.imput.helium","window-title":"Design review","workspace":"C"},
                    {"window-id":23,"window-id-native":1023,"app-name":"Code","app-bundle-id":"com.microsoft.VSCodeInsiders","workspace":"C","window-layout":"macos_native_minimized"}
                ]
                """)
            }
            return reply(#"[{"window-id":22,"app-name":"Helium","workspace":"C"}]"#)
        case "list-modes":
            return reply(args.contains("--current") ? "main\n" : "main\nresize\n")
        default: return reply("")
        }
    }

    static func legacyClient() -> ManagerClient {
        ManagerClient(detect: { .connected(legacy) }, send: { _, args in legacyReply(args) }, onScreen: { nil })
    }
}

/// A script of manager probes with a recording transport for races, legacy parallel reads
/// and counting writes. The final probe repeats until the test changes it.
final class Script: Sendable {
    private struct State {
        var selections: [ManagerSelection]
        var requests: [(ManagerSession, [String])] = []
    }
    private let state: OSAllocatedUnfairLock<State>
    init(_ selections: ManagerSelection...) {
        state = OSAllocatedUnfairLock(initialState: State(selections: selections))
    }
    var requests: [(ManagerSession, [String])] { state.withLock { $0.requests } }
    func client(_ reply: @escaping @Sendable (ManagerSession, [String]) throws -> ManagerReply) -> ManagerClient {
        ManagerClient(detect: { [self] in
            state.withLock { $0.selections.count > 1 ? $0.selections.removeFirst() : $0.selections[0] }
        }, send: { [self] session, args in
            state.withLock { $0.requests.append((session, args)) }
            return try reply(session, args)
        }, onScreen: { [1022] })
    }
}
