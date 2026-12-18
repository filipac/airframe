import AirframeProtocol
import AppKit
import XCTest
@testable import aerospace_companion

final class DeskScreenModeTests: XCTestCase {
    private static func desktop(focusedMode: String? = "scrolling", otherMode: String? = "tiling",
                                revision: UInt64 = 10, suspended: Bool = false,
                                capacity: Int? = 2, visible: Int = 2) -> DesktopSnapshot {
        var state = DeskPickerTests.state(active: "Studio", names: ["Home", "Work", "Studio"],
                                          suspended: suspended, revision: revision)
        state.monitors = [
            .init(id: 1, name: "Samsung", screenIndex: 2, isMain: true, uuid: "external"),
            .init(id: 7, name: "Built-in Retina Display", screenIndex: 1, isMain: false, uuid: "internal"),
        ]
        state.focusedMonitor = 7
        state.workspaces = [
            .init(name: "C", monitor: 7, focused: true, visible: true, layout: "h_tiles",
                  groups: state.workspaces[0].groups, activeGroup: 0, zoomed: false,
                  screenMode: focusedMode, scrollingFirst: 1, scrollingVisibleCount: visible, scrollingColumnCount: 5,
                  scrollingCapacity: capacity),
            .init(name: "Notes", monitor: 1, focused: false, visible: true, layout: "v_tiles",
                  groups: [], activeGroup: nil, zoomed: false, screenMode: otherMode),
            .init(name: "Archive", monitor: 7, focused: false, visible: false, layout: "h_tiles",
                  groups: [], activeGroup: nil, zoomed: false, screenMode: "tiling"),
        ]
        return state
    }

    private static func snapshot() -> Snapshot { Fixtures.airframeClient(desktop()).fetch() }

    func testEffectiveWorkspaceViewportAndMonitorTargetFromAtomicSnapshot() throws {
        let snapshot = Self.snapshot()
        let state = try XCTUnwrap(DeskScreenModeState(snapshot))
        XCTAssertEqual(state.title, "C · Scrolling")
        XCTAssertEqual(state.workspace, "C")
        XCTAssertEqual(state.effectiveMode, .scrolling)
        XCTAssertEqual(state.target(.workspace), "This workspace · C on Studio")
        XCTAssertEqual(state.target(.deskDefault), "Desk default · Studio")
        XCTAssertEqual(state.focusedDisplay?.uuid, "internal")
        XCTAssertEqual(snapshot.focusedWorkspace?.viewport?.columns, 1..<3)
        XCTAssertEqual(snapshot.focusedWorkspace?.viewport?.label, "Columns 2–3 of 5")
        for mode in DeskScreenMode.allCases {
            XCTAssertEqual(state.command(mode, scope: .workspace),
                           ["desk", "mode", mode.rawValue, "--workspace", "C"])
            XCTAssertEqual(state.command(mode, scope: .deskDefault), ["desk", "mode", mode.rawValue])
            XCTAssertEqual(state.command(mode, scope: .focusedDisplay),
                           ["desk", "mode", mode.rawValue, "--monitor", "7"])
        }
        let scrolling = Fixtures.airframeClient(Self.desktop(otherMode: "scrolling")).fetch()
        XCTAssertEqual(DeskScreenModeState(scrolling)?.title, "C · Scrolling")
        let tiling = Fixtures.airframeClient(Self.desktop(focusedMode: "tiling")).fetch()
        XCTAssertEqual(DeskScreenModeState(tiling)?.title, "C · Tiling")
        XCTAssertNil(tiling.focusedWorkspace?.viewport)
        let unspecified = Fixtures.airframeClient(Self.desktop(focusedMode: nil)).fetch()
        XCTAssertEqual(DeskScreenModeState(unspecified)?.title, "Screen mode")
    }

