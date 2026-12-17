@testable import AppBundle
import AirframeProtocol
import Common
import Foundation
import Testing

private func snapshot(
    instance: UUID = UUID(), revision: UInt64 = 10, desk: String = "Work",
    role: ManagerStatus.Role = .managing, suspended: Bool = false,
) -> DesktopSnapshot {
    var state = DesktopSnapshot(status: ManagerStatus(instance: instance, role: role))
    state.revision = revision
    state.focusedWindow = 22
    state.desks = .init(active: desk, names: ["Work", "Home"], display: "Studio", desktopCount: 2, linked: true, suspended: suspended)
    state.monitors = [.init(id: 1, name: "Studio", screenIndex: 1, isMain: true)]
    state.workspaces = [
        .init(name: "C", monitor: 1, focused: true, visible: true, layout: "h_tiles",
              groups: [.init(windows: [21, 22], recent: 22, layout: "v_accordion", weight: 55),
                       .init(windows: [23], recent: 23, layout: "window", weight: 45)], activeGroup: 0, zoomed: true),
        .init(name: "Mail", monitor: 1, focused: false, visible: false, layout: "h_tiles",
              groups: [], activeGroup: nil, zoomed: false),
    ]
    state.windows = [
        member(21), member(22), member(23, pid: 73, app: "Code", parked: true),
        member(24, pid: 82, app: "Mail", workspace: "Mail"),
    ]
    return state
}

private func member(
    _ id: UInt64, pid: Int32 = 71, app: String = "Browser", workspace: String = "C",
    native: UInt32? = nil, parked: Bool = false, bundleID: String? = nil,
) -> DesktopSnapshot.ClientWindow {
    .init(id: id, nativeId: native, pid: pid, app: app, bundleId: bundleID ?? ("test." + app), title: "Window \(id)",
          workspace: workspace, layout: "h_tiles", fullscreen: false, suppressedByZoom: parked)
}

struct WindowDeckInventoryTest {
    @Test func defaultScopeKeepsTheFocusedWorkspaceAndOnlyVerifiedWindowlessApps() {
        var list = WindowDeckInventory()
        list.update(snapshot())
        let apps = [
            WindowDeckApplication(pid: 82, bundleID: "test.Mail", name: "Mail", windowless: true),
            WindowDeckApplication(pid: 83, bundleID: "test.OtherDesk", name: "Other Desk"),
            WindowDeckApplication(pid: 95, bundleID: "com.spotify.client", name: "Spotify", windowless: true),
        ]
        let local = list.entries(runningApps: apps)
        #expect(local.compactMap(\.windowID) == [22, 21, 23])
        #expect(local.filter(\.isApp).map(\.applicationName) == ["Spotify"])
        #expect(local.contains { $0.isParked })
        #expect(list.context(.workspace) == "Work  ·  Workspace C")
        #expect(list.context(.all) == "All Windows")
        var state = snapshot()
        state.focusedWindow = nil
        state.workspaces = []
        list.update(state)
        #expect(list.entries().isEmpty)
    }

    @Test func currentDeskIncludesEveryDisplayAndHiddenWorkspaceButNoOtherDesk() throws {
        var current = snapshot()
        current.monitors.append(.init(id: 2, name: "Laptop", screenIndex: 2, isMain: false))
        current.workspaces.append(.init(name: "Z", monitor: 2, focused: false, visible: true, layout: "h_tiles",
                                        groups: [], activeGroup: nil, zoomed: false))
        current.windows.append(member(25, pid: 83, app: "Terminal", workspace: "Z"))
        var list = WindowDeckInventory()
        list.update(current)
        let other = WindowDeckEntry(
            id: "window-55", title: "Personal", applicationName: "Chat", bundleID: "test.Chat", pid: 89,
            workspace: "Z", group: nil, displayName: "Laptop", isApp: false, isFocused: false, isParked: false,
            windowID: 55, desk: "Home",
        )
        let apps = [
            WindowDeckApplication(pid: 88, bundleID: "test.Unknown", name: "Unknown"),
            WindowDeckApplication(pid: 89, bundleID: "test.Chat", name: "Chat", windowless: true),
            WindowDeckApplication(pid: 91, bundleID: "test.Spotify", name: "Spotify", windowless: true),
        ]
        let entries = list.entries(runningApps: apps, settings: .init(scope: .desk), otherDesks: [other])
        #expect(list.context(.desk) == "Work  ·  All workspaces")
        #expect(entries.compactMap(\.windowID) == [22, 21, 23, 24, 25])
        #expect(entries.filter(\.isApp).map(\.applicationName) == ["Spotify"])
        #expect(entries.first?.group == "Group 1")
        #expect(entries.first { $0.windowID == 23 }?.isParked == true)
        let target = try #require(entries.first { $0.windowID == 25 })
        #expect(target.displayName == "Laptop")
        #expect(WindowDeckTarget(entry: target, snapshot: current).otherDesk == nil)
        #expect(list.entries(otherDesks: [other]).compactMap(\.windowID) == [22, 21, 23])
        #expect(list.entries(settings: .init(scope: .all), otherDesks: [other]).last == other)
    }

