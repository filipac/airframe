import AirframeProtocol
import Foundation
import Testing
@testable import WorkspaceSwitcherCore

@Suite struct SessionTests {
    private func temporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func executable(_ url: URL, script: String) throws {
        try ("#!/bin/sh\n" + script).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    @Test func invalidOverrideNeverFallsBackToAeroSpace() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let plainFile = root.appendingPathComponent("not-executable")
        try Data().write(to: plainFile)
        for override in ["", "relative", root.path, plainFile.path, root.appendingPathComponent("absent").path] {
            #expect(AeroSpaceCLI.resolvePath(environment: ["AIRFRAME_CLI": override]) == nil)
        }
    }

    @Test func customOverrideUsesOnlyThatBinaryForQueriesAndActivation() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let cli = root.appendingPathComponent("user supplied CLI")
        try executable(cli, script: #"""
            printf '%s\n' "$*" >> "$(dirname "$0")/calls.log"
            case "$1 $2" in
                "list-workspaces --all") printf 'C\nDev tools\n' ;;
                "list-workspaces --focused") printf 'C\n' ;;
                "list-workspaces --monitor") printf 'C\nDev tools\n' ;;
                "list-windows --all") printf 'Browser\t\tC\nEditor\tTab\tTitle\tDev tools\n' ;;
                "workspace Dev tools") test "$#" -eq 2 ;;
                *) exit 1 ;;
            esac
            """#)
        let session = try WorkspaceSession.load(environment: ["AIRFRAME_CLI": cli.path], executable: nil) { _, _, _ in
            throw LocalClient.Failure.offline
        }
        #expect(session.workspaces.map(\.name) == ["C", "Dev tools"])
        #expect(session.workspaces.map(\.isVisible) == [true, true])
        #expect(session.workspaces.map(\.isFocused) == [true, false])
        #expect(session.workspaces.first?.windows.first?.title == "")
        #expect(session.workspaces.last?.windows.first?.title == "Tab\tTitle")
        try session.activate("Dev tools")
        let log = try String(contentsOf: root.appendingPathComponent("calls.log"), encoding: .utf8)
        #expect(log.split(separator: "\n").map(String.init) == [
            "list-workspaces --all", "list-workspaces --focused", "list-workspaces --monitor all --visible",
            "list-windows --all --format %{app-name}\t%{window-title}\t%{workspace}", "workspace Dev tools",
        ])
    }

    @Test func bundledHelperUsesOneSnapshotAndPinsSelectionToThatProcess() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let macos = root.appendingPathComponent("Airframe.app/Contents/MacOS")
        let bin = root.appendingPathComponent("Airframe.app/Contents/Resources/bin")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["airframe", "aerospace-workspace-switcher"] {
            try executable(macos.appendingPathComponent(name), script: "exit 1")
            try FileManager.default.createSymbolicLink(atPath: bin.appendingPathComponent(name).path, withDestinationPath: "../../MacOS/\(name)")
        }
        let environment = ["AIRFRAME_CLI": bin.appendingPathComponent("airframe").path]
        let helper = bin.appendingPathComponent("aerospace-workspace-switcher")
        let instance = UUID()
        var snapshot = DesktopSnapshot(status: .init(instance: instance, role: .managing))
        let groups: [DesktopSnapshot.Group] = [
            .init(windows: [1, 2], recent: 2, layout: "v_tiles", weight: 1),
            .init(windows: [3], recent: 3, layout: "window", weight: 1),
        ]
        snapshot.workspaces = [
            .init(name: "C", monitor: 1, focused: true, visible: true, layout: "h_tiles",
                  groups: groups, activeGroup: 1, zoomed: true),
            .init(name: "Other", monitor: 1, focused: false, visible: false, layout: "h_tiles",
                  groups: [], activeGroup: nil, zoomed: false),
        ]
        snapshot.windows = [
            .init(id: 1, nativeId: nil, pid: 7, app: "Browser", bundleId: "", title: "Hidden\tTab\nDetails",
                  workspace: "C", layout: "tiling", fullscreen: false, suppressedByZoom: true),
        ]
        let json = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        let session = try WorkspaceSession.load(environment: environment, executable: helper) { args, pid, expected in
            if args == ["snapshot", "--json"] {
                #expect(pid == nil && expected == nil)
                return (42, ManagerReply(exitCode: 0, stdout: json, stderr: ""))
            }
            #expect(args == ["workspace", "Other"])
            #expect(pid == 42)
            #expect(expected == instance)
            throw LocalClient.Failure.restarted
        }
        #expect(session.workspaces.map(\.name) == ["C", "Other"])
        #expect(session.workspaces.first?.zoomedGroup == "2/2")
        #expect(session.workspaces.first?.windows.first?.title == "Hidden\tTab\nDetails")
        #expect(WorkspaceFilter.search(session.workspaces, query: "details").first?.name == "C")
        #expect(throws: LocalClient.Failure.restarted) { try session.activate("Other") }
        #expect(throws: LocalClient.Failure.malformed) { try session.activate("unknown") }

        let observer = DesktopSnapshot(status: .init(instance: UUID(), role: .observing))
        let invalid = String(decoding: try JSONEncoder().encode(observer), as: UTF8.self)
        #expect(throws: LocalClient.Failure.rejected("Airframe is not managing workspaces")) {
            _ = try WorkspaceSession.load(environment: environment, executable: helper) { _, _, _ in
                (42, ManagerReply(exitCode: 0, stdout: invalid, stderr: ""))
            }
        }
    }

    @Test func cliDrainsLargeOutputAndRejectsFailedCommands() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let binary = root.appendingPathComponent("fixture")
        try executable(binary, script: #"""
            if [ "$1" = large ]; then
                /usr/bin/awk 'BEGIN { for (i = 0; i < 200000; i++) printf "a" }'
            else
                echo "Not a valid response"
                exit 2
            fi
            """#)
        let cli = AeroSpaceCLI(binaryPath: binary.path)
        #expect(cli.runCommand(["large"])?.count == 200000)
        #expect(cli.runCommand(["failed"]) == nil)
    }
}
