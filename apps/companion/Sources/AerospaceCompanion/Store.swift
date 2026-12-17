import AppKit
import Combine

struct Status: Equatable {
    let command: String
    let error: String?
}

struct Pending: Equatable {
    let kind: PendingKind
    var buffer: String = ""
    /// Selected position in the recent-windows list.
    var index: Int = 0
}

@MainActor
final class Store: ObservableObject {
    @Published var snap = Snapshot()
    @Published var pending: Pending?
    @Published var status: Status?
    /// Id of the command that just ran, used to flash its button.
    @Published var flash: String?
    /// Window previews keyed by window id. Empty when Screen Recording is not granted.
    @Published var thumbnails: [Int: NSImage] = [:]
    @Published var previewsEnabled = Thumbnails.permitted
    /// Pinned workspace names, most important first. Persisted across launches.
    @Published var pinned: [String] = Store.defaults?.stringArray(forKey: "pinned") ?? [] {
        didSet { Store.defaults?.set(pinned, forKey: "pinned") }
    }
    /// Labels shown on windows while a hint mode is active.
    @Published var hints: [Int: String] = [:]
    /// Windows selected for a batch action.
    @Published var marked: Set<Int> = []
    /// Dock badge text by bundle id.
    @Published var badges: [String: String] = [:]
    @Published var scenes: [Scene] = Store.loadScenes() {
        didSet { Store.defaults?.set(try? JSONEncoder().encode(scenes), forKey: "scenes") }
    }
    @Published var config = Config()
    /// This month's lemon.io earnings from `lemon-money --json`, shown from cache and refreshed in the background.
    @Published var lemon: LemonSummary? = Store.cachedLemon()
    @Published var lemonUpdated: Date? = Store.defaults?.object(forKey: "lemonUpdated") as? Date
    @Published var lemonLoading = false
    @Published var lemonProblem: String?
    /// Unread mail from Spark; nil when Spark's data is not available or the widget is turned off.
    @Published var mail: MailSummary?
    /// Browser mode replaces the workspace view with every tab of every running browser.
    @Published var browserMode = false
    @Published var tabs: [BrowserTab] = []
    @Published var tabQuery = ""
    @Published var tabIndex = 0
    @Published var tabsLoading = false
    @Published var tabsProblem: String?
    /// Previews by tab URL, collected from tabs seen active. Memory only, never written to disk.
    @Published var tabPreviews: [String: NSImage] = [:]
    /// When each tab URL was last seen in use (unix time). Drives the "recently used" ordering.
    @Published private(set) var tabUsed: [String: Double] =
        Store.defaults?.dictionary(forKey: "tabUsed") as? [String: Double] ?? [:]
    /// The active tab URL last seen per browser window, to notice when you switch tabs.
    private var lastActiveTab: [String: String] = [:]
    /// True after ⌘A in a typed input: the next key replaces the whole text.
    @Published var inputSelected = false
    /// Columns in the tab grid, reported by the view so up/down move by a row.
    var tabColumns = 1
    @Published private(set) var canUndo = false

    var close: () -> Void = {}
    /// Counts opens, so a pointer move scheduled for one open cannot land in a later one.
    private(set) var showToken = 0
    /// Frames of window tiles and workspace cards inside the workspace list's scrolling content, keyed like
    /// `cursorTargetKey`. Content coordinates do not change when the list scrolls, only when it is laid out.
    var frames: [String: CGRect] = [:]
    /// Scrolls the workspace list so a content rect is visible and returns where that rect then is in
    /// overlay coordinates (top-left origin). Provided by the window controller.
    var reveal: (CGRect) -> CGRect? = { _ in nil }
    /// Moves the pointer to the middle of a rect given in overlay coordinates.
    var warp: (CGRect) -> Void = { _ in }
    /// Off for offscreen debug renders, which must not query browsers on the terminal's behalf.
    static var harvestsTabs = true

    /// One preferences domain whether run from the app bundle or as a bare binary. A suite named after
    /// the app's own bundle id cannot be opened (it returns nil), so the bundle uses `.standard`.
    private static let defaults: UserDefaults? = {
        let domain = "dev.aerospace-companion"
        return Bundle.main.bundleIdentifier == domain ? .standard : UserDefaults(suiteName: domain)
    }()
    private let work = DispatchQueue(label: "aerospace-companion.commands", qos: .userInteractive)
    private var groups: [CommandGroup] = []
    private var modes: [String] = []
    private var keyMap: [Key: Command] = [:]
    private var flashToken = 0
    private var capturing = false
    private var captureAgain = false
    /// Window ids, most recently focused first.
    private var recent: [Int] = []
    private var undoStack: [[[String]]] = []

    var commandGroups: [CommandGroup] { groups }

    private static func cachedLemon() -> LemonSummary? {
        guard let data = defaults?.data(forKey: "lemonCache") else { return nil }
        return try? JSONDecoder().decode(LemonSummary.self, from: data)
    }

