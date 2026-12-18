@testable import AppBundle
import AppKit
import Testing

@MainActor
struct WindowlessAppsTests {
    private typealias App = WindowlessApps.Candidate
    private func app(_ pid: pid_t, id: String = "test.editor", name: String = "Editor", at launch: Double = 1) -> App {
        App(pid: pid, name: name, bundleID: id, launchedAt: Date(timeIntervalSinceReferenceDate: launch))
    }

    private final class Fake: WindowlessApps.Inventory {
        var running: [App] = []
        var managed: Set<pid_t> = []
        var windowPIDs: Set<pid_t>? = []
        var axClear: Set<pid_t> = []
        var refusal = Set<pid_t>()
        var quitting: [App] = []
        var checked = Set<pid_t>()
        var onProbe: (() -> Void)?

        func owners(checking pids: Set<pid_t>) async -> Set<pid_t>? { windowPIDs }
        func withoutAXWindows(_ pids: [pid_t]) async -> Set<pid_t> {
            checked.formUnion(pids)
            onProbe?()
            return axClear.intersection(pids)
        }
        func requestQuit(_ app: App) -> Bool {
            quitting.append(app)
            return !refusal.contains(app.pid)
        }
    }

    @Test func protectsManagedOtherDesktopMinimizedAndUnresponsiveApps() async {
        let source = Fake()
        source.running = [app(2), app(3), app(4), app(5, name: "Browser"), app(6, name: "Alpha")]
        source.managed = [2]
        source.windowPIDs = [3]
        source.axClear = [2, 3, 5, 6]
        let candidates = await WindowlessApps.candidates(in: source)
        #expect(candidates.map(\.pid) == [6, 5])
        #expect(source.checked == [4, 5, 6])
        #expect(source.quitting.isEmpty)
    }

    @Test func neverTreatsIncompleteDataAsZeroWindows() async {
        let source = Fake()
        let editor = app(3)
        source.running = [editor]
        source.axClear = [3]
        source.windowPIDs = nil
        #expect(await WindowlessApps.candidates(in: source).isEmpty)
        #expect(await WindowlessApps.quit([editor], in: source) == 0)
        #expect(source.quitting.isEmpty)
        #expect(WindowlessApps.surfaces(nil, checking: [3]) == nil)
        #expect(WindowlessApps.surfaces([], checking: [3]) == nil)
        #expect(WindowlessApps.surfaces([[kCGWindowLayer as String: 0]], checking: [3]) == nil)
    }

    @Test func countsOrdinaryHiddenFloatingModalAndOffscreenWindows() throws {
        let windows: [[String: Any]] = [0, 3, 8, 24].enumerated().map { index, level in
            [kCGWindowLayer as String: level, kCGWindowOwnerPID as String: index + 10,
             kCGWindowIsOnscreen as String: false, kCGWindowAlpha as String: 0]
        }
        let items = try #require(WindowlessApps.surfaces(windows, checking: [10, 11, 12, 13]))
        #expect(WindowlessApps.windowOwners(items, visibleDesktops: [1], screenWidths: [3840], primaryHeight: 2160, membership: { _ in nil }) == [10, 11, 12])
    }