    func testViewportIsOneBasedAndRejectsInvalidOrOverflowingRanges() {
        func range(_ start: Int?, _ count: Int?, _ total: Int?) -> ScrollingViewport? {
            ScrollingViewport(.init(name: "R", monitor: 1, focused: true, visible: true, layout: "h_tiles",
                                    groups: [], activeGroup: nil, zoomed: false, screenMode: "scrolling",
                                    scrollingFirst: start, scrollingVisibleCount: count, scrollingColumnCount: total))
        }
        XCTAssertEqual(range(0, 1, 5)?.label, "Column 1 of 5")
        XCTAssertEqual(range(3, 2, 5)?.label, "Columns 4–5 of 5")
        XCTAssertNil(range(nil, 1, 3))
        XCTAssertNil(range(0, nil, 3))
        XCTAssertNil(range(0, 1, nil))
        XCTAssertNil(range(0, 0, 0))
        XCTAssertNil(range(-1, 2, 5))
        XCTAssertNil(range(4, 2, 5))
        XCTAssertNil(range(Int.max, Int.max, Int.max))
    }

    func testColumnMenuUsesCapacityEvenWhenViewportAndWindowCountsDiffer() throws {
        let snapshot = Fixtures.airframeClient(Self.desktop(capacity: 4)).fetch()
        let state = try XCTUnwrap(DeskScreenModeState(snapshot))
        XCTAssertEqual(snapshot.windows.count, 3)
        XCTAssertEqual(state.columns?.capacity, 4)
        XCTAssertEqual(state.columns?.details, "Up to 4 columns. Columns 2–3 of 5")
        XCTAssertEqual(ScrollingColumns.label(1), "Up to 1 column")
        XCTAssertEqual(Array(ScrollingColumns.choices), [1, 2, 3, 4, 5])
        for count in ScrollingColumns.choices {
            XCTAssertEqual(state.command(.scrolling, scope: .workspace, columns: count),
                           ["desk", "mode", "scrolling", "--workspace", "C", "--columns", String(count)])
        }
        let custom = Fixtures.airframeClient(Self.desktop(capacity: nil)).fetch()
        let customized = try XCTUnwrap(DeskScreenModeState(custom))
        XCTAssertEqual(customized.columns?.title, "Custom widths")
        XCTAssertNil(customized.columns?.capacity)
        XCTAssertNotNil(customized.command(.scrolling, scope: .workspace, columns: 3))
    }

    func testColumnActionNeverWidensItsTargetOrRunsOnLegacyManagers() throws {
        let state = try XCTUnwrap(DeskScreenModeState(Self.snapshot()))
        for count in [Int.min, -1, 0, 6, Int.max] {
            XCTAssertNil(state.command(.scrolling, scope: .workspace, columns: count))
        }
        XCTAssertNil(state.command(.tiling, scope: .workspace, columns: 2))
        XCTAssertNil(state.command(.config, scope: .workspace, columns: 2))
        XCTAssertNil(state.command(.scrolling, scope: .focusedDisplay, columns: 2))
        XCTAssertNil(state.command(.scrolling, scope: .deskDefault, columns: 2))
        var old = Self.snapshot()
        old.capabilities.remove("scrolling-columns")
        let legacy = try XCTUnwrap(DeskScreenModeState(old))
        XCTAssertNotNil(legacy.command(.tiling, scope: .workspace))
        for snapshot in [old, Fixtures.airframeClient(Self.desktop(focusedMode: "tiling")).fetch(),
                         Fixtures.airframeClient(Self.desktop(capacity: 0)).fetch()] {
            let menu = try XCTUnwrap(DeskScreenModeState(snapshot))
            XCTAssertNil(menu.columns)
            XCTAssertNil(menu.command(.scrolling, scope: .workspace, columns: 2))
        }
        let suspended = Fixtures.airframeClient(Self.desktop(suspended: true)).fetch()
        XCTAssertNil(DeskScreenModeState(suspended)?.command(.scrolling, scope: .workspace, columns: 2))
    }