    /// Re-runs `lemon-money` unless the numbers are fresh (under 4 hours old) or a refresh is forced. The command takes seconds, so the overlay
    /// never waits for it: the cached figures stay on screen until the new ones arrive.
    func refreshLemon(force: Bool = false) {
        guard config.lemon != false, LemonMoney.binary != nil, !lemonLoading else { return }
        if !force, let updated = lemonUpdated, Date().timeIntervalSince(updated) < 4 * 3600 { return }
        lemonLoading = true
        DispatchQueue.global(qos: .utility).async {
            let (summary, data, problem) = LemonMoney.fetch()
            DispatchQueue.main.async {
                self.lemonLoading = false
                self.lemonProblem = problem
                guard let summary else { return }
                self.lemon = summary
                self.lemonUpdated = Date()
                Store.defaults?.set(data, forKey: "lemonCache")
                Store.defaults?.set(self.lemonUpdated, forKey: "lemonUpdated")
            }
        }
    }

    /// Opens an interview's Google Meet in the default browser and closes the overlay.
    func openMeet(_ item: LemonSummary.Item) {
        guard let url = item.meetURL(authUser: config.lemonAuthUser) else { return }
        close()
        NSWorkspace.shared.open(url)
    }

    private static func loadScenes() -> [Scene] {
        guard let data = defaults?.data(forKey: "scenes") else { return [] }
        return (try? JSONDecoder().decode([Scene].self, from: data)) ?? []
    }

    // MARK: State

    func apply(_ snapshot: Snapshot) {
        let ids = Set(snapshot.windows.map(\.id))
        let windowsChanged = ids != Set(snap.windows.map(\.id))
        if snapshot != snap { snap = snapshot }
        if let focused = snapshot.focusedWindowId { noteFocus(focused) }
        if windowsChanged {
            recent.removeAll { !ids.contains($0) }
            if !marked.isSubset(of: ids) { marked.formIntersection(ids) }
            refreshThumbnails()
        }
        if groups.isEmpty || snapshot.modes != modes {
            modes = snapshot.modes
            rebuildCommands()
        }
    }

    private func rebuildCommands() {
        groups = Catalog.groups(modes: modes, custom: config.commands ?? [])
        keyMap = [:]
        for command in groups.flatMap(\.commands) {
            if let key = command.key { keyMap[key] = command }
        }
    }

    /// Called each time the overlay opens.
    func prepareForShow(_ snapshot: Snapshot) {
        pending = nil
        status = nil
        flash = nil
        hints = [:]
        marked = []
        browserMode = false
        tabQuery = ""
        tabIndex = 0
        inputSelected = false
        let (loaded, problem) = Config.load()
        Aero.hidesBackgroundTabs = loaded.hideBackgroundTabs != false
        if loaded != config || groups.isEmpty {
            config = loaded
            rebuildCommands()
        }
        apply(snapshot)
        if let problem { status = Status(command: "config", error: problem) }
        refreshThumbnails()
        refreshBadges()
        refreshLemon()
        // Once browser mode has worked (so the permission exists), keep harvesting previews of active tabs.
        if Store.harvestsTabs, Store.defaults?.bool(forKey: "browserUsed") == true { loadTabs() }
        showToken += 1
    }

    /// Where the pointer goes when the overlay opens: the focused window, or failing that the first
    /// window of the focused workspace.
    var cursorWindowId: Int? {
        if let focused = snap.focusedWindow { return focused.id }
        guard let workspace = snap.focusedWorkspace?.name else { return nil }
        return snap.windows(in: workspace).first?.id
    }

    /// Identity of the pointer target: the focused window's tile, else the focused workspace's card.
    var cursorTargetKey: String? {
        if let id = cursorWindowId { return "window-\(id)" }
        return snap.focusedWorkspace.map { "workspace-" + $0.name }
    }

