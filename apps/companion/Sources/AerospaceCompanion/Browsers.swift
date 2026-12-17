import AppKit

struct BrowserTab: Identifiable, Equatable {
    let bundleId: String
    let app: String
    let kind: Browsers.Kind
    /// The browser's own window id, as text: Safari uses numbers (equal to the AeroSpace window id),
    /// Chromium browsers use strings.
    let windowId: String
    let windowTitle: String
    /// 1-based position in its window.
    let index: Int
    let title: String
    let url: String
    let active: Bool

    var id: String { "\(bundleId)|\(windowId)|\(index)" }
    var windowKey: String { "\(bundleId)|\(windowId)" }

    var host: String {
        guard let host = URL(string: url)?.host else { return url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Lists and controls browser tabs through each browser's scripting interface.
/// Needs the Automation permission per browser; macOS asks the first time a browser is queried.
enum Browsers {
    enum Kind: String {
        case safari, chromium
    }

    static let known: [String: Kind] = [
        "com.apple.Safari": .safari,
        "com.apple.SafariTechnologyPreview": .safari,
        "net.imput.helium": .chromium,
        "com.google.Chrome": .chromium,
        "com.google.Chrome.canary": .chromium,
        "org.chromium.Chromium": .chromium,
        "com.brave.Browser": .chromium,
        "com.microsoft.edgemac": .chromium,
        "com.vivaldi.Vivaldi": .chromium,
        "company.thebrowser.Browser": .chromium,
    ]

    private static let listScript = """
    function run(argv) {
      var app = Application(argv[0]), safari = argv[1] === 'safari', out = [];
      var wins = app.windows();
      for (var i = 0; i < wins.length; i++) {
        try {
          var w = wins[i], tabs = w.tabs;
          var urls = tabs.url();
          if (!urls || urls.length === 0) continue;
          var titles = safari ? tabs.name() : tabs.title();
          var active = safari ? w.currentTab().index() : w.activeTabIndex();
          var name = '';
          try { name = w.name(); } catch (e) {}
          out.push({id: String(w.id()), name: name, urls: urls, titles: titles, active: active});
        } catch (e) {}
      }
      return JSON.stringify(out);
    }
    """

    private static let activeScript = """
    function run(argv) {
      var app = Application(argv[0]), safari = argv[1] === 'safari', out = [];
      var wins = app.windows();
      for (var i = 0; i < wins.length; i++) {
        try {
          var w = wins[i];
          out.push({id: String(w.id()), url: safari ? w.currentTab().url() : w.activeTab().url()});
        } catch (e) {}
      }
      return JSON.stringify(out);
    }
    """

    private static let actScript = """
    function run(argv) {
      var app = Application(argv[0]), safari = argv[1] === 'safari';
      var wins = app.windows(), w = null, index = parseInt(argv[4]);
      for (var i = 0; i < wins.length; i++) {
        if (String(wins[i].id()) === argv[3]) { w = wins[i]; break; }
      }
      if (!w) return;
      if (argv[2] === 'close') { w.tabs[index - 1].close(); return; }
      if (safari) { w.currentTab = w.tabs[index - 1]; } else { w.activeTabIndex = index; }
      w.index = 1;
      app.activate();
    }
    """

    private static func osascript(_ source: String, _ arguments: [String]) -> (ok: Bool, out: String, err: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", source] + arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return (false, "", error.localizedDescription) }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding: outData, as: UTF8.self),
                String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Browsers that are running right now. Never launches one.
    static func running(extra: [String: String]) -> [(bundleId: String, name: String, kind: Kind)] {
        var kinds = known
        for (bundleId, kind) in extra { kinds[bundleId] = Kind(rawValue: kind.lowercased()) }
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundleId = app.bundleIdentifier, let kind = kinds[bundleId], seen.insert(bundleId).inserted
            else { return nil }
            return (bundleId, app.localizedName ?? bundleId, kind)
        }
    }

    /// Every tab of every running browser, plus a message when a browser could not be read.
    static func fetch(extra: [String: String]) -> (tabs: [BrowserTab], problem: String?) {
        let browsers = running(extra: extra)
        if browsers.isEmpty { return ([], "No supported browser is running") }
        var results = [(tabs: [BrowserTab], problem: String?)](repeating: ([], nil), count: browsers.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: browsers.count) { i in
            let browser = browsers[i]
            let result = osascript(listScript, [browser.bundleId, browser.kind.rawValue])
            var tabs: [BrowserTab] = []
            var problem: String?
            if result.ok, let data = result.out.data(using: .utf8),
               let windows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
                for window in windows {
                    let urls = window["urls"] as? [Any] ?? []
                    let titles = window["titles"] as? [Any] ?? []
                    let active = window["active"] as? Int ?? 0
                    for (offset, url) in urls.enumerated() {
                        tabs.append(BrowserTab(
                            bundleId: browser.bundleId, app: browser.name, kind: browser.kind,
                            windowId: window["id"] as? String ?? "",
                            windowTitle: window["name"] as? String ?? "",
                            index: offset + 1,
                            title: (titles.indices.contains(offset) ? titles[offset] as? String : nil) ?? "",
                            url: url as? String ?? "",
                            active: offset + 1 == active
                        ))
                    }
                }
            } else if result.err.contains("-1743") || result.err.lowercased().contains("not authorized") {
                problem = "Allow AeroSpace Companion to control \(browser.name): "
                    + "System Settings → Privacy & Security → Automation"
            } else {
                problem = "\(browser.name): \(result.err.isEmpty ? "could not read tabs" : result.err)"
            }
            lock.lock(); results[i] = (tabs, problem); lock.unlock()
        }
        return (results.flatMap(\.tabs), results.compactMap(\.problem).first)
    }

    /// Just the active tab of each window of one browser, front to back. Much cheaper than `fetch`.
    static func activeTabs(bundleId: String, kind: Kind) -> [(bundleId: String, windowKey: String, url: String)] {
        let result = osascript(activeScript, [bundleId, kind.rawValue])
        guard result.ok, let data = result.out.data(using: .utf8),
              let windows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            guard let id = window["id"] as? String, let url = window["url"] as? String else { return nil }
            return (bundleId, "\(bundleId)|\(id)", url)
        }
    }

    /// Makes the tab current, raises its window and brings the browser forward.
    @discardableResult
    static func activate(_ tab: BrowserTab) -> Bool {
        osascript(actScript, [tab.bundleId, tab.kind.rawValue, "activate", tab.windowId, String(tab.index)]).ok
    }

    @discardableResult
    static func close(_ tab: BrowserTab) -> Bool {
        osascript(actScript, [tab.bundleId, tab.kind.rawValue, "close", tab.windowId, String(tab.index)]).ok
    }
}