    @MainActor
    func testColumnOptionsRequireACurrentFocusedTile() throws {
        var source = Fixtures.airframeClient(Self.tourDesktop(capacity: 3)).fetch()
        let current = try XCTUnwrap(DeskScreenModeState(source))
        XCTAssertNil(current.columnCommand(.unpin))
        for action in [ColumnAction.center, .cycleWidth, .resetWidth, .fullWidth, .pinLeft, .pinRight] {
            XCTAssertEqual(current.columnCommand(action), ["column", action.rawValue, "--window-id", "23"])
        }
        var pinned = source
        pinned.workspaces[0].scrollingPinSide = "right"
        pinned.workspaces[0].scrollingPinFocused = true
        let pinState = try XCTUnwrap(DeskScreenModeState(pinned))
        XCTAssertTrue(pinState.columns?.isSelected(.pinRight) == true)
        XCTAssertNil(pinState.columnCommand(.fullWidth))
        XCTAssertEqual(pinState.columnCommand(.unpin), ["column", "unpin", "--window-id", "23"])
        pinned.capabilities.remove("column-pinning")
        XCTAssertNil(DeskScreenModeState(pinned)?.columnCommand(.pinRight))
        source.workspaces[0].scrollingCentered = true
        source.workspaces[0].scrollingFullWidthFocused = true
        let checked = try XCTUnwrap(DeskScreenModeState(source)?.columns)
        XCTAssertTrue(checked.isSelected(.center))
        XCTAssertTrue(checked.isSelected(.fullWidth))
        XCTAssertFalse(checked.isSelected(.cycleWidth))
        source.focusedWindowId = 24
        let store = Store(interactive: false)
        store.apply(source)
        store.changeColumn(.fullWidth, from: current)
        XCTAssertNotNil(store.status?.error)
        XCTAssertNil(store.busyDesk)
        source.focusedWindowId = 21
        XCTAssertNil(DeskScreenModeState(source)?.columnCommand(.center))
        source.focusedWindowId = 23
        source.capabilities.remove("column-actions")
        XCTAssertNil(DeskScreenModeState(source)?.columnCommand(.center))
        XCTAssertNotNil(DeskScreenModeState(source)?.columns)
        source.focusedWindowId = nil
        XCTAssertNil(DeskScreenModeState(source)?.columnCommand(.cycleWidth))
    }

    @MainActor
    func testColumnCountUsesGuardedSelectionAndRefreshesTheViewport() throws {
        let old = Self.snapshot()
        let menu = try XCTUnwrap(DeskScreenModeState(old))
        let fresh = try JSONEncoder().encode(Self.desktop(revision: 11, capacity: 3, visible: 3))
        let sent = expectation(description: "one guarded command")
        let done = expectation(description: "confirmed column preference")
        let client = ManagerClient(detect: { .connected(Fixtures.airframe) }, send: { _, args in
            XCTAssertEqual(args, ["snapshot", "--json"])
            return Fixtures.reply(String(decoding: fresh, as: UTF8.self))
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(revision, 10)
            XCTAssertEqual(args, ["desk", "mode", "scrolling", "--workspace", "C", "--columns", "3"])
            sent.fulfill()
            return Fixtures.reply("")
        })
        let store = Store(client: client, interactive: false)
        store.apply(old)
        store.didSelect = { _ in done.fulfill() }
        store.setScreenMode(.scrolling, scope: .workspace, columns: 3, from: menu)
        store.setScreenMode(.scrolling, scope: .workspace, columns: 5, from: menu)
        XCTAssertEqual(store.busyDesk, "Studio")
        XCTAssertEqual(store.displayedSnapshot, old)
        wait(for: [sent, done], timeout: 2)
        XCTAssertNil(store.busyDesk)
        XCTAssertEqual(DeskScreenModeState(store.snap)?.columns?.details, "Up to 3 columns. Columns 2–4 of 5")
        XCTAssertNil(store.status?.error)
        store.setScreenMode(.scrolling, scope: .workspace, columns: 1, from: menu)
        XCTAssertNil(store.busyDesk)
        XCTAssertNotNil(store.status?.error)
    }