    /// Called by the window controller once the panel is on screen (and by the view when it is rebuilt):
    /// scroll the focused workspace into view, then park the pointer on its first window.
    func revealFocused() {
        guard !browserMode else { return }
        let token = showToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.parkCursor(token: token) }
    }

    /// Scrolls the target into view and puts the pointer on it. The tile's frame may arrive a little late
    /// (cards are built lazily, and the panel may just have changed monitor), so this looks a few times.
    private func parkCursor(token: Int, attempt: Int = 0, last: CGRect? = nil, settled: Int = 0) {
        guard token == showToken, config.moveMouse != false, !browserMode, attempt < 12 else { return }
        var frame: CGRect?
        if let key = cursorTargetKey, let content = frames[key] {
            frame = reveal(content)
        } else if let workspace = snap.focusedWorkspace {
            // Cards and tiles far down the list are built lazily, so they may have no frame yet. Their
            // section always has one: scroll there first and the target appears on a later look.
            let section = isPinned(workspace.name) ? "section-pinned" : "section-monitor-\(workspace.monitorId)"
            if let content = frames["workspace-" + workspace.name] ?? frames[section] { _ = reveal(content) }
        }
        if let frame, frame != last { warp(frame) }
        // Keep looking until the target exists and has stayed put for a couple of looks.
        let stable = frame != nil && frame == last ? settled + 1 : 0
        if stable < 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self.parkCursor(token: token, attempt: attempt + 1, last: frame ?? last, settled: stable)
            }
        }
    }

    func refresh() {
        work.async {
            let snapshot = Aero.fetch()
            DispatchQueue.main.async { self.apply(snapshot) }
        }
    }

    func refreshBadges() {
        let wantsMail = config.mail != false
        let ignored = config.mailIgnore ?? []
        DispatchQueue.global(qos: .utility).async {
            let badges = Badges.fetch()
            let mail = wantsMail ? SparkMail.fetch(ignoring: ignored) : nil
            DispatchQueue.main.async {
                if badges != self.badges { self.badges = badges }
                if mail != self.mail { self.mail = mail }
            }
        }
    }

    /// Focuses Spark's window, or launches Spark when it has none.
    func openMail() {
        if let window = recentWindows.first(where: { $0.bundleId.hasPrefix(SparkMail.bundlePrefix) }) {
            focus(window: window)
            return
        }
        close()
        let running = NSWorkspace.shared.runningApplications
            .first { $0.bundleIdentifier?.hasPrefix(SparkMail.bundlePrefix) == true }
        if let running { running.activate() } else {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", "Spark Mail"]
            try? process.run()
        }
    }

    /// Re-captures previews for all known windows. Calls made while a capture runs are coalesced into one more.
    func refreshThumbnails() {
        previewsEnabled = Thumbnails.permitted
        guard previewsEnabled else { return }
        if capturing { captureAgain = true; return }
        capturing = true
        // Capture by macOS window id, store under AeroSpace's id (which is what the views know).
        let byNative = Dictionary(snap.windows.map { ($0.nativeId, $0.id) }, uniquingKeysWith: { first, _ in first })
        Task {
            let images = await Thumbnails.capture(ids: Set(byNative.keys))
            let current = Set(self.snap.windows.map(\.id))
            var next = self.thumbnails.filter { current.contains($0.key) }
            for (nativeId, image) in images {
                guard let id = byNative[nativeId] else { continue }
                next[id] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            }
            self.thumbnails = next
            self.harvestTabPreviews()
            self.capturing = false
            if self.captureAgain {
                self.captureAgain = false
                self.refreshThumbnails()
            }
        }
    }

    // MARK: Running commands

    func exec(_ args: [String], closes: Bool = false, flash id: String? = nil, inverse: [[String]]? = nil) {
        execMany([args], closes: closes, flash: id, inverse: inverse)
    }

    /// Runs commands in order as one step: one status line, one undo entry.
    func execMany(_ commands: [[String]], label: String? = nil, closes: Bool = false, flash id: String? = nil,
                  inverse: [[String]]? = nil, undoable: Bool = true) {
        guard !commands.isEmpty else { return }
        if closes { close() }
        if let id { flashCommand(id) }
        let before = snap
        work.async {
            var failure: String?
            for args in commands {
                let result = Aero.run(args)
                if !result.ok, failure == nil {
                    failure = result.err.isEmpty ? "exit \(result.status)" : result.err
                }
            }
            let after = Aero.fetch()
            DispatchQueue.main.async {
                let first = "aerospace " + commands[0].joined(separator: " ")
                self.status = Status(
                    command: label ?? (commands.count > 1 ? "\(first)  (+\(commands.count - 1) more)" : first),
                    error: failure
                )
                if undoable, !closes {
                    let undo = inverse ?? Self.inverse(of: commands, before: before, after: after)
                    if !undo.isEmpty {
                        self.undoStack.append(undo)
                        if self.undoStack.count > 40 { self.undoStack.removeFirst() }
                        self.canUndo = true
                    }
                }
                self.apply(after)
                // Give the windows a moment to settle in their new frames before re-capturing.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.refreshThumbnails() }
            }
        }
    }

    /// Works out how to reverse a step by comparing the state before and after it.
    private static func inverse(of commands: [[String]], before: Snapshot, after: Snapshot) -> [[String]] {
        var undo: [[String]] = []
        let old = Dictionary(uniqueKeysWithValues: before.windows.map { ($0.id, $0) })
        for window in after.windows {
            if let was = old[window.id], was.workspace != window.workspace {
                undo.append(["move-node-to-workspace", "--window-id", String(window.id), was.workspace])
            }
        }
        for workspace in after.workspaces {
            if let was = before.workspaces.first(where: { $0.name == workspace.name }),
               was.monitorId != workspace.monitorId,
               let monitor = before.monitors.first(where: { $0.id == was.monitorId }) {
                undo.append(["move-workspace-to-monitor", "--workspace", workspace.name, monitor.name])
            }
        }
        if commands.count == 1, commands[0].first == "layout", let window = before.focusedWindow,
           let now = after.windows.first(where: { $0.id == window.id }), now.layout != window.layout {
            undo.append(["layout", "--window-id", String(window.id), window.layout])
        }
        if let was = before.focusedWorkspace?.name, was != after.focusedWorkspace?.name {
            undo.append(["workspace", was])
        }
        if let was = before.focusedWindowId, was != after.focusedWindowId,
           after.windows.contains(where: { $0.id == was }) {
            undo.append(["focus", "--window-id", String(was)])
        }
        return undo
    }

    func undo() {
        guard let commands = undoStack.popLast() else {
            status = Status(command: "undo", error: "nothing to undo")
            return
        }
        canUndo = !undoStack.isEmpty
        execMany(commands, label: "undo: aerospace " + commands[0].joined(separator: " "), undoable: false)
    }

    func perform(_ command: Command) {
        switch command.action {
        case .run(let args, let closes):
            if !marked.isEmpty, let template = command.batch {
                let commands = marked.sorted().map { id in
                    template.replacingOccurrences(of: "{id}", with: String(id))
                        .split(separator: " ").map(String.init)
                }
                marked = []
                execMany(commands, flash: command.id)
            } else {
                exec(args, closes: closes, flash: command.id, inverse: command.inverse.map { [$0] })
            }
        case .pending(let kind):
            flashCommand(command.id)
            begin(kind)
        case .special(let special):
            flashCommand(command.id)
            perform(special)
        }
    }

    func perform(_ row: DirectionRow, _ direction: String) {
        let inverse = row.reversible ? Catalog.opposite[direction].map { [row.make($0)] } : nil
        exec(row.make(direction), flash: row.commandId(direction), inverse: inverse)
    }

    private func perform(_ special: Special) {
        switch special {
        case .undo: undo()
        case .tidy: tidy()
        case .pull:
            if marked.isEmpty { begin(.hint(.pull)) } else { pull(marked.sorted()); marked = [] }
        case .recent(let step): cycleRecent(step)
        case .browser: toggleBrowserMode()
        case .shell(let script, let closes): runShell(script, closes: closes)
        }
    }

    private func flashCommand(_ id: String) {
        flash = id
        flashToken += 1
        let token = flashToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if self.flashToken == token { self.flash = nil }
        }
    }

    private func runShell(_ script: String, closes: Bool) {
        if closes { close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            status = Status(command: script, error: nil)
        } catch {
            status = Status(command: script, error: error.localizedDescription)
        }
    }

    // MARK: Mouse actions

    func goTo(workspace: String) { exec(["workspace", workspace], closes: true) }
    func focus(window: AWindow) { exec(["focus", "--window-id", String(window.id)], closes: true) }

    /// Moves a window to a workspace. Dragging one selected window carries the whole selection.
    func move(windowId: Int, to workspace: String) {
        let ids = marked.contains(windowId) ? marked.sorted() : [windowId]
        if marked.contains(windowId) { marked = [] }
        execMany(ids.map { ["move-node-to-workspace", "--window-id", String($0), workspace] })
    }

    func sendFocusedWindow(to workspace: String) { exec(["move-node-to-workspace", workspace]) }

    /// Brings windows to the focused workspace.
    func pull(_ ids: [Int]) {
        guard let here = snap.focusedWorkspace?.name else { return }
        let elsewhere = ids.filter { id in snap.windows.first { $0.id == id }?.workspace != here }
        if elsewhere.isEmpty {
            status = Status(command: "pull", error: "already on workspace \(here)")
            return
        }
        execMany(elsewhere.map { ["move-node-to-workspace", "--window-id", String($0), here] })
    }

    func toggleMark(_ id: Int) {
        if marked.contains(id) { marked.remove(id) } else { marked.insert(id) }
    }

    // MARK: Pinned workspaces

    /// Pinned workspaces that currently exist, in pin order.
    var pinnedWorkspaces: [AWorkspace] {
        pinned.compactMap { name in snap.workspaces.first { $0.name == name } }
    }

    func isPinned(_ workspace: String) -> Bool { pinned.contains(workspace) }

    func togglePin(_ workspace: String) {
        if let index = pinned.firstIndex(of: workspace) { pinned.remove(at: index) } else { pinned.append(workspace) }
    }

    /// Moves a pin up (-1) or down (+1) the importance order.
    func movePin(_ workspace: String, by offset: Int) {
        guard let index = pinned.firstIndex(of: workspace), pinned.indices.contains(index + offset) else { return }
        pinned.swapAt(index, index + offset)
    }

    // MARK: Recent windows

    func noteFocus(_ id: Int) {
        guard recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        if recent.count > 60 { recent.removeLast() }
    }

    /// Every window, most recently focused first; windows never focused since launch come last.
    var recentWindows: [AWindow] {
        let byId = Dictionary(uniqueKeysWithValues: snap.windows.map { ($0.id, $0) })
        let known = recent.compactMap { byId[$0] }
        let seen = Set(known.map(\.id))
        return known + snap.windows.filter { !seen.contains($0.id) }
    }

    private func cycleRecent(_ step: Int) {
        let count = recentWindows.count
        guard count > 0 else { return }
        if var pending, pending.kind == .recent {
            pending.index = ((pending.index + step) % count + count) % count
            self.pending = pending
        } else {
            // Position 0 is the window you are already in, so the first Tab lands on the previous one.
            pending = Pending(kind: .recent, index: ((step % count) + count) % count)
        }
    }

    /// The window a pending mode currently points at (search match or recent selection).
    var highlightId: Int? {
        guard let pending else { return nil }
        switch pending.kind {
        case .search: return pending.buffer.isEmpty ? nil : snap.windows.first(where: matches)?.id
        case .recent:
            let windows = recentWindows
            return windows.indices.contains(pending.index) ? windows[pending.index].id : nil
        default: return nil
        }
    }

    // MARK: Scenes and tidy

    func saveScene(named name: String) {
        let scene = Scene(name: name, snapshot: snap)
        if let index = scenes.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            scenes[index] = scene
        } else {
            scenes.append(scene)
        }
        status = Status(command: "saved scene \"\(name)\" (\(scene.entries.count) windows)", error: nil)
    }

    func restore(_ scene: Scene) {
        let commands = scene.restoreCommands(in: snap)
        if commands.isEmpty {
            status = Status(command: "scene \"\(scene.name)\": everything is already in place", error: nil)
        } else {
            execMany(commands, label: "scene \"\(scene.name)\": moved \(commands.count) windows")
        }
    }

    func deleteScene(_ scene: Scene) { scenes.removeAll { $0.name == scene.name } }

    /// Sends every window back to the workspace its `on-window-detected` rule assigns.
    private func tidy() {
        let windows = snap.windows
        work.async {
            let rules = HomeRule.load()
            let commands = windows.compactMap { window -> [String]? in
                guard let rule = rules.first(where: { $0.matches(window) }), rule.workspace != window.workspace
                else { return nil }
                return ["move-node-to-workspace", "--window-id", String(window.id), rule.workspace]
            }
            DispatchQueue.main.async {
                if rules.isEmpty {
                    self.status = Status(command: "tidy", error: "no on-window-detected rules with a workspace found")
                } else if commands.isEmpty {
                    self.status = Status(command: "tidy: every window is already home", error: nil)
                } else {
                    self.execMany(commands, label: "tidy: sent \(commands.count) windows home")
                }
            }
        }
    }

    // MARK: Launcher

    func launch(_ app: AppEntry) {
        let name = app.name.lowercased()
        if let window = recentWindows.first(where: {
            $0.app.lowercased() == name || (app.bundleId != nil && $0.bundleId == app.bundleId)
        }) {
            focus(window: window)
            return
        }
        close()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var arguments = app.bundleId.map { ["-b", $0] } ?? ["-a", app.name]
        if let extra = app.args, !extra.isEmpty { arguments += ["--args"] + extra }
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    // MARK: Browser tabs

    func toggleBrowserMode() {
        browserMode.toggle()
        inputSelected = false
        tabQuery = ""
        tabIndex = 0
        if browserMode { loadTabs() }
    }

    func loadTabs() {
        tabsLoading = true
        let extra = config.browsers ?? [:]
        DispatchQueue.global(qos: .userInitiated).async {
            let (tabs, problem) = Browsers.fetch(extra: extra)
            DispatchQueue.main.async {
                self.tabsLoading = false
                self.tabs = tabs
                self.tabsProblem = problem
                self.tabIndex = min(self.tabIndex, max(0, self.filteredTabs.count - 1))
                if !tabs.isEmpty { Store.defaults?.set(true, forKey: "browserUsed") }
                self.noteTabUsage(tabs.filter(\.active).map { ($0.bundleId, $0.windowKey, $0.url) })
                // Forget tabs that are no longer open (only a full listing can tell).
                if problem == nil {
                    let open = Set(tabs.map(\.url))
                    let kept = self.tabUsed.filter { open.contains($0.key) }
                    if kept.count != self.tabUsed.count {
                        self.tabUsed = kept
                        Store.defaults?.set(kept, forKey: "tabUsed")
                    }
                }
                self.harvestTabPreviews()
            }
        }
    }

    /// Tabs matching the filter: recently used ones first (most recent first), then the rest in the
    /// browsers' own window and tab order.
    var filteredTabs: [BrowserTab] {
        let tokens = tabQuery.lowercased().split(separator: " ")
        let matching = tokens.isEmpty ? tabs : tabs.filter { tab in
            let haystack = (tab.title + " " + tab.url + " " + tab.app).lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
        let recent = matching.filter { tabUsed[$0.url] != nil }
            .sorted { (tabUsed[$0.url] ?? 0) > (tabUsed[$1.url] ?? 0) }
        return recent + matching.filter { tabUsed[$0.url] == nil }
    }

    /// Section a tab is listed under: "recent", or its browser window.
    func tabSection(_ tab: BrowserTab) -> String { tabUsed[tab.url] != nil ? "recent" : tab.windowKey }

    /// Browsers do not expose when a tab was last used, so this is observed: a tab counts as used when
    /// it is the active tab of the frontmost browser window, or when a window's active tab has changed
    /// since the last look.
    /// - Parameter active: each window's active tab, windows front to back within a browser.
    private func noteTabUsage(_ active: [(bundleId: String, windowKey: String, url: String)]) {
        let now = Date().timeIntervalSince1970
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var used = tabUsed
        var frontWindowSeen = Set<String>()
        for tab in active where !tab.url.isEmpty {
            let isFrontWindow = frontWindowSeen.insert(tab.bundleId).inserted
            if let previous = lastActiveTab[tab.windowKey], previous != tab.url { used[tab.url] = now }
            if isFrontWindow, tab.bundleId == front { used[tab.url] = now }
            lastActiveTab[tab.windowKey] = tab.url
        }
        if used != tabUsed {
            tabUsed = used
            Store.defaults?.set(used, forKey: "tabUsed")
        }
    }

    /// Background look, kept cheap: it runs only while a browser is the front app (otherwise no tab is
    /// being used), asks that one browser for just its active tabs, and only once browser mode has been
    /// used (so the permission exists).
    func trackTabs() {
        guard Store.harvestsTabs, !browserMode, Store.defaults?.bool(forKey: "browserUsed") == true,
              let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              let browser = Browsers.running(extra: config.browsers ?? [:]).first(where: { $0.bundleId == front })
        else { return }
        DispatchQueue.global(qos: .utility).async {
            let active = Browsers.activeTabs(bundleId: browser.bundleId, kind: browser.kind)
            DispatchQueue.main.async { self.noteTabUsage(active) }
        }
    }

    var selectedTab: BrowserTab? {
        let tabs = filteredTabs
        return tabs.indices.contains(tabIndex) ? tabs[tabIndex] : nil
    }

    /// The AeroSpace window showing this tab's browser window, if it can be identified.
    private func window(for tab: BrowserTab, activeTitle: String?) -> AWindow? {
        let candidates = snap.windows.filter { $0.bundleId == tab.bundleId }
        if let exact = candidates.first(where: { String($0.nativeId) == tab.windowId }) { return exact }
        guard let title = activeTitle, !title.isEmpty else { return nil }
        let matches = candidates.filter { $0.title.hasPrefix(title) }
        return matches.count == 1 ? matches[0] : nil
    }

    /// A browser window's preview is a picture of its active tab; remember it under that tab's URL.
    private func harvestTabPreviews() {
        guard !tabs.isEmpty, !thumbnails.isEmpty else { return }
        var next = tabPreviews
        for tab in tabs where tab.active && !tab.url.isEmpty {
            if let window = window(for: tab, activeTitle: tab.title), let image = thumbnails[window.id] {
                next[tab.url] = image
            }
        }
        if next.count > 400 { next = next.filter { url, _ in tabs.contains { $0.url == url } } }
        tabPreviews = next
    }

    func activate(_ tab: BrowserTab) {
        if !tab.url.isEmpty {
            tabUsed[tab.url] = Date().timeIntervalSince1970
            Store.defaults?.set(tabUsed, forKey: "tabUsed")
            lastActiveTab[tab.windowKey] = tab.url
        }
        close()
        work.async {
            Browsers.activate(tab)
            // The browser raised the window itself; also tell AeroSpace so the workspace follows reliably.
            let snapshot = Aero.fetch()
            let candidates = snapshot.windows.filter { $0.bundleId == tab.bundleId }
            let target = candidates.first { String($0.nativeId) == tab.windowId }
                ?? candidates.first { !tab.title.isEmpty && $0.title.hasPrefix(tab.title) }
            if let target { Aero.run(["focus", "--window-id", String(target.id)]) }
        }
    }

    func closeTab(_ tab: BrowserTab) {
        DispatchQueue.global(qos: .userInitiated).async {
            Browsers.close(tab)
            DispatchQueue.main.async { self.loadTabs() }
        }
    }

    private func moveTabSelection(_ step: Int) {
        let count = filteredTabs.count
        guard count > 0 else { return }
        tabIndex = min(count - 1, max(0, tabIndex + step))
    }

    private func handleBrowserKey(_ event: NSEvent) {
        let mods = Mods(event.modifierFlags)
        switch event.keyCode {
        case 53:
            // Esc clears the filter first, then returns to the workspace view.
            if tabQuery.isEmpty { browserMode = false } else { tabQuery = ""; tabIndex = 0 }
        case 36, 76: if let tab = selectedTab { activate(tab) }
        case 123: moveTabSelection(-1)
        case 124: moveTabSelection(1)
        case 125: moveTabSelection(tabColumns)
        case 126: moveTabSelection(-tabColumns)
        case 48: moveTabSelection(mods.contains(.shift) ? -1 : 1)
        default:
            let base = event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
            if mods == .cmd, base == "w" {
                if let tab = selectedTab { closeTab(tab) }
            } else if mods == .cmd, base == "r" {
                loadTabs()
            } else if let edited = edit(tabQuery, with: event) {
                if edited != tabQuery { tabIndex = 0 }
                tabQuery = edited
            }
        }
    }

    // MARK: Pending (typed) input

    /// Editing shared by every typed input in the overlay: typing, ⌫, ⌥⌫ (word), ⌘⌫ (all),
    /// ⌘A (select all, so the next key replaces the text) and ⌘V (paste).
    /// Returns the new text, or nil when the key is not an edit.
    private func edit(_ text: String, with event: NSEvent) -> String? {
        let mods = Mods(event.modifierFlags)
        let base = event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
        let current = inputSelected ? "" : text
        if event.keyCode == 51 {
            defer { inputSelected = false }
            if inputSelected || mods.contains(.cmd) { return "" }
            if mods.contains(.alt) {
                let trimmed = text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
                return trimmed.range(of: " ", options: .backwards).map { String(trimmed[..<$0.upperBound]) } ?? ""
            }
            return String(text.dropLast())
        }
        if mods == .cmd {
            switch base {
            case "a":
                inputSelected = !text.isEmpty
                return text
            case "v":
                let pasted = NSPasteboard.general.string(forType: .string)?
                    .components(separatedBy: .newlines).first ?? ""
                inputSelected = false
                return current + pasted
            default: return nil
            }
        }
        guard !mods.contains(.cmd), !mods.contains(.ctrl), let chars = event.characters, !chars.isEmpty,
              chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 && $0.value != 127 })
        else { return nil }
        inputSelected = false
        return current + chars
    }

    func begin(_ kind: PendingKind) {
        inputSelected = false
        pending = Pending(kind: kind)
        if case .hint = kind { hints = Self.makeHints(for: recentWindows.map(\.id)) } else { hints = [:] }
    }

    private func endPending() {
        inputSelected = false
        pending = nil
        hints = [:]
    }

    /// One letter per window while they last, home row first; two letters beyond that.
    /// Ids arrive most recently used first, so those get the easiest keys.
    static func makeHints(for ids: [Int]) -> [Int: String] {
        let alphabet = Array("asdfghjklqwertyuiopzxcvbnm").map(String.init)
        var labels: [String]
        if ids.count <= alphabet.count {
            labels = Array(alphabet.prefix(ids.count))
        } else {
            var width = 2
            while width * width < ids.count { width += 1 }
            let letters = alphabet.prefix(min(width, alphabet.count))
            labels = letters.flatMap { first in letters.map { first + $0 } }
        }
        return Dictionary(uniqueKeysWithValues: zip(ids, labels))
    }

    var workspaceMatches: [String] {
        guard let pending, pending.kind.isWorkspace else { return [] }
        let needle = pending.buffer.lowercased()
        return snap.workspaces.map(\.name).filter { $0.lowercased().hasPrefix(needle) }
    }

    var sceneMatches: [Scene] {
        guard let pending, pending.kind == .restoreScene else { return [] }
        return scenes.filter { $0.name.lowercased().hasPrefix(pending.buffer.lowercased()) }
    }

    func matches(_ window: AWindow) -> Bool {
        guard let pending, pending.kind == .search else { return true }
        let haystack = (window.app + " " + window.title + " " + window.workspace).lowercased()
        return pending.buffer.lowercased().split(separator: " ").allSatisfy { haystack.contains($0) }
    }

    private func commitPending() {
        guard let pending else { return }
        let text = pending.buffer.trimmingCharacters(in: .whitespaces)
        let highlighted = highlightId.flatMap { id in snap.windows.first { $0.id == id } }
        let scene = sceneMatches.first
        endPending()
        switch pending.kind {
        case .recent, .search:
            if let highlighted { focus(window: highlighted) }
        case .hint, .launch:
            break
        case .raw:
            if !text.isEmpty { exec(Self.tokenize(text)) }
        case .saveScene:
            if !text.isEmpty { saveScene(named: text) }
        case .restoreScene:
            if let scene, !text.isEmpty { restore(scene) }
        case .goWorkspace, .moveToWorkspace, .moveAndFollow, .summon:
            guard !text.isEmpty else { return }
            let name = snap.workspaces.map(\.name).first { $0.lowercased() == text.lowercased() } ?? text
            let selection = marked.sorted()
            switch pending.kind {
            case .goWorkspace: exec(["workspace", name], closes: true)
            case .summon: exec(["summon-workspace", name])
            case .moveToWorkspace where !selection.isEmpty, .moveAndFollow where !selection.isEmpty:
                marked = []
                var commands = selection.map { ["move-node-to-workspace", "--window-id", String($0), name] }
                if pending.kind == .moveAndFollow { commands.append(["workspace", name]) }
                execMany(commands)
            case .moveToWorkspace: exec(["move-node-to-workspace", name])
            case .moveAndFollow: exec(["move-node-to-workspace", "--focus-follows-window", name])
            default: break
            }
        }
    }

    private func typeHint(_ character: String, action: HintAction) {
        guard var pending else { return }
        pending.buffer += character.lowercased()
        if let id = hints.first(where: { $0.value == pending.buffer })?.key {
            switch action {
            case .focus:
                endPending()
                if let window = snap.windows.first(where: { $0.id == id }) { focus(window: window) }
            case .pull:
                endPending()
                pull([id])
            case .mark:
                toggleMark(id)
                pending.buffer = ""
                self.pending = pending
            }
        } else {
            // Keep a partial two-letter label; drop anything that cannot become one.
            if !hints.values.contains(where: { $0.hasPrefix(pending.buffer) }) { pending.buffer = "" }
            self.pending = pending
        }
    }

    /// Whitespace split that honours single and double quotes.
    nonisolated static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = [], current = "", quote: Character?, hasToken = false
        for char in text {
            if let open = quote {
                if char == open { quote = nil } else { current.append(char) }
            } else if char == "\"" || char == "'" {
                quote = char; hasToken = true
            } else if char == " " {
                if hasToken || !current.isEmpty { tokens.append(current) }
                current = ""; hasToken = false
            } else {
                current.append(char)
            }
        }
        if hasToken || !current.isEmpty { tokens.append(current) }
        return tokens
    }

    // MARK: Keyboard

    func handleKey(_ event: NSEvent) {
        let mods = Mods(event.modifierFlags)
        let code = event.keyCode

        if var pending {
            if code == 53 { endPending(); return }
            if code == 36 || code == 76 { commitPending(); return }
            let typed: String? = {
                guard !mods.contains(.cmd), !mods.contains(.ctrl), let chars = event.characters, !chars.isEmpty,
                      chars.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 && $0.value != 127 })
                else { return nil }
                return chars
            }()
            switch pending.kind {
            case .recent:
                if code == 48 { cycleRecent(mods.contains(.shift) ? -1 : 1) }
            case .launch:
                guard let typed else { return }
                endPending()
                if let app = (config.apps ?? []).first(where: { $0.key.lowercased() == typed.lowercased() }) {
                    launch(app)
                } else {
                    status = Status(command: "launch", error: "no app on \"\(typed)\"")
                }
            case .hint(let action):
                if let typed { typeHint(typed, action: action) }
            default:
                if code == 51, pending.buffer.isEmpty { endPending(); return }
                guard let edited = edit(pending.buffer, with: event) else { return }
                let grew = edited.count > pending.buffer.count
                pending.buffer = edited
                self.pending = pending
                guard grew else { return }
                // A name that is complete and unambiguous commits without Enter.
                if pending.kind.isWorkspace {
                    let matches = workspaceMatches
                    if matches.count == 1, matches[0].lowercased() == pending.buffer.lowercased() { commitPending() }
                } else if pending.kind == .restoreScene, sceneMatches.count == 1 {
                    commitPending()
                }
            }
            return
        }

        if browserMode {
            handleBrowserKey(event)
            return
        }

        var name: String
        switch code {
        case 53:
            // Esc drops a selection first, then closes.
            if marked.isEmpty { close() } else { marked = [] }
            return
        case 36, 76: close(); return
        case 123: name = "left"
        case 124: name = "right"
        case 125: name = "down"
        case 126: name = "up"
        case 48: name = "tab"
        case 49: name = "space"
        default: name = event.characters(byApplyingModifiers: [])?.lowercased() ?? ""
        }

        if name == "space", mods.isEmpty {
            begin(.launch)
            return
        }
        // 1–9 jump straight to the pinned workspace of that rank.
        if mods.isEmpty, let digit = Int(name), digit >= 1, pinnedWorkspaces.indices.contains(digit - 1) {
            goTo(workspace: pinnedWorkspaces[digit - 1].name)
            return
        }
        // h/j/k/l mirror the arrows, unless that exact key is bound to something else.
        if let direction = Catalog.vim[name], keyMap[Key(name, mods)] == nil { name = direction }

        if Catalog.directions.contains(name), let row = Catalog.directionRows.first(where: { $0.mods == mods }) {
            perform(row, name)
        } else if let command = keyMap[Key(name, mods)] {
            perform(command)
        }
    }
}
