import AppKit

// One binary, two roles:
//   aerospace-companion daemon   long-lived process that owns the overlay
//   aerospace-companion toggle   tiny client that pokes the daemon (and starts it if needed)

let portName = CompanionRuntime.current.controlPort as CFString

enum Message: Int32 {
    case toggle = 1, show, hide, quit, probeTabs, browser
}

@MainActor var controller: OverlayController?

@MainActor func runDaemon(showOnLaunch: Bool, browser: Bool = false) -> Never {
    let callback: CFMessagePortCallBack = { _, messageId, _, _ in
        let message = Message(rawValue: messageId)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                switch message {
                case .toggle: controller?.toggle()
                case .show: controller?.show()
                case .browser: controller?.toggleBrowser()
                case .hide: controller?.hide()
                case .probeTabs:
                    // Reads tabs under the app's own identity (so its Automation grant is what gets tested).
                    DispatchQueue.global().async {
                        let (tabs, problem) = Browsers.fetch(extra: Config.load().0.browsers ?? [:])
                        var lines = ["problem: \(problem ?? "none")", "tabs: \(tabs.count)"]
                        for (key, group) in Dictionary(grouping: tabs, by: \.windowKey).sorted(by: { $0.key < $1.key }) {
                            lines.append("\(key): \(group.count) tabs, active: \(group.first { $0.active }?.host ?? "?")")
                        }
                        try? lines.joined(separator: "\n").write(toFile: "/tmp/aerospace-companion-tabs.txt",
                                                                  atomically: true, encoding: .utf8)
                    }
                case .quit:
                    controller?.shutdown()
                    NSApp.terminate(nil)
                case nil: break
                }
            }
        }
        return nil
    }
    guard let port = CFMessagePortCreateLocal(nil, portName, callback, nil, nil) else {
        // Another daemon already owns the port.
        if showOnLaunch { _ = send(browser ? .browser : .show) }
        exit(0)
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // Window previews need Screen Recording; ask once, at startup, rather than on first use.
    Thumbnails.requestAccess()
    // Unread badges are read from the Dock, which needs Accessibility. Optional: without it, no badges.
    Badges.requestAccess()
    controller = OverlayController(warmUp: !showOnLaunch)
    if showOnLaunch { controller?.show(browser: browser) }
    app.run()
    exit(0)
}

func send(_ message: Message) -> Bool {
    guard let remote = CFMessagePortCreateRemote(nil, portName) else { return false }
    return CFMessagePortSendRequest(remote, message.rawValue, nil, 1, 0, nil, nil) == kCFMessagePortSuccess
}