    func testModeMenuRequiresGuardedAirframeAndNeverWidensMissingFocus() throws {
        let source = Self.snapshot()
        var noFocus = source
        noFocus.workspaces.removeAll { $0.focused }
        let noWorkspace = try XCTUnwrap(DeskScreenModeState(noFocus))
        XCTAssertNil(noWorkspace.command(.scrolling, scope: .workspace))
        XCTAssertNil(noWorkspace.target(.workspace))
        for capability in ["desk", "desk-screen-mode", "expected-revision"] {
            var changed = source
            changed.capabilities.remove(capability)
            XCTAssertNil(DeskScreenModeState(changed))
        }
        var changed = source
        changed.revision = nil
        XCTAssertNil(DeskScreenModeState(changed))
        changed = source
        changed.selection = .connected(Fixtures.legacy)
        XCTAssertNil(DeskScreenModeState(changed))
        for id: Int? in [nil, 0, 1, 99] {
            changed = source
            changed.focusedMonitorId = id
            let picker = try XCTUnwrap(DeskScreenModeState(changed))
            XCTAssertNil(picker.focusedDisplay)
            XCTAssertNil(picker.command(.config, scope: .focusedDisplay))
            XCTAssertEqual(picker.command(.tiling, scope: .deskDefault), ["desk", "mode", "tiling"])
        }
    }

    @MainActor
    func testSwitchInFlightBlocksModeChangesAndLongNamesStayIntact() throws {
        let name = "Design review and reference"
        var state = Self.desktop()
        state.workspaces[0] = .init(name: name, monitor: 7, focused: true, visible: true,
                                    layout: "h_tiles", groups: [], activeGroup: nil, zoomed: false,
                                    screenMode: "scrolling")
        let source = Fixtures.airframeClient(state).fetch()
        let menu = try XCTUnwrap(DeskScreenModeState(source))
        XCTAssertTrue(menu.title.contains("…"))
        XCTAssertEqual(menu.command(.config, scope: .workspace), ["desk", "mode", "config", "--workspace", name])
        XCTAssertEqual(menu.target(.workspace), "This workspace · \(name) on Studio")
        let script = Script(.connected(Fixtures.airframe))
        let fresh = try JSONEncoder().encode(DeskPickerTests.state(active: "Home", revision: 11))
        let client = script.client { _, args in
            if args == ["snapshot", "--json"] { return Fixtures.reply(String(decoding: fresh, as: UTF8.self)) }
            if args == ["desk", "select", "Home"] { return Fixtures.reply("") }
            XCTAssertEqual(args, ["snapshot", "--desk", "Home", "--json"])
            return Fixtures.reply("", exit: 2)
        }
        let store = Store(client: client, interactive: false)
        store.apply(source)
        let done = expectation(description: "switch settled")
        store.didSelect = { _ in done.fulfill() }
        store.selectDesk("Home", from: menu.picker)
        store.setScreenMode(.tiling, scope: .workspace, from: menu)
        store.setScreenMode(.scrolling, scope: .workspace, columns: 2, from: menu)
        XCTAssertNil(store.changingScreenMode)
        wait(for: [done], timeout: 2)
        XCTAssertEqual(store.snap.desks?.active, "Home")
        XCTAssertEqual(script.requests.filter { $0.1.first == "desk" }.count, 1)
    }

    @MainActor
    func testWorkspaceOverrideUsesFocusedNameAndRejectsSameNameFromAnotherDesk() throws {
        var before = Self.desktop(focusedMode: "tiling")
        before.desks = DeskPickerTests.state(active: "Home").desks
        before.workspaces[0] = .init(name: "My Code", monitor: 7, focused: true, visible: true,
                                     layout: "h_tiles", groups: [], activeGroup: nil, zoomed: false,
                                     screenMode: "tiling")
        let home = Fixtures.airframeClient(before).fetch()
        let homeMenu = try XCTUnwrap(DeskScreenModeState(home))
        var workState = before
        workState.desks = DeskPickerTests.state(active: "Work").desks
        let work = Fixtures.airframeClient(workState).fetch()
        let workMenu = try XCTUnwrap(DeskScreenModeState(work))
        XCTAssertNotEqual(homeMenu, workMenu)
        let done = expectation(description: "updated workspace")
        let sent = expectation(description: "a single targeted command")
        let response = try JSONEncoder().encode(before)
        let client = ManagerClient(detect: { .connected(Fixtures.airframe) }, send: { _, args in
            XCTAssertEqual(args, ["snapshot", "--json"])
            return Fixtures.reply(String(decoding: response, as: UTF8.self))
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(revision, 10)
            XCTAssertEqual(args, ["desk", "mode", "scrolling", "--workspace", "My Code"])
            sent.fulfill()
            return Fixtures.reply("")
        })
        let store = Store(client: client, interactive: false)
        store.apply(home)
        store.setScreenMode(.config, scope: .workspace, from: workMenu)
        XCTAssertNil(store.busyDesk)
        XCTAssertNotNil(store.status?.error)
        store.didSelect = { _ in done.fulfill() }
        store.setScreenMode(.scrolling, scope: .workspace, from: homeMenu)
        store.setScreenMode(.tiling, scope: .focusedDisplay, from: homeMenu)
        wait(for: [sent, done], timeout: 2)
        XCTAssertNil(store.status?.error)
        XCTAssertEqual(store.snap, home, "The manager response is authoritative")
    }