    @Test func retainedLastWindowsOnAnActiveDesktopRequireAnIndependentEmptyAXList() async throws {
        // AppKit leaves one offscreen menu surface per display plus a full-size
        // backing window for both Spotify and Activity Monitor after closing.
        func surface(_ pid: Int, id: Int, width: Int, height: Int) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowNumber as String: id, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: 1, kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": width, "Height": height]]
        }
        let source = Fake()
        source.running = [app(501, id: "com.spotify.client", name: "Spotify"),
                          app(502, id: "com.apple.ActivityMonitor", name: "Activity Monitor")]
        var rows: [[String: Any]] = []
        for pid in [501, 502] {
            for id in 1...4 { rows.append(surface(pid, id: pid * 10 + id, width: 3840, height: 30)) }
            rows.append(surface(pid, id: pid * 10, width: pid == 501 ? 1896 : 1298, height: pid == 501 ? 1066 : 913))
        }
        let items = try #require(WindowlessApps.surfaces(rows, checking: [501, 502]))
        #expect(items.count == 10)
        func owners(_ desktops: Set<UInt64>) -> Set<pid_t> {
            WindowlessApps.windowOwners(items, visibleDesktops: desktops, screenWidths: [3840], primaryHeight: 2160) { $0 % 10 == 0 ? [1] : [] }
        }
        source.windowPIDs = owners([1])
        #expect(source.windowPIDs == [])
        #expect(await WindowlessApps.candidates(in: source).isEmpty)
        source.axClear = [501, 502]
        let candidates = await WindowlessApps.candidates(in: source)
        #expect(candidates.map(\.name) == ["Activity Monitor", "Spotify"])
        source.windowPIDs = owners([29])
        #expect(source.windowPIDs == [501, 502])
        #expect(await WindowlessApps.quit(candidates, in: source) == 0)
        #expect(source.quitting.isEmpty)
    }

    @Test func visibleOrAmbiguousWindowsRemainProtected() {
        let frame = CGRect(x: 0, y: 0, width: 1298, height: 913)
        let items: [WindowlessApps.Surface] = [
            .init(pid: 10, id: 1, level: 0, onScreen: true, bounds: frame),
            .init(pid: 11, id: 2, level: 0, onScreen: false, bounds: frame),
            .init(pid: 12, id: 3, level: 0, onScreen: false, bounds: frame),
            .init(pid: 13, id: 4, level: 0, onScreen: false, bounds: frame),
            .init(pid: 14, id: 1, level: 3, onScreen: false, bounds: frame),
            .init(pid: 15, id: 1, level: 0, onScreen: false, bounds: nil),
            .init(pid: 16, id: nil, level: 0, onScreen: false, bounds: frame),
        ]
        let owners = WindowlessApps.windowOwners(items, visibleDesktops: [1], screenWidths: [3840], primaryHeight: 2160) { id in
            switch id {
                case 1: [1]
                case 2: []
                case 3: [1, 29]
                default: nil
            }
        }
        #expect(owners == [10, 11, 12, 13, 14, 15, 16])
    }

    @Test func hideListProtectsAppsAtReviewAndAtConfirmation() async {
        let source = Fake()
        source.running = [app(21, id: "com.jetson.24hourwallpaper-setapp", name: "24 Hour Wallpaper"), app(22, name: "Spotify")]
        source.axClear = [21, 22]
        var settings = WindowDeckConfig()
        settings.hideWindowlessApps = ["COM.JETSON.24HOURWALLPAPER-SETAPP", "spotify"]
        #expect(await WindowlessApps.candidates(in: source, settings: settings).isEmpty)
        #expect(await WindowlessApps.quit(source.running, in: source, settings: settings) == 0)
        #expect(source.quitting.isEmpty && source.checked.isEmpty)
    }

    @Test func openingAnAppRequestsReopenAndFocusWithoutLaunchingAnotherCopy() {
        let request = WindowDeck.reopenConfiguration()
        #expect(request.activates)
        #expect(!request.createsNewApplicationInstance)
        #expect(!request.allowsRunningApplicationSubstitution)
        #expect(!request.addsToRecentItems)
    }

    @Test func protectedAppsAreExcludedEvenFromInjectedSelections() async {
        let fake = Fake()
        let blocked = [app(0), app(1), app(myPid), app(3, id: "com.apple.finder"), app(4, id: "com.apple.dock"),
                       app(5, id: "com.apple.loginwindow"), app(6, id: "dev.pacurar.airframe.companion"), app(7, id: "")]
        fake.running = blocked
        fake.axClear = Set(blocked.map(\.pid))
        #expect(await WindowlessApps.candidates(in: fake).isEmpty)
        #expect(await WindowlessApps.quit(blocked, in: fake) == 0)
        #expect(fake.checked.isEmpty)
        #expect(fake.quitting.isEmpty)
    }

    @Test func rechecksReviewedLaunchAndWindowOwnershipBeforeEveryQuit() async {
        let fake = Fake()
        fake.running = (2...8).map { app($0) }
        fake.axClear = Set(fake.running.map(\.pid))
        let reviewed = await WindowlessApps.candidates(in: fake)
        fake.running[0] = app(2, at: 2)
        fake.running.append(app(9))
        fake.managed = [3]
        fake.windowPIDs = [4]
        fake.axClear.remove(5)
        fake.axClear.insert(9)
        fake.refusal = [6]
        fake.running.removeAll { $0.pid == 8 }
        #expect(await WindowlessApps.quit(reviewed + reviewed, in: fake) == 1)
        #expect(Set(fake.quitting.map(\.pid)) == [6, 7])
        #expect(fake.quitting.count == 2)
    }

    @Test func detectsWindowOrRelaunchDuringAsyncProbe() async {
        let fake = Fake()
        fake.running = [app(3), app(4)]
        fake.axClear = [3, 4]
        let reviewed = fake.running
        let relaunched = app(4, at: 20)
        fake.onProbe = { [weak fake] in
            fake?.managed.insert(3)
            fake?.running = [relaunched]
        }
        #expect(await WindowlessApps.quit(reviewed, in: fake) == 0)
        #expect(fake.quitting.isEmpty)
    }

    @Test func chromeAfterClosingItsLastWindowStillRequiresAXAndRechecksBeforeQuitting() async throws {
        let source = Fake()
        source.running = [app(501, id: "com.google.Chrome", name: "Google Chrome")]
        var rows: [[String: Any]] = (1...4).map { id in
            [kCGWindowOwnerPID as String: 501, kCGWindowNumber as String: id, kCGWindowLayer as String: 0,
             kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": 3840, "Height": 30]]
        }
        rows.append([kCGWindowOwnerPID as String: 501, kCGWindowNumber as String: 5, kCGWindowLayer as String: 0,
                     kCGWindowName as String: "", kCGWindowBounds as String: ["X": 0, "Y": 1660, "Width": 500, "Height": 500]])
        let items = try #require(WindowlessApps.surfaces(rows, checking: [501]))
        #expect(items.count == 5)
        source.windowPIDs = WindowlessApps.windowOwners(items, visibleDesktops: [1], screenWidths: [3840], primaryHeight: 2160) { _ in [] }
        #expect(source.windowPIDs == [])
        #expect(await WindowlessApps.candidates(in: source).isEmpty)
        source.axClear = [501]
        let reviewed = await WindowlessApps.candidates(in: source)
        #expect(reviewed == source.running)
        source.axClear = []
        #expect(await WindowlessApps.quit(reviewed, in: source) == 0)
        source.axClear = [501]
        source.windowPIDs = WindowlessApps.windowOwners(items, visibleDesktops: [1], screenWidths: [3840], primaryHeight: 2160) {
            $0 == 5 ? [29] : []
        }
        #expect(source.windowPIDs == [501])
        #expect(await WindowlessApps.quit(reviewed, in: source) == 0)
        #expect(source.quitting.isEmpty)
    }

    @Test func onlyAnExplicitlyUntitledUnassignedHelperAtTheAppKitOriginIsDiscounted() throws {
        var row: [String: Any] = [kCGWindowOwnerPID as String: 501, kCGWindowNumber as String: 5, kCGWindowLayer as String: 0,
                                  kCGWindowBounds as String: ["X": 0, "Y": 1660, "Width": 500, "Height": 500]]
        func owners(_ row: [String: Any], height: CGFloat? = 2160, visible: Set<UInt64> = [1], spaces: Set<UInt64>? = []) throws -> Set<pid_t> {
            let items = try #require(WindowlessApps.surfaces([row], checking: [501]))
            return WindowlessApps.windowOwners(items, visibleDesktops: visible, screenWidths: [3840], primaryHeight: height) { _ in spaces }
        }
        #expect(try owners(row) == [501])
        row[kCGWindowName as String] = "Document"
        #expect(try owners(row) == [501])
        row[kCGWindowName as String] = ""
        #expect(try owners(row) == [])
        #expect(try owners(row, height: nil) == [501])
        #expect(try owners(row, height: 2330) == [501])
        #expect(try owners(row, visible: []) == [501])
        #expect(try owners(row, spaces: nil) == [501])
        #expect(try owners(row, spaces: [2]) == [501])
        row[kCGWindowIsOnscreen as String] = true
        #expect(try owners(row) == [501])
        row[kCGWindowIsOnscreen as String] = false
        row[kCGWindowBounds as String] = ["X": 10, "Y": 1660, "Width": 500, "Height": 500]
        #expect(try owners(row) == [501])
        row[kCGWindowBounds as String] = ["X": 0, "Y": 1660, "Width": 600, "Height": 500]
        #expect(try owners(row) == [501])
    }
}
