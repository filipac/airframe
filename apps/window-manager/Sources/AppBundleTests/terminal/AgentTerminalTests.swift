@testable import AppBundle
import AppKit
import Common
import Testing

struct AgentTerminalTests {
    private let external = CGRect(x: -3840, y: -50, width: 3840, height: 2120)
    private let laptop = CGRect(x: 0, y: 29, width: 1440, height: 850)

    @Test func defaultsAndCustomSizesUseTheVisibleAreaOnAnyDisplay() {
        let geometry = AgentTerminalGeometry()
        let settings = AgentTerminalConfig()
        for screen in [external, laptop, CGRect(x: 1920, y: -190, width: 1200, height: 2200)] {
            let frame = geometry.target(on: screen, settings: settings)
            #expect(frame.width == (screen.width * 0.64).rounded())
            #expect(frame.height == (screen.height * 0.65).rounded())
            #expect(abs(frame.midX - screen.midX) <= 0.5)
            #expect(abs(frame.midY - screen.midY) <= 0.5)
            #expect(screen.contains(frame))
        }
        let custom = AgentTerminalConfig(widthPercent: 50, heightPercent: 75, durationMS: 0)
        #expect(geometry.target(on: external, settings: custom).size == CGSize(width: 1920, height: 1590))
    }

    @Test func remembersOnlyTheResizedDimensionsAndAlwaysCenters() throws {
        var geometry = AgentTerminalGeometry()
        let original = geometry.target(on: external, settings: .init())
        let userSize = CGSize(width: 2111, height: 1081)
        #expect(geometry.recordResize(to: userSize, from: original.size) == true)
        let encoded = try JSONEncoder().encode(try #require(geometry.preferred))
        var restored = AgentTerminalGeometry(preferred: try JSONDecoder().decode(CGSize.self, from: encoded))
        let smaller = restored.target(on: laptop, settings: .init())
        #expect(smaller == laptop)
        #expect(restored.recordResize(to: laptop.size, from: smaller.size) == false)
        #expect(restored.target(on: external, settings: .init()).size == userSize)
        #expect(restored.recordResize(to: CGSize(width: 1290, height: 850), from: smaller.size) == true)
        let larger = restored.target(on: external, settings: .init())
        #expect(larger.size == CGSize(width: 1290, height: 1081))
        #expect(abs(larger.midX - external.midX) <= 0.5 && abs(larger.midY - external.midY) <= 0.5)
    }

    @Test func rememberedSizesFollowDisplaysAcrossReorderingAndRelaunch() throws {
        let main = AgentTerminalDisplay(id: "main", bounds: CGRect(x: 0, y: 30, width: 3840, height: 2130))
        let secondary = AgentTerminalDisplay(id: "left", bounds: CGRect(x: -1920, y: 764, width: 1920, height: 1080))
        let original = CGSize(width: 1969, height: 1287)
        var sizes = AgentTerminalSizes(stored: nil, legacy: try JSONEncoder().encode(original), main: main)
        #expect(sizes.target(on: main, settings: .init()).size == original)
        let first = sizes.target(on: secondary, settings: .init())
        #expect(first.size == CGSize(width: 1229, height: 702))
        let smaller = CGSize(width: 1160, height: 666)
        let didResize = sizes.recordResize(to: smaller, from: first.size, on: secondary)
        #expect(didResize)
        let saved = try JSONEncoder().encode(sizes.preferred)
        let restored = AgentTerminalSizes(stored: saved, legacy: nil, main: secondary)
        let moved = AgentTerminalDisplay(id: "left", bounds: secondary.bounds.offsetBy(dx: 5760, dy: -610))
        let target = restored.target(on: moved, settings: .init())
        #expect(target.size == smaller)
        #expect(target.midX == moved.bounds.midX)
        #expect(target.midY == moved.bounds.midY)
        #expect(restored.target(on: main, settings: .init()).size == original)
        let sameModel = AgentTerminalDisplay(id: "right", bounds: secondary.bounds)
        #expect(restored.target(on: sameModel, settings: .init()) == first)
    }

    @Test func oversizedLegacySizeDoesNotFillASmallerMainDisplay() throws {
        let display = AgentTerminalDisplay(id: "small", bounds: laptop)
        let large = try JSONEncoder().encode(CGSize(width: 1969, height: 1287))
        let sizes = AgentTerminalSizes(stored: nil, legacy: large, main: display)
        #expect(sizes.preferred.isEmpty)
        #expect(sizes.target(on: display, settings: .init()).width == (laptop.width * 0.64).rounded())
    }

    @Test func launcherPaneDoesNotMakeAnIndependentLoginShellLookNested() {
        var environment = [
            "HERDR_ENV": "1", "HERDR_BIN_PATH": "/bin/herdr", "HERDR_SOCKET_PATH": "socket",
            "HERDR_WORKSPACE_ID": "w1", "HERDR_TAB_ID": "w1:t1", "HERDR_PANE_ID": "w1:p1",
            "PATH": "/bin", "SHELL": "/bin/zsh", "HERDR_CONFIG_DIR": "custom",
        ]
        detachFromLauncherPane(environment: environment) { environment.removeValue(forKey: $0) }
        #expect(environment == ["PATH": "/bin", "SHELL": "/bin/zsh", "HERDR_CONFIG_DIR": "custom"])
    }

    @Test func noninteractiveBuildColorSettingStaysOutOfTheTerminal() {
        var runner = ["TERM": "dumb", "NO_COLOR": "1"]
        detachFromLauncherPane(environment: runner) { runner.removeValue(forKey: $0) }
        #expect(runner["NO_COLOR"] == nil)
        var interactive = ["TERM": "xterm-ghostty", "NO_COLOR": "1"]
        detachFromLauncherPane(environment: interactive) { interactive.removeValue(forKey: $0) }
        #expect(interactive["NO_COLOR"] == "1")
    }

    @Test func transientAndInvalidSizesDoNotReplaceTheSavedPreference() {
        let saved = CGSize(width: 1000, height: 750)
        var geometry = AgentTerminalGeometry(preferred: saved)
        for size in [CGSize.zero, CGSize(width: -100, height: 900), CGSize(width: CGFloat.nan, height: 300),
                     CGSize(width: 1200, height: CGFloat.infinity)] {
            #expect(AgentTerminalGeometry(preferred: size).preferred == nil)
            #expect(geometry.recordResize(to: size, from: saved) == false)
        }
        #expect(geometry.recordResize(to: CGSize(width: 999.5, height: 750), from: saved) == false)
        #expect(geometry.preferred == saved)
    }

    @Test func zoomRemainsCenteredAndHasAnExactFullSizeEndpoint() {
        let target = AgentTerminalGeometry().target(on: external, settings: .init())
        let frames = (0...12).map { AgentTerminalGeometry.zoom(target, progress: Double($0) / 12) }
        #expect(frames[0].width == (target.width * 0.88).rounded())
        #expect(frames.last == target)
        #expect(frames.map(\.width) == frames.map(\.width).sorted())
        #expect(Set(frames.map(\.width)).count >= 8)
        for frame in frames {
            #expect(target.contains(frame))
            #expect(abs(frame.midX - target.midX) <= 0.5 && abs(frame.midY - target.midY) <= 0.5)
        }
    }

    @Test func agentIdentityRequiresASpecificGhosttyLaunch() throws {
        let timestamp = Date(timeIntervalSinceReferenceDate: 700_000_123.15)
        let bundle = AgentTerminalIdentity.bundleID
        let actual = try #require(AgentTerminalIdentity(pid: 100, launched: timestamp, bundleID: bundle))
        let data = try JSONEncoder().encode(actual)
        #expect(try JSONDecoder().decode(AgentTerminalIdentity.self, from: data) == actual)
        #expect(AgentTerminalIdentity(pid: 101, launched: timestamp, bundleID: bundle) != actual)
        #expect(AgentTerminalIdentity(pid: 100, launched: timestamp.addingTimeInterval(1), bundleID: bundle) != actual)
        #expect(AgentTerminalIdentity(pid: 100, launched: timestamp, bundleID: "test.other") == nil)
        #expect(AgentTerminalIdentity(pid: 100, launched: nil, bundleID: bundle) == nil)
        #expect(AgentTerminalIdentity(pid: 0, launched: timestamp, bundleID: bundle) == nil)
    }

    @Test func launchUsesAnIndependentQuickTerminalAndNoGlobalBinding() {
        let size = CGSize(width: 1152, height: 800)
        let args = AgentTerminalIdentity.arguments(initial: size, screen: external.size)
        #expect(args.contains("--initial-window=false"))
        #expect(args.contains("--window-save-state=never"))
        #expect(args.contains("--quick-terminal-autohide=false"))
        #expect(args.contains("--quick-terminal-position=center"))
        #expect(args.contains("--quick-terminal-space-behavior=move"))
        #expect(args.contains("--quick-terminal-animation-duration=0"))
        #expect(args.contains("--quick-terminal-size=1152px,800px"))
        #expect(args.contains("--keybind=f20=toggle_quick_terminal"))
        #expect(args.contains("--keybind=performable:super+k=clear_screen"))
        #expect(!args.contains { $0.contains("global:") || $0.contains("config-file") })
        let portrait = AgentTerminalIdentity.arguments(initial: size, screen: CGSize(width: 1200, height: 1920))
        #expect(portrait.contains("--quick-terminal-size=800px,1152px"))
    }

    @MainActor @Test func aUnitTestCanNeverLaunchGhosttyOrPostAKey() async {
        #expect(isUnitTest)
        #expect(await AgentTerminal.shared.toggle() != nil)
        #expect(!AgentTerminal.shared.owns(pid: 125))
    }
}