    @MainActor
    func testGuardedMonitorActionLocksOtherCommandsAndReconcilesConfirmedState() throws {
        let source = Self.snapshot()
        let menu = try XCTUnwrap(DeskScreenModeState(source))
        let after = try JSONEncoder().encode(Self.desktop(focusedMode: "tiling", revision: 11))
        let sent = expectation(description: "one guarded mode change")
        let done = expectation(description: "confirmed desk")
        let client = ManagerClient(detect: { .connected(Fixtures.airframe) }, send: { _, args in
            XCTAssertEqual(args, ["snapshot", "--json"])
            return Fixtures.reply(String(decoding: after, as: UTF8.self))
        }, sendRevision: { session, args, revision in
            XCTAssertEqual(session, Fixtures.airframe)
            XCTAssertEqual(revision, 10)
            XCTAssertEqual(args, ["desk", "mode", "tiling", "--monitor", "7"])
            sent.fulfill()
            return Fixtures.reply("")
        })
        let store = Store(client: client, interactive: false)
        store.apply(source)
        store.didSelect = { _ in done.fulfill() }
        store.close = { XCTFail("Mode changes keep the panel open") }
        store.setScreenMode(.tiling, scope: .focusedDisplay, from: menu)
        XCTAssertEqual(store.busyDesk, "Studio")
        XCTAssertNil(store.switchingDesk)
        XCTAssertEqual(store.displayedSnapshot, source)
        store.setScreenMode(.config, scope: .deskDefault, from: menu)
        store.handleShortcut(Key("]", .ctrl))
        store.exec(["close"])
        wait(for: [sent, done], timeout: 2)
        XCTAssertNil(store.busyDesk)
        XCTAssertNil(store.status?.error)
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(DeskScreenModeState(store.snap)?.title, "C · Tiling")
        XCTAssertNil(store.snap.focusedWorkspace?.viewport)
    }

    @MainActor
    func testDeskResetReportsErrorWithoutRetryOrOptimisticChange() throws {
        let script = Script(.connected(Fixtures.airframe))
        let state = Self.desktop()
        let client = script.client { _, args in
            if args == ["snapshot", "--json"] {
                return Fixtures.reply(String(decoding: try JSONEncoder().encode(state), as: UTF8.self))
            }
            return ManagerReply(exitCode: 1, stdout: "", stderr: "Desktop changed")
        }
        let source = Self.snapshot()
        let store = Store(client: client, interactive: false)
        store.apply(source)
        let refreshed = expectation(description: "read after rejected reset")
        store.didSelect = { _ in refreshed.fulfill() }
        store.setScreenMode(.config, scope: .deskDefault, from: try XCTUnwrap(DeskScreenModeState(source)))
        wait(for: [refreshed], timeout: 2)
        XCTAssertEqual(script.requests.map(\.1), [["desk", "mode", "config"], ["snapshot", "--json"]])
        XCTAssertEqual(store.status?.error, "Desktop changed")
        XCTAssertNil(store.busyDesk)
        XCTAssertEqual(store.snap, source)
    }