    @Test func deskWithoutNativeLinksOrFocusedWindowStillListsEveryWorkspace() {
        var current = snapshot()
        current.desks = nil
        current.focusedWindow = nil
        current.workspaces = []
        var list = WindowDeckInventory()
        list.update(current)
        #expect(list.context(.desk) == "All workspaces")
        #expect(list.entries().isEmpty)
        #expect(list.entries(settings: .init(scope: .desk)).compactMap(\.windowID) == [21, 22, 23, 24])
    }

    @Test func allWindowsIncludesTheSameWorkspaceOnOtherDesksAndValidatesBothEnds() throws {
        var list = WindowDeckInventory()
        let current = snapshot()
        list.update(current)
        let other = WindowDeckEntry(
            id: "window-55", title: "Work in progress", applicationName: "Editor", bundleID: "test.Editor", pid: 89,
            workspace: "C", group: nil, displayName: nil, isApp: false, isFocused: false, isParked: false,
            windowID: 55, desk: "Home",
        )
        let running = WindowDeckApplication(pid: 89, bundleID: "test.Editor", name: "Editor")
        #expect(!list.entries(runningApps: [running], otherDesks: [other]).contains(other))
        let all = list.entries(runningApps: [running], settings: .init(scope: .all), otherDesks: [other, other])
        #expect(all.compactMap(\.windowID) == [22, 21, 23, 24, 55])
        #expect(!all.contains { $0.isApp })
        let target = WindowDeckTarget(entry: other, snapshot: current)
        #expect(target.otherDesk == "Home")
        #expect(target.canSwitch(in: current, known: [other]))
        #expect(!target.canSwitch(in: current, known: []))
        #expect(!target.canSwitch(in: snapshot(), known: [other]))
        #expect(!target.isValid(in: current))
        var arrived = snapshot(instance: current.status.instance, desk: "Home")
        #expect(!target.isValid(in: arrived))
        arrived.windows.append(member(55, pid: 89, app: "Editor"))
        #expect(target.isValid(in: arrived))
        #expect(!target.canSwitch(in: arrived, known: [other]))
    }

    @Test func includesParkedGroupsAndHiddenWorkspacesWithoutDependingOnNativeIDs() throws {
        var list = WindowDeckInventory()
        list.update(snapshot())
        let items = list.entries(settings: .init(scope: .all))
        #expect(items.compactMap(\.windowID) == [22, 21, 23, 24])
        #expect(items.first?.isFocused == true && items.first?.group == "Group 1")
        let editor = try #require(items.first { $0.windowID == 23 })
        #expect(editor.group == "Group 2" && editor.isParked)
        #expect(editor.workspace == "C" && editor.displayName == "Studio")
        #expect(items.last?.workspace == "Mail")
    }

    @Test func mruSurvivesNativeTabRebindingAndIgnoresStaleSnapshots() {
        var list = WindowDeckInventory()
        var state = snapshot()
        let old = state
        list.update(state)
        state.revision += 1
        state.focusedWindow = 23
        list.update(state)
        state.revision += 1
        state.windows[1] = member(22, native: 820)
        list.update(state)
        list.update(old)
        #expect(list.recent == [23, 22])
        state.revision += 1
        state.windows.removeAll { $0.id == 22 }
        list.update(state)
        #expect(list.recent == [23])
        list.update(snapshot(revision: 1))
        #expect(list.recent == [22])
    }

    @Test func hiddenWindowlessAppsCanStillHaveRealWindowRows() {
        var list = WindowDeckInventory()
        list.update(snapshot())
        var settings = WindowDeckConfig()
        settings.hideWindowlessApps = ["24 hour wallpaper", "test.browser", "test.Calendar"]
        let apps = [
            WindowDeckApplication(pid: 71, bundleID: "test.Browser", name: "Browser"),
            WindowDeckApplication(pid: 83, bundleID: "test.Calendar", name: "Calendar"),
            WindowDeckApplication(pid: 85, bundleID: "com.jetson.24hourwallpaper-setapp", name: "24 Hour Wallpaper"),
            WindowDeckApplication(pid: 95, bundleID: "com.spotify.client", name: "Spotify", windowless: true),
        ]
        let entries = list.entries(runningApps: apps, settings: settings)
        #expect(entries.filter(\.isApp).map(\.applicationName) == ["Spotify"])
        #expect(entries.filter { !$0.isApp && $0.bundleID == "test.Browser" }.count == 2)
    }

