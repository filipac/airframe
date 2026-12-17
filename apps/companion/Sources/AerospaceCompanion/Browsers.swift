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
    /// Chromium and Ardia expose stable tab IDs. Positions can change while the overlay is open.
    var scriptId: String? = nil

    var id: String { "\(windowKey)|\(scriptId.map { "tab:\($0)" } ?? "index:\(index)")" }
    var windowKey: String { "\(bundleId)|\(windowId)" }
    var usageKey: String { Self.usageKey(bundleId: bundleId, url: url) }
    static func usageKey(bundleId: String, url: String) -> String { "\(bundleId)|\(url)" }
    var displayTitle: String { title.isEmpty ? (url.isEmpty ? "New tab" : url) : title }

    var host: String {
        guard let host = URL(string: url)?.host else { return url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Lists and controls browser tabs through each browser's scripting interface.
/// Needs the Automation permission per browser; macOS asks the first time a browser is queried.
enum Browsers {
    enum Kind: String {
        case safari, chromium, ardia
    }

    static let known: [String: Kind] = [
        "com.apple.Safari": .safari,
        "com.apple.SafariTechnologyPreview": .safari,
        "net.imput.helium": .chromium,
        "com.ardia.browser": .ardia,
        "com.google.Chrome": .chromium,
        "com.google.Chrome.canary": .chromium,
        "org.chromium.Chromium": .chromium,
        "com.brave.Browser": .chromium,
        "com.microsoft.edgemac": .chromium,
        "com.vivaldi.Vivaldi": .chromium,
        "company.thebrowser.Browser": .chromium,
    ]

    static let listScript = """
    function run(argv) {
      var app = Application(argv[0]), safari = argv[1] === 'safari', out = [];
      if (!app.running()) return '[]';
      var wins = app.windows(), failure = null;
      for (var i = 0; i < wins.length; i++) {
        try {
          var w = wins[i], tabs = w.tabs;
          var urls = [], titles = [], ids = [], active = 0;
          try {
            urls = tabs.url();
            titles = safari ? tabs.name() : tabs.title();
            if (!Array.isArray(urls) || !Array.isArray(titles)) throw Error('Read individual tabs');
            if (!safari) { try { ids = tabs.id().map(String); } catch (e) {} }
          } catch (e) {
            // Some scripting bridges only implement individual property reads.
            var items = tabs();
            urls = []; titles = []; ids = [];
            for (var t = 0; t < items.length; t++) {
              urls.push(items[t].url() || '');
              titles.push((safari ? items[t].name() : items[t].title()) || '');
              if (!safari) { try { ids[t] = String(items[t].id()); } catch (e) {} }
            }
          }
          if (!urls.length) continue;
          if (argv[1] === 'ardia') {
            try { active = ids.indexOf(String(w.activeTab().id())) + 1; } catch (e) {}
          }
          if (!active) active = safari ? w.currentTab().index() : w.activeTabIndex();
          var name = '';
          try { name = w.name(); } catch (e) {}
          out.push({id: String(w.id()), name: name, urls: urls, titles: titles, ids: ids, active: active});
        } catch (e) { failure = e; }
      }
      if (!out.length && failure) throw failure;
      return JSON.stringify(out);
    }
    """

    static let activeScript = """
    function run(argv) {
      var app = Application(argv[0]), safari = argv[1] === 'safari', out = [];
      if (!app.running()) return '[]';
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

    static let actScript = """
    function run(argv) {
      var app = Application(argv[0]), safari = argv[1] === 'safari';
      if (!app.running()) throw Error('Browser closed');
      var wins = app.windows(), w = null, index = parseInt(argv[4]);
      for (var i = 0; i < wins.length; i++) {
        if (String(wins[i].id()) === argv[3]) { w = wins[i]; break; }
      }
      if (!w) throw Error('Browser window closed');
      var tabs = w.tabs();
      if (argv[5] && (!tabs[index - 1] || String(tabs[index - 1].id()) !== argv[5])) {
        index = 0;
        try { index = w.tabs.id().map(String).indexOf(argv[5]) + 1; }
        catch (e) {
          for (var t = 0; t < tabs.length; t++) {
            if (String(tabs[t].id()) === argv[5]) { index = t + 1; break; }
          }
        }
      }
      if (!index || !tabs[index - 1]) throw Error('Browser tab closed');
      var tab = tabs[index - 1];
      if (argv[2] === 'close') { tab.close(); return; }
      if (argv[1] === 'ardia') {
        // Ardia's window index is read-only. Its tab command selects and raises the window.
        tab.focus();
      } else {
        if (safari) { w.currentTab = tab; } else { w.activeTabIndex = index; }
        w.index = 1;
      }
      app.activate();
    }
    """

    private static func osascript(_ source: String, _ arguments: [String]) -> (ok: Bool, out: String, err: String) {
        let process = CompanionRuntime.current.childProcess()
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

    /// Match known bundle IDs first. A locally installed build may use a different ID but
    /// the same app name. Always send events to the running app's actual bundle identifier.
    static func kind(bundleId: String, name: String, installedName: String?, extra: [String: String]) -> Kind? {
        let names = [name, installedName].compactMap { $0 }
        let configured = extra[bundleId] ?? names.compactMap { extra[$0] }.first
        let isArdia = bundleId == "com.ardia.browser" || names.contains { $0.lowercased() == "ardia" }
        if let configured {
            guard let kind = Kind(rawValue: configured.lowercased()) else { return nil }
            return isArdia && kind == .chromium ? .ardia : kind
        }
        if let kind = known[bundleId] { return kind }
        if isArdia { return .ardia }
        return names.contains { $0.lowercased() == "helium" } ? .chromium : nil
    }

    /// Browsers that are running right now. Never launches one.
    static func running(extra: [String: String]) -> [(bundleId: String, name: String, kind: Kind)] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundleId = app.bundleIdentifier, !app.isTerminated else { return nil }
            let installedName = app.bundleURL?.deletingPathExtension().lastPathComponent
            let name = app.localizedName ?? installedName ?? bundleId
            guard let kind = kind(bundleId: bundleId, name: name, installedName: installedName, extra: extra),
                  seen.insert(bundleId).inserted else { return nil }
            return (bundleId, name, kind)
        }
    }

    static func parseTabs(_ windows: [[String: Any]], bundleId: String, name: String, kind: Kind) -> [BrowserTab] {
        var tabs: [BrowserTab] = []
        var seen = Set<String>()
        for window in windows {
            guard let windowId = window["id"] as? String, !windowId.isEmpty else { continue }
            let urls = window["urls"] as? [Any] ?? []
            let titles = window["titles"] as? [Any] ?? []
            let ids = window["ids"] as? [Any] ?? []
            let active = window["active"] as? Int ?? 0
            for (offset, url) in urls.enumerated() {
                let id = ids.indices.contains(offset) ? ids[offset] as? String : nil
                let tab = BrowserTab(bundleId: bundleId, app: name, kind: kind, windowId: windowId,
                                     windowTitle: window["name"] as? String ?? "", index: offset + 1,
                                     title: (titles.indices.contains(offset) ? titles[offset] as? String : nil) ?? "",
                                     url: url as? String ?? "", active: offset + 1 == active,
                                     scriptId: id?.isEmpty == false ? id : nil)
                if seen.insert(tab.id).inserted { tabs.append(tab) }
            }
        }
        return tabs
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
                tabs = parseTabs(windows, bundleId: browser.bundleId, name: browser.name, kind: browser.kind)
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
        osascript(actScript, actionArguments(for: tab, close: false)).ok
    }

    @discardableResult
    static func close(_ tab: BrowserTab) -> Bool {
        osascript(actScript, actionArguments(for: tab, close: true)).ok
    }

    static func actionArguments(for tab: BrowserTab, close: Bool) -> [String] {
        [tab.bundleId, tab.kind.rawValue, close ? "close" : "activate", tab.windowId, String(tab.index), tab.scriptId ?? ""]
    }
}