    @MainActor
    func testStaleSessionRevisionDisplayOrSuspendedDeskNeverMutates() throws {
        let script = Script(.connected(Fixtures.airframe))
        let store = Store(client: script.client { _, _ in XCTFail("Unexpected request"); return Fixtures.reply("") },
                          interactive: false)
        let source = Self.snapshot()
        let old = try XCTUnwrap(DeskScreenModeState(source))
        var changed = source
        changed.monitors[1].uuid = "other"
        store.apply(changed)
        store.setScreenMode(.scrolling, scope: .focusedDisplay, from: old)
        changed = source
        changed.selection = .connected(.airframe(pid: 71, instance: UUID()))
        store.apply(changed)
        store.setScreenMode(.scrolling, scope: .deskDefault, from: old)
        store.apply(Fixtures.airframeClient(Self.desktop(revision: 11)).fetch())
        store.setScreenMode(.config, scope: .focusedDisplay, from: old)
        let current = try XCTUnwrap(DeskScreenModeState(store.snap))
        store.receive(.init(_event: "state-changed", instance: Fixtures.instance, revision: 12, windowId: 22),
                      from: Fixtures.airframe, visible: false)
        store.setScreenMode(.scrolling, scope: .deskDefault, from: current)
        store.setScreenMode(.scrolling, scope: .workspace, columns: 3, from: current)
        store.apply(Fixtures.airframeClient(Self.desktop(revision: 12, suspended: true)).fetch())
        let suspended = try XCTUnwrap(DeskScreenModeState(store.snap))
        XCTAssertNil(suspended.command(.scrolling, scope: .focusedDisplay))
        store.setScreenMode(.scrolling, scope: .deskDefault, from: suspended)
        XCTAssertNil(store.busyDesk)
        XCTAssertTrue(script.requests.isEmpty)
    }

    /// Six windows in five columns. The two reference pages share a stack.
    private static func tourDesktop(capacity: Int?) -> DesktopSnapshot {
        let visible = capacity ?? 2
        var state = desktop(capacity: capacity, visible: visible)
        let apps = [
            ("Safari", "com.apple.Safari", "Route references"),
            ("Safari", "com.apple.Safari", "Elevation profile"),
            ("Code", "com.microsoft.VSCodeInsiders", "RoutePlanner.swift"),
            ("Notes", "com.apple.Notes", "Cycling route checklist"),
            ("Maps", "com.apple.Maps", "Riverside loop"),
            ("Terminal", "com.apple.Terminal", "Preview build"),
        ]
        state.windows = apps.enumerated().map { index, item in
            .init(id: UInt64(21 + index), nativeId: nil, pid: Int32(100 + index), app: item.0,
                  bundleId: item.1, title: item.2, workspace: "C", layout: index < 2 ? "v_tiles" : "h_tiles",
                  fullscreen: false, suppressedByZoom: !(1...visible).contains(max(0, index - 1)))
        }
        state.focusedWindow = 23
        let groups: [DesktopSnapshot.Group] = [[21, 22], [23], [24], [25], [26]].map { ids in
            .init(windows: ids, recent: ids[0], layout: ids.count > 1 ? "v_tiles" : "window", weight: 1)
        }
        state.workspaces[0] = .init(name: "C", monitor: 7, focused: true, visible: true, layout: "h_tiles",
                                    groups: groups, activeGroup: 1, zoomed: false, screenMode: "scrolling",
                                    scrollingFirst: 1, scrollingVisibleCount: visible, scrollingColumnCount: groups.count,
                                    scrollingCapacity: capacity)
        return state
    }

    @MainActor
    func testOptionalOffscreenModeRendering() throws {
        guard let directory = ProcessInfo.processInfo.environment["AIRFRAME_RENDER_FIXTURE"] else { return }
        _ = NSApplication.shared
        let store = Store(interactive: false)
        store.prepareForShow(Self.snapshot(), config: Config(mail: false, lemon: false))
        store.pinned = ["C"]
        let layouts: [(String, Int, Int, DesktopSnapshot)] = [
            ("columns-narrow", 940, 720, Self.tourDesktop(capacity: 2)),
            ("columns-two", 1280, 820, Self.tourDesktop(capacity: 2)),
            ("columns-three", 1280, 820, Self.tourDesktop(capacity: 3)),
            ("columns-custom", 1050, 800, Self.tourDesktop(capacity: nil)),
            ("tiling", 1520, 755, Self.desktop(focusedMode: "tiling")),
        ]
        for (name, width, height, snapshot) in layouts {
            store.apply(Fixtures.airframeClient(snapshot).fetch())
            let url = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
            renderOverlay(to: url.path, size: NSSize(width: width, height: height), store: store)
            XCTAssertGreaterThan(try Data(contentsOf: url).count, 1_000)
        }
    }

