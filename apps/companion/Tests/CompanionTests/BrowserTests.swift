import AppKit
import JavaScriptCore
import XCTest
@testable import aerospace_companion

final class BrowserTests: XCTestCase {
    private let ardia = "com.ardia.browser"
    private let helium = "net.imput.helium"

    /// Simulate both scripting dictionaries inside JavaScriptCore. No osascript or Apple events.
    private func bridge(_ source: String, _ arguments: [String], bulk: Bool = true) throws -> JSContext {
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("""
        var calls = [], bulk = \(bulk);
        function Application(bundle) {
          calls.push(bundle);
          function tab(id, title, url) {
            return { id: () => id, title: () => title, url: () => url, name: () => title,
              focus: () => calls.push('focus:' + id), close: () => calls.push('close:' + id) };
          }
          var items = [tab('b', 'Design', 'https://example.com/design'), tab('a', 'Review', 'https://example.com')];
          var tabs = () => items;
          if (bulk) {
            tabs.id = () => items.map(t => t.id());
            tabs.url = () => items.map(t => t.url());
            tabs.title = () => items.map(t => t.title());
            tabs.name = tabs.title;
          }
          var w = { id: () => '42', name: () => 'Review', tabs: tabs,
                    activeTab: () => items[1], currentTab: () => ({index: () => 2}) };
          Object.defineProperty(w, 'activeTabIndex', {
            get: () => () => 2, set: value => calls.push('select:' + value)
          });
          Object.defineProperty(w, 'index', { set: value => {
            if (bundle === 'com.ardia.browser') throw Error('Read-only window index');
            calls.push('raise:' + value);
          }});
          return { running: () => true, windows: () => [w], activate: () => calls.push('activate') };
        }
        """)
        context.evaluateScript(source)
        let json = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
        context.evaluateScript("var result = run(\(json))")
        return context
    }

    private func calls(_ context: JSContext) -> [String] {
        context.objectForKeyedSubscript("calls")?.toArray() as? [String] ?? []
    }