    @Test func onlyUnrepresentedRunningAppsAreAppendedOnce() {
        var list = WindowDeckInventory()
        list.update(snapshot())
        let apps = [
            WindowDeckApplication(pid: 71, bundleID: "test.Browser", name: "Browser"),
            WindowDeckApplication(pid: 99, bundleID: "test.Code", name: "Code"),
            WindowDeckApplication(pid: 86, bundleID: "test.Zed", name: "Zed"),
            WindowDeckApplication(pid: 83, bundleID: "test.Calendar", name: "Calendar"),
            WindowDeckApplication(pid: 84, bundleID: "test.Calendar", name: "Calendar"),
        ]
        #expect(list.entries(settings: .init(scope: .all)).allSatisfy { !$0.isApp })
        let rows = list.entries(runningApps: apps, settings: .init(scope: .all)).filter(\.isApp)
        #expect(rows.map(\.applicationName) == ["Calendar", "Zed"])
        #expect(rows == list.entries(runningApps: apps.reversed(), settings: .init(scope: .all)).filter(\.isApp))
        #expect(rows.allSatisfy { $0.windowID == nil })
    }

    @Test func targetRejectsCrossDeskRestartProcessAndWorkspaceChanges() throws {
        let state = snapshot()
        var list = WindowDeckInventory()
        list.update(state)
        let entry = try #require(list.entries(settings: .init(scope: .all)).first)
        let target = WindowDeckTarget(entry: entry, snapshot: state)
        #expect(target.isValid(in: state))
        #expect(!target.isValid(in: snapshot()))
        #expect(!target.isValid(in: snapshot(instance: state.status.instance, desk: "Home")))
        #expect(!target.isValid(in: snapshot(instance: state.status.instance, suspended: true)))
        #expect(!target.isValid(in: snapshot(instance: state.status.instance, role: .observing)))
        for replacement in [member(22, pid: 88), member(22, workspace: "Mail"), member(22, app: "Other")] {
            var changed = state
            changed.windows[1] = replacement
            #expect(!target.isValid(in: changed))
        }
        var rebound = state
        rebound.windows[1] = member(22, native: 85)
        #expect(target.isValid(in: rebound))
    }

    @Test func appTargetExpiresOnceAWindowAppears() throws {
        var state = snapshot()
        var list = WindowDeckInventory()
        list.update(state)
        let application = WindowDeckApplication(pid: 95, bundleID: "test.Calendar", name: "Calendar")
        let entry = try #require(list.entries(runningApps: [application], settings: .init(scope: .all)).last)
        let target = WindowDeckTarget(entry: entry, snapshot: state)
        #expect(target.isValid(in: state))
        state.windows.append(member(25, pid: 95, app: "Calendar"))
        #expect(!target.isValid(in: state))
    }

    @Test func disabledObserverAndSuspendedDesksCannotPopulateTheChooser() {
        for state in [snapshot(role: .disabled), snapshot(role: .observing), snapshot(suspended: true)] {
            var list = WindowDeckInventory()
            list.update(state)
            for scope in WindowDeckConfig.Scope.allCases {
                #expect(list.entries(settings: .init(scope: scope)).isEmpty)
            }
        }
    }

    @Test func rowMajorGridWrapsWithinColumnsAndSkipsMissingFinalCell() {
        var state = snapshot()
        state.windows.append(member(25))
        var list = WindowDeckInventory()
        list.update(state)
        let entries = list.entries(settings: .init(scope: .all))
        var selection = WindowDeckSelection()
        _ = selection.reconcile(entries)
        #expect(selection.id == "window-22")
        for (key, index): (WindowDeckKey, Int) in [(.up, 4), (.down, 0), (.right, 1), (.up, 3), (.down, 1), (.previous, 0), (.left, 4), (.next, 0)] {
            _ = selection.move(key, in: entries, columns: 2)
            #expect(selection.id == entries[index].id)
        }
        _ = selection.move(.up, in: entries, columns: 1)
        #expect(selection.id == entries.last?.id)
        #expect(selection.reconcile([]) == true)
        #expect(selection.id == nil)
        #expect(selection.move(.next, in: [], columns: 1) == false)
    }