    @MainActor
    func testPinTraversalAndStackCommandsStayScopedToTheSelectedColumn() throws {
        var source = Fixtures.airframeClient(Self.tourDesktop(capacity: 3)).fetch()
        source.capabilities.insert("column-tools")
        source.workspaces[0].columnControls = .init(focusPinned: false, followsConfig: false, tabbed: true,
                                                    stackSize: 2, canBalance: false)
        source.workspaces[0].scrollingIndex = 1
        let state = try XCTUnwrap(DeskScreenModeState(source))
        let columns = try XCTUnwrap(state.columns)
        XCTAssertTrue(columns.isSelected(.skipPin))
        XCTAssertFalse(columns.isSelected(.includePin))
        XCTAssertFalse(columns.isSelected(.configuredPin))
        XCTAssertTrue(columns.isSelected(.tabs))
        XCTAssertNil(state.columnCommand(.balance))
        for (action, option) in [(ColumnAction.includePin, "include"), (.skipPin, "skip"), (.configuredPin, "config")] {
            XCTAssertEqual(state.columnCommand(action), ["column", "focus-pinned", option, "--window-id", "23"])
        }
        XCTAssertEqual(state.columnCommand(.tabs), ["column", "tabs", "--window-id", "23"])
        XCTAssertEqual(state.columnCommand(.tabLeft), ["column", "tab-left", "--window-id", "23"])
        XCTAssertEqual(state.columnCommand(.moveFirst), ["column", "move", "first", "--window-id", "23"])
        source.workspaces[0].columnControls = .init(focusPinned: true, followsConfig: true, tabbed: false,
                                                    stackSize: 1, canBalance: false)
        let updated = try XCTUnwrap(DeskScreenModeState(source))
        XCTAssertTrue(updated.columns?.isSelected(.configuredPin) == true)
        XCTAssertTrue(updated.columns?.isSelected(.includePin) == true)
        XCTAssertNil(updated.columnCommand(.tabs))
        XCTAssertNil(updated.columnCommand(.popRight))
        source.capabilities.remove("column-tools")
        let older = try XCTUnwrap(DeskScreenModeState(source))
        XCTAssertNil(older.columnCommand(.skipPin))
        XCTAssertNil(older.columnCommand(.tabLeft))
    }

    @MainActor
    func testScrollingPreferencesAreGuardedAndReflectTheFocusedWorkspace() throws {
        var source = Fixtures.airframeClient(Self.tourDesktop(capacity: 3)).fetch()
        source.capabilities.insert("column-tools")
        let actions: [ColumnAction] = [.centerOnce, .centerOverflow, .fixedWidths, .icons, .focusBorder,
                                       .dimInactive, .wrapOptionScroll, .resetOptions]
        source.workspaces[0].columnControls = .init(focusPinned: false, followsConfig: false,
                                                    tabbed: true, stackSize: 2, canBalance: false)
        let legacy = try XCTUnwrap(DeskScreenModeState(source))
        for action in actions { XCTAssertNil(legacy.columnCommand(action)) }
        source.workspaces[0].columnControls = .init(focusPinned: false, followsConfig: false, tabbed: true,
                                                    stackSize: 2, canBalance: false,
                                                    style: .init(center: "overflow", fixedWidths: true,
                                                                 icons: true, focusBorder: true, dim: 23, wrapOptionScroll: true))
        let state = try XCTUnwrap(DeskScreenModeState(source))
        let columns = try XCTUnwrap(state.columns)
        for action in actions {
            XCTAssertEqual(state.columnCommand(action), ["column", action.rawValue, "--window-id", "23"])
            XCTAssertEqual(columns.isSelected(action), action != .centerOnce && action != .resetOptions)
        }
        XCTAssertFalse(columns.isSelected(.center))
        source.workspaces[0].scrollingPinFocused = true
        let pinned = try XCTUnwrap(DeskScreenModeState(source))
        XCTAssertNil(pinned.columnCommand(.centerOnce))
        XCTAssertNotNil(pinned.columnCommand(.centerOverflow))
    }