    private func tabs(_ bundleId: String, bulk: Bool = true) throws -> [BrowserTab] {
        let kind = try XCTUnwrap(Browsers.known[bundleId])
        let context = try bridge(Browsers.listScript, [bundleId, kind.rawValue], bulk: bulk)
        XCTAssertNil(context.exception)
        let text = try XCTUnwrap(context.objectForKeyedSubscript("result")?.toString())
        let windows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]])
        return Browsers.parseTabs(windows, bundleId: bundleId, name: kind == .ardia ? "Ardia" : "Helium", kind: kind)
    }

    func testBundleIDsInstalledNamesAndExplicitOverrides() {
        XCTAssertEqual(Browsers.kind(bundleId: ardia, name: "Ardia", installedName: nil, extra: [:]), .ardia)
        XCTAssertEqual(Browsers.kind(bundleId: helium, name: "Helium", installedName: nil, extra: [:]), .chromium)
        XCTAssertEqual(Browsers.kind(bundleId: "dev.alt", name: "Test", installedName: "Ardia", extra: [:]), .ardia)
        XCTAssertEqual(Browsers.kind(bundleId: "dev.alt", name: "Helium", installedName: nil, extra: [:]), .chromium)
        XCTAssertEqual(Browsers.kind(bundleId: "dev.alt", name: "Test", installedName: nil, extra: ["Test": "ardia"]), .ardia)
        XCTAssertEqual(Browsers.kind(bundleId: ardia, name: "Ardia", installedName: nil, extra: [ardia: "chromium"]), .ardia)
        XCTAssertNil(Browsers.kind(bundleId: "dev.unknown", name: "Ardia Helper", installedName: nil, extra: [:]))
        XCTAssertNil(Browsers.kind(bundleId: helium, name: "Helium", installedName: nil, extra: [helium: "off"]))
    }

    func testArdiaBulkAndIndividualReadsReturnTheSameBrowserScopedTabs() throws {
        let first = try tabs(ardia)
        let second = try tabs(helium)
        XCTAssertEqual(first, try tabs(ardia, bulk: false))
        XCTAssertEqual(first.map(\.scriptId), ["b", "a"])
        XCTAssertEqual(first.map(\.active), [false, true])
        XCTAssertEqual(first.map(\.app), ["Ardia", "Ardia"])
        XCTAssertEqual(Set((first + second).map(\.id)).count, 4)
        XCTAssertEqual(Set((first + second).map(\.usageKey)).count, 4)
        let result = try bridge(Browsers.activeScript, [ardia, "ardia"])
        XCTAssertTrue(result.objectForKeyedSubscript("result")?.toString().contains("https://example.com") == true)
    }

    func testArdiaFocusAndHeliumRaiseUseStableTabIDsAfterAReorder() throws {
        for bundle in [ardia, helium] {
            let tab = BrowserTab(bundleId: bundle, app: "", kind: try XCTUnwrap(Browsers.known[bundle]),
                                 windowId: "42", windowTitle: "", index: 1, title: "", url: "", active: false, scriptId: "a")
            let args = Browsers.actionArguments(for: tab, close: false)
            let context = try bridge(Browsers.actScript, args)
            XCTAssertNil(context.exception)
            XCTAssertEqual(calls(context), bundle == ardia
                           ? [ardia, "focus:a", "activate"]
                           : [helium, "select:2", "raise:1", "activate"])
            let close = try bridge(Browsers.actScript, Browsers.actionArguments(for: tab, close: true), bulk: false)
            XCTAssertNil(close.exception)
            XCTAssertEqual(calls(close), [bundle, "close:a"])
        }
    }

    func testDisappearingTabOrWindowDoesNotRedirectToAnotherTab() throws {
        for args in [[ardia, "ardia", "activate", "42", "1", "closed"],
                     [helium, "chromium", "close", "missing", "1", "b"]] {
            let context = try bridge(Browsers.actScript, args)
            XCTAssertNotNil(context.exception)
            XCTAssertEqual(calls(context), [args[0]])
        }
    }

    @MainActor
    func testSourceFilterAndRecentsNeverCrossBrowsersWithTheSameURL() throws {
        let store = Store(client: Fixtures.airframeClient(), interactive: false)
        let first = try XCTUnwrap(tabs(ardia).first)
        let second = try XCTUnwrap(tabs(helium).first)
        store.tabs = [first, second]
        XCTAssertEqual(store.tabSources.map(\.app), ["Ardia", "Helium"])
        store.tabQuery = "design"
        store.tabIndex = 1
        store.filterBrowser(ardia)
        XCTAssertEqual(store.filteredTabs, [first])
        XCTAssertEqual(store.tabIndex, 0)
        store.filterBrowser(nil)
        store.tabQuery = "helium design"
        XCTAssertEqual(store.filteredTabs, [second])
        XCTAssertEqual(Store.openTabUsage([first.url: 1], tabs: [first]), [first.usageKey: 1])
        XCTAssertTrue(Store.openTabUsage([first.url: 1], tabs: [first, second]).isEmpty)
        XCTAssertEqual(Store.openTabUsage([first.usageKey: 1], tabs: [first, second]), [first.usageKey: 1])
        let snapshot = Fixtures.airframeClient().fetch()
        XCTAssertNil(snapshot.browserWindow(for: first, activeTitle: "Design"))
        XCTAssertEqual(snapshot.browserWindow(for: second, activeTitle: "Design")?.id, 22)
    }

    /// Opt in to offscreen review with fixture data only. No configuration, accounts, browser
    /// processes, manager sockets or screen capture are consulted.
    @MainActor
    func testFixturePreviews() throws {
        let client = Fixtures.airframeClient(DeskPickerTests.state())
        let store = Store(client: client, interactive: false)
        var config = Config()
        config.moveMouse = false
        config.lemon = false
        config.mail = false
        store.prepareForShow(client.fetch(), config: config)
        store.tabs = try tabs(ardia) + tabs(helium)
        XCTAssertEqual(store.tabSources.map(\.app), ["Ardia", "Helium"])
        XCTAssertEqual(DeskPickerState(store.snap)?.desks.names, ["Home", "Work", "Writing Room"])
        guard let path = ProcessInfo.processInfo.environment["AIRFRAME_COMPANION_TEST_RENDER_DIR"] else { return }
        _ = NSApplication.shared
        let size = NSSize(width: 1280, height: 800)
        renderOverlay(to: path + "/desks.png", size: size, store: store)
        store.browserMode = true
        renderOverlay(to: path + "/browsers.png", size: size, store: store)
        for page in ["desks", "browsers"] {
            XCTAssertNotNil(NSImage(contentsOfFile: path + "/" + page + ".png"))
        }
    }
}
