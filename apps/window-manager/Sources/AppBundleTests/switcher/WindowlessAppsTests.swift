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

        func owners() async -> Set<pid_t>? { windowPIDs }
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
        #expect(WindowlessApps.windowOwners(nil) == nil)
        #expect(WindowlessApps.windowOwners([]) == nil)
        #expect(WindowlessApps.windowOwners([[kCGWindowLayer as String: 0]]) == nil)
    }

    @Test func countsOrdinaryHiddenFloatingModalAndOffscreenWindows() {
        let windows: [[String: Any]] = [0, 3, 8, 24].enumerated().map { index, level in
            [kCGWindowLayer as String: level, kCGWindowOwnerPID as String: index + 10,
             kCGWindowIsOnscreen as String: false, kCGWindowAlpha as String: 0]
        }
        #expect(WindowlessApps.windowOwners(windows) == [10, 11, 12])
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
}