    @MainActor
    func testWheelLoopRemainsSelectableWhenOffAndHiddenOnOlderManagers() throws {
        var source = Fixtures.airframeClient(Self.tourDesktop(capacity: 3)).fetch()
        source.capabilities.insert("column-tools")
        for wrap in [nil, false, true] as [Bool?] {
            source.workspaces[0].columnControls = .init(focusPinned: true, followsConfig: true, tabbed: false,
                                                        stackSize: 1, canBalance: false,
                                                        style: .init(center: "never", fixedWidths: false,
                                                                     icons: false, focusBorder: false, dim: 0,
                                                                     wrapOptionScroll: wrap))
            let state = try XCTUnwrap(DeskScreenModeState(source))
            let columns = try XCTUnwrap(state.columns)
            XCTAssertEqual(columns.isSelected(.wrapOptionScroll), wrap == true)
            XCTAssertEqual(state.columnCommand(.wrapOptionScroll),
                           wrap == nil ? nil : ["column", "wrap-option-scroll", "--window-id", "23"])
        }
    }

    @MainActor
    func testTiledTabMenuOffersOnlyActionsForTheFocusedTile() throws {
        var desktop = Self.tourDesktop(capacity: nil)
        desktop.workspaces[0] = .init(name: "C", monitor: 7, focused: true, visible: true, layout: "h_tiles",
                                      groups: [], activeGroup: nil, zoomed: false, screenMode: "tiling",
                                      tiledTabs: .init(window: 23, tabbed: true, canToggle: true,
                                                       canJoinLeft: false, canJoinRight: true))
        var source = Fixtures.airframeClient(desktop).fetch()
        source.capabilities.insert("tiled-tabs")
        let state = try XCTUnwrap(DeskScreenModeState(source))
        XCTAssertNil(state.columns)
        XCTAssertEqual(state.tiledTabs?.window, 23)
        for action in [ColumnAction.tabs, .tabRight, .popLeft, .popRight] {
            XCTAssertEqual(state.columnCommand(action), ["column", action.rawValue, "--window-id", "23"])
        }
        for action in [ColumnAction.tabLeft, .focusBorder, .icons, .center, .includePin, .pinRight, .balance] {
            XCTAssertNil(state.columnCommand(action))
        }
        // Older managers have no move fields. They can still show join and pop.
        XCTAssertNil(state.columnCommand(.moveLeft))
        XCTAssertNil(state.columnCommand(.moveRight))
        for right in [true, false] {
            source.workspaces[0].tiledTabs = .init(window: 23, tabbed: true, canToggle: true,
                canJoinLeft: false, canJoinRight: false, canMoveLeft: !right, canMoveRight: right)
            let withMove = try XCTUnwrap(DeskScreenModeState(source))
            let action: ColumnAction = right ? .moveRight : .moveLeft
            let direction = right ? "right" : "left"
            XCTAssertEqual(withMove.columnCommand(action), ["column", "move", direction, "--window-id", "23"])
            XCTAssertEqual(action.tiledTitle(tabbed: true), "Move group " + direction)
            XCTAssertNil(withMove.columnCommand(right ? .moveLeft : .moveRight))
            XCTAssertNil(withMove.columnCommand(.tabLeft))
            XCTAssertNil(withMove.columnCommand(.moveFirst))
        }
        source.workspaces[0].tiledTabs = .init(window: 24, tabbed: true, canToggle: true,
                                               canJoinLeft: true, canJoinRight: true)
        XCTAssertNil(DeskScreenModeState(source)?.columnCommand(.tabs))
        source.workspaces[0].tiledTabs = state.tiledTabs
        source.capabilities.remove("tiled-tabs")
        XCTAssertNil(DeskScreenModeState(source)?.tiledTabs)
    }
}