func spawnDaemon(show: Bool, browser: Bool = false) {
    let process = CompanionRuntime.current.daemonProcess(show: show, browser: browser)
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch {
        FileHandle.standardError.write(Data("Cannot start daemon: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first ?? "" {
case "":
    // Opened like an app (Finder, or "Quit & Reopen" after granting a permission): become the daemon.
    if !send(.show) { MainActor.assumeIsolated { runDaemon(showOnLaunch: true) } }
case "daemon":
    MainActor.assumeIsolated {
        runDaemon(showOnLaunch: arguments.contains("--show"), browser: arguments.contains("--browser"))
    }
case "toggle":
    if !send(.toggle) { spawnDaemon(show: true) }
case "show":
    if !send(.show) { spawnDaemon(show: true) }
case "browser":
    if !send(.browser) { spawnDaemon(show: true, browser: true) }
case "start":
    if CFMessagePortCreateRemote(nil, portName) == nil { spawnDaemon(show: false) }
case "hide":
    _ = send(.hide)
case "quit":
    _ = send(.quit)
case "scene":
    // Restore a saved scene without opening the overlay: `aerospace-companion scene <name>`.
    let scenes = MainActor.assumeIsolated { Store().scenes }
    DispatchQueue.global(qos: .userInitiated).async {
        guard arguments.count > 1,
              let scene = scenes.first(where: { $0.name.lowercased() == arguments[1].lowercased() }) else {
            print("usage: aerospace-companion scene <name>   (saved: \(scenes.map(\.name).joined(separator: ", ")))")
            exit(1)
        }
        let client = ManagerClient.live
        let snapshot = client.fetch(hideBackgroundTabs: Config.load().0.hideBackgroundTabs != false)
        guard let session = snapshot.session else {
            print(snapshot.selection.label)
            exit(1)
        }
        let plan = scene.plan(in: snapshot)
        let result = client.execute(plan.commands, on: session)
        print("\(session.name) · \(scene.name) · moved \(result.completed)\(plan.skipped)")
        if let error = result.error { print(error); exit(1) }
        exit(plan.skipped.isEmpty ? 0 : 2)
    }
    dispatchMain()
case "identity":
    // Verify which daemon a packaged or symlinked shortcut would contact, without messaging it.
    print(CompanionRuntime.current.controlPort)
case "manager":
    // Safe diagnostic. No scene restore, window titles, preferences, widgets, or daemon start.
    DispatchQueue.global(qos: .userInitiated).async {
        let snapshot = ManagerClient.live.fetch(hideBackgroundTabs: false)
        print("\(snapshot.selection.label) · \(snapshot.monitors.count) monitors · \(snapshot.workspaces.count) workspaces · \(snapshot.windows.count) windows")
        exit(snapshot.session == nil ? 1 : 0)
    }
    dispatchMain()
case "probe-tabs":
    _ = send(.probeTabs)
case "debug":
    // Prints what the non-visual features would do, without changing anything.
    let snapshot = ManagerClient.live.fetch(hideBackgroundTabs: Config.load().0.hideBackgroundTabs != false)
    let rules = ManagerClient.live.homeRules(for: snapshot)
    MainActor.assumeIsolated {
        print("windows: \(snapshot.windows.count) shown, \(snapshot.hiddenTabs) background tabs hidden; Fork shown: \(snapshot.windows.filter { $0.app == "Fork" }.count)")
        let store = Store()
        print("bundle id: \(Bundle.main.bundleIdentifier ?? "none"), pinned: \(store.pinned), scenes: \(store.scenes.map(\.name))")
        // Typed-input editing, exercised with synthetic key events.
        @MainActor func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                            windowNumber: 0, context: nil, characters: characters,
                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                store.handleKey(event)
            }
        }
        store.begin(.search)
        key("a", 0); key("b", 11); key(" ", 49); key("c", 8)
        var steps = ["typed: \"\(store.pending?.buffer ?? "-")\""]
        key("", 51, .option); steps.append("⌥⌫: \"\(store.pending?.buffer ?? "-")\"")
        key("a", 0, .command); steps.append("⌘A selected: \(store.inputSelected)")
        key("x", 7); steps.append("then x: \"\(store.pending?.buffer ?? "-")\" selected: \(store.inputSelected)")
        key("a", 0, .command); key("", 51); steps.append("⌘A ⌫: \"\(store.pending?.buffer ?? "-")\" still open: \(store.pending != nil)")
        print("editing: " + steps.joined(separator: " | "))
        if let item = LemonMoney.fetch().summary?.upcoming.items.first {
            let url = item.meetURL(authUser: Config.load().0.lemonAuthUser)?.absoluteString ?? "none"
            print("lemon: first upcoming opens " + url.replacingOccurrences(
                of: "[a-z]{3}-[a-z]{4}-[a-z]{3}", with: "xxx-xxxx-xxx", options: .regularExpression))
        }
        let ignoredMail = Config.load().0.mailIgnore ?? []
        if let mail = SparkMail.fetch(ignoring: ignoredMail) {
            print("mail (ignoring \(ignoredMail.count) accounts, \(SparkMail.fetch()?.total ?? 0) unread before filtering): \(mail.total) unread \(mail.byCategory.sorted { $0.key < $1.key }), \(mail.items.count) listed, newest \(mail.items.first?.age ?? "-"), first is people: \(mail.items.first?.category == 1)")
        } else { print("mail: unavailable") }
        let (config, problem) = Config.load()
        print("config: \(config.apps?.count ?? 0) apps, \(config.commands?.count ?? 0) commands, problem: \(problem ?? "none")")
        for entry in config.commands ?? [] {
            print("  custom \(entry.title): key \(entry.key.flatMap(Key.init(config:))?.label ?? "-")")
        }
        print("home rules: \(rules.count)")
        for rule in rules { print("  \(rule.appId ?? "~" + (rule.appNamePattern ?? "?")) -> \(rule.workspace)") }
        for window in snapshot.windows {
            if let rule = rules.first(where: { $0.matches(window) }), rule.workspace != window.workspace {
                print("  tidy would move \(window.app) from \(window.workspace) to \(rule.workspace)")
            }
        }
        print("accessibility: \(Badges.permitted), badges: \(Badges.fetch())")
        let scene = Scene(name: "test", snapshot: snapshot)
        print("scene of current layout restores with \(scene.plan(in: snapshot).commands.count) moves (expect 0)")
        var shuffled = snapshot
        if let first = snapshot.windows.first {
            shuffled.windows[0] = AWindow(id: first.id + 100_000, nativeId: first.nativeId.map { $0 + 100_000 }, app: first.app, bundleId: first.bundleId,
                                          title: first.title, workspace: "ELSEWHERE", layout: first.layout,
                                          fullscreen: false, session: first.session)
            print("after relaunching \(first.app) elsewhere: \(scene.plan(in: shuffled).commands)")
        }
        let hints = Store.makeHints(for: snapshot.windows.map(\.id))
        print("hints: \(hints.values.sorted().joined(separator: " "))")
        print("30 hints: \(Store.makeHints(for: Array(0..<30)).values.sorted().prefix(8).joined(separator: " ")) … unique: \(Set(Store.makeHints(for: Array(0..<30)).values).count)")
    }
case "render":
    // Debug aid: draw the overlay offscreen into a PNG. `render out.png [width height] [keys]`
    let snapshot = ManagerClient.live.fetch(hideBackgroundTabs: Config.load().0.hideBackgroundTabs != false)
    MainActor.assumeIsolated {
        let width = arguments.count > 3 ? Double(arguments[2]) ?? 1920 : 1920
        let height = arguments.count > 3 ? Double(arguments[3]) ?? 1080 : 1080
        renderOverlay(to: arguments.count > 1 ? arguments[1] : "overlay.png",
                      size: NSSize(width: width, height: height),
                      typing: arguments.count > 4 ? arguments[4] : "", snapshot: snapshot)
    }
default:
    print("""
    usage: aerospace-companion [toggle|browser|show|hide|start|quit|identity|manager|scene NAME]

      toggle   show or hide the overlay (default; starts the daemon if needed)
      show     show the overlay
      browser  open the overlay straight in browser-tab mode (press again to close)
      scene    restore a saved scene by name
      hide     hide the overlay
      start    start the background process without showing anything
      quit     stop the background process
    """)
}