    @Test func recycledIDsAndTransfersCancelPendingReleaseButNativeTabChangesDoNot() {
        var list = WindowDeckInventory()
        var state = snapshot()
        list.update(state)
        var selection = WindowDeckSelection()
        _ = selection.reconcile(list.entries(settings: .init(scope: .all)))
        state.windows[1] = member(22, native: 100)
        list.update(state)
        #expect(selection.reconcile(list.entries(settings: .init(scope: .all))) == false)
        state.windows[1] = member(22, pid: 88)
        list.update(state)
        #expect(selection.reconcile(list.entries(settings: .init(scope: .all))) == true)
        state.windows[1] = member(22, pid: 88, workspace: "Mail")
        list.update(state)
        #expect(selection.reconcile(list.entries(settings: .init(scope: .all))) == true)
    }

    @Test func disappearingSelectionNeedsNewNavigation() {
        var list = WindowDeckInventory()
        list.update(snapshot())
        let entries = list.entries(settings: .init(scope: .all))
        var selection = WindowDeckSelection()
        _ = selection.reconcile(entries)
        _ = selection.select("window-23", in: entries)
        #expect(selection.reconcile(Array(entries.reversed())) == false)
        #expect(selection.id == "window-23")
        #expect(selection.reconcile(entries.filter { $0.id != "window-23" }) == true)
        #expect(selection.id == "window-22")
    }
}

@MainActor
@Suite(.serializedGlobally)
struct WindowDeckFocusTest {
    @Test func choosingTheParkedEditorPreservesZoomAndTheBrowserSplit() async throws {
        setUpWorkspacesForTests()
        defer { setUpWorkspacesForTests() }
        let workspace = globalFocus.workspace
        let root = workspace.rootTilingContainer
        root.layout = .tiles
        let browsers = TilingContainer(parent: root, adaptiveWeight: 1152, .v, .accordion, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 21, parent: browsers)
        let second = TestWindow.new(id: 22, parent: browsers)
        let editor = TestWindow.new(id: 23, parent: root, adaptiveWeight: 768)
        #expect(second.focusWindow())
        try await layoutWorkspaces(enabled: true)
        let originalWidth = browsers.getWeight(.h)
        _ = await parseCommand("group-zoom on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(editor.isSuppressedByGroupZoom)
        var state = snapshot()
        state.windows[2] = member(23, pid: editor.app.pid, app: "Code", workspace: workspace.name,
                                  parked: true, bundleID: editor.app.rawAppBundleId)
        var list = WindowDeckInventory()
        list.update(state)
        let entry = try #require(list.entries(settings: .init(scope: .all)).first { $0.isParked })
        let target = WindowDeckTarget(entry: entry, snapshot: state)
        let focus = try #require(target.focusCommand(in: state, instance: state.status.instance))
        _ = await focus.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(workspace.isGroupZoomed && globalFocus.windowOrNil === editor)
        #expect(first.isHiddenInCorner && second.isHiddenInCorner && !editor.isHiddenInCorner)
        _ = await parseCommand("group-zoom off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await layoutWorkspaces(enabled: true)
        #expect(browsers.getWeight(.h) == originalWidth)
        #expect(!first.isHiddenInCorner && !second.isHiddenInCorner && !editor.isHiddenInCorner)
    }

    @Test(arguments: [WindowDeckConfig.Scope.desk, .all])
    func realFocusCommandTargetsTheLogicalIDOnAHiddenWorkspace(_ scope: WindowDeckConfig.Scope) async throws {
        setUpWorkspacesForTests()
        defer { setUpWorkspacesForTests() }
        let here = TestWindow.new(id: 21, parent: globalFocus.workspace.rootTilingContainer)
        let there = TestWindow.new(id: 22, parent: Workspace.get(byName: "Mail").rootTilingContainer)
        _ = here.focusWindow()
        var state = snapshot()
        state.windows = [member(22, pid: there.app.pid, workspace: "Mail", native: 21, bundleID: there.app.rawAppBundleId)]
        var list = WindowDeckInventory()
        list.update(state)
        let entry = try #require(list.entries(settings: .init(scope: scope)).first)
        let target = WindowDeckTarget(entry: entry, snapshot: state)
        #expect(target.focusCommand(in: state, instance: UUID()) == nil)
        let focus = try #require(target.focusCommand(in: state, instance: state.status.instance))
        _ = await focus.run(.defaultEnv, .emptyStdin)
        #expect(globalFocus.windowOrNil === there)
        #expect(globalFocus.workspace.name == "Mail")
        _ = there.unbindFromParent()
        #expect(target.focusCommand(in: state, instance: state.status.instance) == nil)
    }
}
