import AirframeProtocol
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
    @Published private(set) var awaitingSnapshot = false
    @Published private(set) var deskSwitch: DeskSwitch?
    private var deskCache = DeskPreviewCache()
    private var previewCapture: Task<Void, Never>?
    var switchingDesk: String? { deskSwitch?.target }
    var loadingDesk: String? { deskSwitch?.preview == nil ? switchingDesk : nil }
    @Published private(set) var sendingWindow: WindowDeskMove?
    @Published private(set) var changingScreenMode: DeskScreenModeState?
    var busyDesk: String? { switchingDesk ?? sendingWindow?.destination ?? changingScreenMode?.picker.desks.active }

    /// Only the presentation layer reads these. Commands always use `snap`.
    var displayedSnapshot: Snapshot {
        guard let deskSwitch else { return snap }
        return deskSwitch.preview?.snapshot ?? Snapshot(selection: snap.selection)
    }
    var displayedThumbnails: [Int: NSImage] {
        guard let deskSwitch else { return thumbnails }
        return deskSwitch.preview?.thumbnails ?? [:]
    }
    @Published var pending: Pending?
    @Published var status: Status?
    /// Id of the command that just ran, used to flash its button.
    @Published var flash: String?
    /// Window previews keyed by window id. Empty when Screen Recording is not granted.
    @Published var thumbnails: [Int: NSImage] = [:]
    @Published var previewsEnabled = false
    /// Pinned workspace names, most important first. Persisted across launches.
    @Published var pinned: [String] = [] {
        didSet { self.defaults?.set(pinned, forKey: "pinned") }
    }
    /// Labels shown on windows while a hint mode is active.
    @Published var hints: [Int: String] = [:]
    /// Windows selected for a batch action.
    @Published var marked: Set<Int> = []
    /// Dock badge text by bundle id.
    @Published var badges: [String: String] = [:]
    @Published var scenes: [Scene] = [] {
        didSet { self.defaults?.set(try? JSONEncoder().encode(scenes), forKey: "scenes") }
    }
    @Published var config = Config()
    /// This month's lemon.io earnings from `lemon-money --json`, shown from cache and refreshed in the background.
    @Published var lemon: LemonSummary?
    @Published var lemonUpdated: Date?
    @Published var lemonLoading = false
    @Published var lemonProblem: String?
    /// Unread mail from Spark; nil when Spark's data is not available or the widget is turned off.
    @Published var mail: MailSummary?
    /// Browser mode replaces the workspace view with every tab of every running browser.
    @Published var browserMode = false
    @Published var tabs: [BrowserTab] = []
    @Published var tabBrowser: String?
    private var tabRequest = 0
    private var tabActionPending = false
    @Published var tabQuery = ""
    @Published var tabIndex = 0
    @Published var tabsLoading = false
    @Published var tabsProblem: String?
    /// Previews are scoped to browser and URL. Memory only, never written to disk.
    @Published var tabPreviews: [String: NSImage] = [:]
    /// When each tab URL was last seen in use (unix time). Drives the "recently used" ordering.
    @Published private(set) var tabUsed: [String: Double] = [:]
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
    private static let preferences: UserDefaults? = {
        let domain = CompanionRuntime.preferencesDomain
        return Bundle.main.bundleIdentifier == domain ? .standard : UserDefaults(suiteName: domain)
    }()
    private var defaults: UserDefaults?
    private let client: ManagerClient
    private let interactive: Bool
    var didSelect: ((ManagerSession?) -> Void)?
    /// A native Space slide can resign the key panel before the new snapshot
    /// arrives. Its lifetime can outlast switchingDesk, which events also reset.
    var beginLinkedDeskChange: (() -> (@MainActor @Sendable () -> Void))?
    private var openSequence = 0
    private var lastEventRevision: UInt64?
    private var refreshing = false
    private var refreshAgain = false
    private let work = DispatchQueue(label: "aerospace-companion.commands", qos: .userInteractive)
    private var groups: [CommandGroup] = []
    private var modes: [String] = []
    private var keyMap: [Key: Command] = [:]
    private var flashToken = 0
    private var capturing = false
    private var captureAgain = false
    /// Window ids, most recently focused first.
    private var recent: [Int] = []
    private enum UndoStep {
        case commands([[String]])
        case layout(WorkspaceLayoutMove)
    }
    private var undoStack: [UndoStep] = []

    var commandGroups: [CommandGroup] { groups }

    /// Tests and offline previews use interactive: false. They never touch preferences,
    /// Screen Recording, the Dock, the network or browser automation.
    init(client: ManagerClient = .live, interactive: Bool = true) {
        self.client = client
        self.interactive = interactive
        guard interactive else { return }
        let preferences = Self.preferences
        pinned = preferences?.stringArray(forKey: "pinned") ?? []
        if let data = preferences?.data(forKey: "scenes") {
            scenes = (try? JSONDecoder().decode([Scene].self, from: data)) ?? []
        }
        if let data = preferences?.data(forKey: "lemonCache") {
            lemon = try? JSONDecoder().decode(LemonSummary.self, from: data)
        }
        lemonUpdated = preferences?.object(forKey: "lemonUpdated") as? Date
        tabUsed = preferences?.dictionary(forKey: "tabUsed") as? [String: Double] ?? [:]
        // Install persistence only once all saved values have been loaded.
        defaults = preferences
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
                self.defaults?.set(data, forKey: "lemonCache")
                self.defaults?.set(self.lemonUpdated, forKey: "lemonUpdated")
            }
        }
    }

    /// Opens an interview's Google Meet in the default browser and closes the overlay.
    func openMeet(_ item: LemonSummary.Item) {
        guard let url = item.meetURL(authUser: config.lemonAuthUser) else { return }
        close()
        NSWorkspace.shared.open(url)
    }

    // MARK: State

    func apply(_ snapshot: Snapshot, capture: Bool = true) {
        let switched = snapshot.session != snap.session
        let minimumRevision = max(snap.revision ?? 0, lastEventRevision ?? 0)
        if !switched, let incoming = snapshot.revision, incoming < minimumRevision {
            if let transition = deskSwitch, transition.result != nil {
                // A newer event can race the read after select. Coalesce one
                // retry per event. Never spin on an inconsistent manager.
                if transition.retryRevision == minimumRevision {
                    apply(Snapshot(selection: .unavailable))
                } else {
                    deskSwitch?.retryRevision = minimumRevision
                    refresh()
                }
            }
            return
        }
        let commandsChanged = switched || snapshot.modes != modes || snapshot.supportsGroups != snap.supportsGroups ||
            snapshot.capabilities.contains("debug-layout") != snap.capabilities.contains("debug-layout")
        let changedDesk = snapshot.desks?.active != snap.desks?.active
        let transition = deskSwitch
        let arrived = !switched && transition != nil && transition?.target == snapshot.desks?.active &&
            snapshot.desks?.suspended == false
        let changedSnapshot = snapshot != snap
        if changedSnapshot { deskCache.update(from: snap, thumbnails: thumbnails, to: snapshot) }
        if let transition, switched || changedDesk || transition.result != nil {
            clearDeskSwitch()
        } else if transition != nil, !DeskPreview.compatible(snap, snapshot) {
            // While the write is still pending, a display/roster change
            // invalidates both the cached view and any in-flight capture.
            previewCapture?.cancel()
            deskSwitch?.preview = nil
        }
        // Confirming the displayed preview keeps its measured card frames.
        if !arrived && (switched || changedDesk || transition?.result != nil) { frames = [:] }
        if switched { lastEventRevision = nil }
        if switched || changedDesk {
            sendingWindow = nil
            changingScreenMode = nil
            pending = nil
            hints = [:]
            marked = []
            recent = []
            undoStack = []
            canUndo = false
            flash = nil
            status = nil
            inputSelected = false
            thumbnails = arrived ? transition?.preview?.images(matching: snapshot) ?? [:] : [:]
            showToken += 1
        }
        let ids = Set(snapshot.windows.map(\.id))
        let previous = Dictionary(uniqueKeysWithValues: snap.windows.map { ($0.id, $0.nativeId) })
        let changed = snapshot.windows.filter { previous[$0.id] != .some($0.nativeId) }
        let windowsChanged = switched || changedDesk || !changed.isEmpty || snapshot.windows.count != previous.count
        if changedSnapshot { snap = snapshot }
        if let focused = snapshot.focusedWindowId { noteFocus(focused) }
        if windowsChanged {
            recent.removeAll { !ids.contains($0) }
            if !marked.isSubset(of: ids) { marked.formIntersection(ids) }
            if !switched && !changedDesk {
                let stale = Set(changed.map(\.id))
                thumbnails = thumbnails.filter { ids.contains($0.key) && !stale.contains($0.key) }
            }
            if capture { refreshThumbnails() }
        }
        if groups.isEmpty || commandsChanged {
            modes = snapshot.modes
            rebuildCommands()
        }
        if !switched, let transition, let result = transition.result {
            let error = result.error ?? (arrived ? nil : "The selected desk was not confirmed. Check the current desk.")
            status = Status(command: "Desk · \(transition.target)", error: error)
        }
        didSelect?(snapshot.session)
    }

    /// Ignore actions from a context menu still tracking a previous manager's window.
    func withSession(_ session: ManagerSession, _ action: () -> Void) {
        guard snap.session == session, busyDesk == nil, !awaitingSnapshot else { return }
        action()
    }

    /// A menu may outlive its originating desk even in the same manager.
    func withDesktop(_ source: Snapshot, _ action: () -> Void) {
        guard let session = source.session, source.desks?.active == snap.desks?.active,
              source.desks == nil || source.revision == snap.revision else { return }
        withSession(session, action)
    }

    var groupCommands: [Command] { snap.supportsGroups ? Catalog.groupCommands : [] }

    func shortcut(for command: Command) -> String? {
        guard let key = command.key, keyMap[key]?.id == command.id else { return nil }
        return key.label
    }

    private func rebuildCommands() {
        groups = Catalog.groups(modes: modes, managerName: snap.session?.name ?? "Manager",
                                custom: config.commands ?? [], layoutDebug: snap.capabilities.contains("debug-layout"))
        keyMap = [:]
        // Lay down built-ins first, preserving the user's custom-key precedence.
        for command in Catalog.sceneCommands + groupCommands + groups.flatMap(\.commands) {
            if let key = command.key { keyMap[key] = command }
        }
    }

    /// Keep a warm AeroSpace overview visible during its slow title query, only after a fresh
    /// ownership probe. The preview is read-only. Airframe supplies a single complete snapshot.
    func open(preview: @escaping (Snapshot) -> Void, completion: @escaping (Snapshot) -> Void) {
        openSequence += 1
        let request = openSequence
        work.async { [client, interactive] in
            let (loaded, problem) = interactive ? Config.load() : (Config(), nil)
            let snapshot = client.fetch(hideBackgroundTabs: loaded.hideBackgroundTabs != false) { session in
                guard case .aerospace = session else { return }
                DispatchQueue.main.async {
                    guard request == self.openSequence, session == self.snap.session, !self.snap.monitors.isEmpty else { return }
                    self.awaitingSnapshot = true
                    self.resetForShow()
                    preview(self.snap)
                }
            }
            DispatchQueue.main.async {
                guard request == self.openSequence else { return }
                self.awaitingSnapshot = false
                self.prepareForShow(snapshot, config: loaded, problem: problem)
                completion(self.snap)
            }
        }
    }

    func cancelOpen() {
        openSequence += 1
        awaitingSnapshot = false
        if deskSwitch != nil { clearDeskSwitch() }
    }

    private func resetForShow() {
        pending = nil
        status = nil
        flash = nil
        hints = [:]
        marked = []
        browserMode = false
        tabBrowser = nil
        tabQuery = ""
        tabIndex = 0
        inputSelected = false
    }

    /// Called each time the overlay opens.
    func prepareForShow(_ snapshot: Snapshot, config loaded: Config, problem: String? = nil) {
        resetForShow()
        if loaded != config || groups.isEmpty {
            config = loaded
            rebuildCommands()
        }
        apply(snapshot, capture: false)
        guard interactive else { return }
        if let problem { status = Status(command: "config", error: problem) }
        refreshThumbnails()
        refreshBadges()
        refreshLemon()
        // Once browser mode has worked (so the permission exists), keep harvesting previews of active tabs.
        if Store.harvestsTabs, self.defaults?.bool(forKey: "browserUsed") == true { loadTabs() }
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
        guard !browserMode, !awaitingSnapshot, deskSwitch == nil else { return }
        let token = showToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.parkCursor(token: token) }
    }

    /// Scrolls the target into view and puts the pointer on it. The tile's frame may arrive a little late
    /// (cards are built lazily, and the panel may just have changed monitor), so this looks a few times.
    private func parkCursor(token: Int, attempt: Int = 0, last: CGRect? = nil, settled: Int = 0) {
        guard token == showToken, !awaitingSnapshot, deskSwitch == nil,
              config.moveMouse != false, !browserMode, attempt < 12 else { return }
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

    /// Subscription bursts and a simultaneous legacy poll need at most one follow-up read.
    func refresh() {
        guard !refreshing else { refreshAgain = true; return }
        refreshing = true
        let hide = config.hideBackgroundTabs != false
        work.async { [client] in
            let snapshot = client.fetch(hideBackgroundTabs: hide)
            DispatchQueue.main.async {
                self.apply(snapshot)
                self.refreshing = false
                if self.refreshAgain {
                    self.refreshAgain = false
                    self.refresh()
                }
            }
        }
    }

    func receive(_ event: ManagerEvent, from session: ManagerSession, visible: Bool) {
        guard session == snap.session, event.belongs(to: session) else { return }
        if let revision = event.revision {
            guard revision > max(lastEventRevision ?? 0, snap.revision ?? 0) else { return }
            lastEventRevision = revision
        }
        if let id = event.windowId.flatMap(Int.init(exactly:)) { noteFocus(id) }
        // While hidden we only need MRU order. Opening always reads the complete current state.
        if visible { refresh() }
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
            let process = CompanionRuntime.current.childProcess()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", "Spark Mail"]
            try? process.run()
        }
    }

    /// Re-captures previews for all known windows. Calls made while a capture runs are coalesced into one more.
    func refreshThumbnails() {
        guard interactive, deskSwitch == nil, let session = snap.session else { return }
        previewsEnabled = Thumbnails.permitted
        guard previewsEnabled else { return }
        if capturing { captureAgain = true; return }
        capturing = true
        let source = snap
        Task {
            defer {
                self.capturing = false
                if self.captureAgain {
                    self.captureAgain = false
                    self.refreshThumbnails()
                }
            }
            let images = await Thumbnails.forWindows(source.windows)
            guard self.snap.session == session, self.snap.desks?.active == source.desks?.active else { return }
            let valid = DeskPreview(snapshot: source, thumbnails: images).images(matching: self.snap)
            self.thumbnails.merge(valid) { _, fresh in fresh }
            self.harvestTabPreviews()
        }
    }

    // MARK: Running commands

    var showsDeskShortcuts: Bool {
        keyMap[Key("[", .ctrl)] == nil && keyMap[Key("]", .ctrl)] == nil
    }

    func selectDesk(_ name: String, from picker: DeskPickerState) {
        guard picker == DeskPickerState(snap), picker.canSelect(name), busyDesk == nil,
              !awaitingSnapshot, !browserMode else { return }
        guard (picker.revision ?? 0) >= (lastEventRevision ?? 0) else {
            status = Status(command: "Switch desk", error: "The desktop changed. Choose a desk again.")
            return
        }
        let source = snap
        let finishSlide = picker.desks.linked ? beginLinkedDeskChange?() : nil
        let transition = DeskSwitch(target: name, preview: deskCache.preview(for: name, from: source))
        let id = transition.id
        deskSwitch = transition
        frames = [:]
        showToken += 1

        // A linked selection can block the command queue for the entire native
        // animation. Start the read first, without making the write wait on it.
        if source.capabilities.contains("desk-preview") {
            DispatchQueue.global(qos: .userInteractive).async { [client] in
                guard let preview = client.deskPreview(name, from: source) else { return }
                DispatchQueue.main.async { self.showDeskPreview(preview, for: id) }
            }
        }
        let revision = source.capabilities.contains("expected-revision") ? picker.revision : nil
        let hide = config.hideBackgroundTabs != false
        work.async { [client] in
            let result = client.execute([["desk", "select", name]], on: picker.session, expectedRevision: revision)
            let after = client.fetch(hideBackgroundTabs: hide)
            DispatchQueue.main.async {
                defer { finishSlide?() }
                guard self.deskSwitch?.id == id else { return }
                self.deskSwitch?.result = result
                self.apply(after)
                if !picker.desks.linked && self.interactive { self.revealFocused() }
            }
        }
    }

    private func showDeskPreview(_ preview: Snapshot, for id: UUID) {
        guard let transition = deskSwitch, transition.id == id, transition.result == nil,
              preview.desks?.active == transition.target, DeskPreview.compatible(snap, preview),
              (preview.revision ?? 0) >= max(snap.revision ?? 0, lastEventRevision ?? 0) else { return }
        let cached = transition.preview?.images(matching: preview) ?? [:]
        deskSwitch?.preview = DeskPreview(snapshot: preview, thumbnails: cached)
        guard interactive, previewsEnabled else { return }
        previewCapture = Task {
            let images = await Thumbnails.forWindows(preview.windows)
            guard !Task.isCancelled, self.deskSwitch?.id == id else { return }
            self.deskSwitch?.preview?.thumbnails.merge(images) { _, fresh in fresh }
        }
    }

    private func clearDeskSwitch() {
        previewCapture?.cancel()
        previewCapture = nil
        deskSwitch = nil
    }

    func changeColumn(_ action: ColumnAction, from state: DeskScreenModeState) {
        guard !awaitingSnapshot, busyDesk == nil, !browserMode else { return }
        guard state.revision >= (lastEventRevision ?? 0), state == DeskScreenModeState(snap),
              let command = state.columnCommand(action), let name = state.workspace else {
            status = Status(command: "Column", error: "The focused window changed. Choose a column again.")
            return
        }
        let title = state.tiledTabs.map { action.tiledTitle(tabbed: $0.tabbed) } ?? action.title
        execMany([command], label: "\(title) · \(name)", undoable: false, screenMode: state)
    }

    func setScreenMode(_ mode: DeskScreenMode, scope: DeskScreenModeState.Scope,
                       columns: Int? = nil, from state: DeskScreenModeState) {
        guard !awaitingSnapshot, busyDesk == nil, !browserMode else { return }
        guard state.revision >= (lastEventRevision ?? 0), state == DeskScreenModeState(snap),
              let command = state.command(mode, scope: scope, columns: columns), let target = state.target(scope) else {
            status = Status(command: "Screen mode", error: "The desk, workspace or display changed. Choose a mode again.")
            return
        }
        let action = columns.map(ScrollingColumns.label) ?? scope.actionTitle(mode)
        let label = "\(action) · \(target)"
        execMany([command], label: label, undoable: false, screenMode: state)
    }

    func sendWindow(_ move: WindowDeskMove) {
        guard !awaitingSnapshot, busyDesk == nil, !browserMode else { return }
        guard move.revision >= (lastEventRevision ?? 0), move.isCurrent(in: snap) else {
            status = Status(command: "Move to desk", error: "The window or desk changed. Choose a destination again.")
            return
        }
        execMany([move.command], label: move.label, undoable: false, deskMove: move)
    }

    func moveLayout(_ move: WorkspaceLayoutMove, undoing: Bool = false) {
        guard move.isCurrent(in: snap), move.revision >= (lastEventRevision ?? 0) else {
            status = Status(command: "Move layout", error: "The workspace changed. Choose a destination again.")
            return
        }
        let label = (undoing ? "Undo layout move" : "Move layout") + " · \(move.source) → \(move.destination)"
        execMany([move.command], label: label, undoable: !undoing, layoutMove: move)
    }

    func exec(_ args: [String], closes: Bool = false, flash id: String? = nil, inverse: [[String]]? = nil) {
        execMany([args], closes: closes, flash: id, inverse: inverse)
    }

    /// Runs commands in order as one step: one status line, one undo entry.
    func execMany(_ commands: [[String]], label: String? = nil, closes: Bool = false, flash id: String? = nil,
                  inverse: [[String]]? = nil, undoable: Bool = true,
                  deskMove: WindowDeskMove? = nil, layoutMove: WorkspaceLayoutMove? = nil,
                  screenMode: DeskScreenModeState? = nil) {
        guard !awaitingSnapshot, busyDesk == nil, !commands.isEmpty,
              commands.allSatisfy({ !$0.isEmpty }), let session = snap.session else { return }
        if let deskMove {
            sendingWindow = deskMove
            deskCache.invalidate(deskMove.destination)
        }
        if let screenMode { changingScreenMode = screenMode }
        if closes { close() }
        if let id { flashCommand(id) }
        let before = snap
        let hide = config.hideBackgroundTabs != false
        work.async { [client] in
            let revision = deskMove?.revision ?? layoutMove?.revision ?? screenMode?.revision
            let result = client.execute(commands, on: session, expectedRevision: revision)
            let after = client.fetch(hideBackgroundTabs: hide)
            DispatchQueue.main.async {
                guard self.snap.session == session else { return }
                if let deskMove, self.sendingWindow == deskMove { self.sendingWindow = nil }
                if let screenMode {
                    guard self.changingScreenMode == screenMode else { return }
                    self.changingScreenMode = nil
                }
                self.apply(after)
                guard after.session == session else { return }
                if before.desks?.active != self.snap.desks?.active { return }
                let first = "\(session.name.lowercased()) " + commands[0].joined(separator: " ")
                let success = label ?? (commands.count > 1 ? "\(first)  (+\(commands.count - 1) more)" : first)
                let summary = result.error == nil || deskMove != nil || layoutMove != nil || screenMode != nil
                    ? success : "\(result.completed)/\(commands.count) completed"
                self.status = Status(command: summary, error: result.error)
                if result.error == nil, undoable, !closes {
                    if let layoutMove {
                        self.undoStack.append(.layout(layoutMove))
                    } else {
                        let undo = inverse ?? Self.inverse(of: commands, before: before, after: after)
                        if !undo.isEmpty { self.undoStack.append(.commands(undo)) }
                    }
                    if self.undoStack.count > 40 { self.undoStack.removeFirst() }
                    self.canUndo = !self.undoStack.isEmpty
                }
                // Give windows time to settle before re-capturing, without crossing a handoff.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if self.snap.session == session { self.refreshThumbnails() }
                }
            }
        }
    }

    /// Works out how to reverse a step by comparing the state before and after it.
    static func inverse(of commands: [[String]], before: Snapshot, after: Snapshot) -> [[String]] {
        guard before.session != nil, before.session == after.session,
              !commands.contains(where: { $0.first == "move-workspace" }) else { return [] }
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
        if commands.first?.first == "group-zoom" {
            for was in before.workspaces {
                guard let now = after.workspaces.first(where: { $0.name == was.name }), was.zoomed != now.zoomed,
                      let active = was.activeGroup, was.groups.indices.contains(active) else { continue }
                let target = was.groups[active].recent
                undo.append(["group-zoom", was.zoomed ? "on" : "off", "--window-id", String(target)])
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
        guard !awaitingSnapshot, busyDesk == nil else { return }
        guard let step = undoStack.popLast() else {
            status = Status(command: "undo", error: "nothing to undo")
            return
        }
        canUndo = !undoStack.isEmpty
        switch step {
        case .commands(let commands):
            execMany(commands, label: "Undo · " + commands[0].joined(separator: " "), undoable: false)
        case .layout(let move):
            guard let reverse = move.reversed(in: snap) else {
                status = Status(command: "Undo layout move", error: "The layout changed or the original workspace is occupied.")
                return
            }
            moveLayout(reverse, undoing: true)
        }
    }

    func perform(_ command: Command) {
        guard !awaitingSnapshot, busyDesk == nil else { return }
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
        let process = CompanionRuntime.current.childProcess()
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
    func focus(window: AWindow) {
        guard window.session == snap.session, snap.windows.contains(window) else { return }
        exec(["focus", "--window-id", String(window.id)], closes: true)
    }

    /// The group index is presentation-only. Target the current logical window ID on the server.
    func zoom(window: AWindow, restore: Bool) {
        guard snap.supportsGroups, window.session == snap.session,
              snap.windows.contains(where: { $0.id == window.id && $0.workspace == window.workspace }) else { return }
        exec(["group-zoom", restore ? "off" : "on", "--window-id", String(window.id)])
    }

    func drop(_ token: String, on workspace: AWorkspace) -> Bool {
        guard !awaitingSnapshot, busyDesk == nil, workspace.session == snap.session,
              let window = snap.windows.first(where: { $0.dragToken == token })
        else { return false }
        move(windowId: window.id, to: workspace.name)
        return true
    }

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
        pinnedWorkspaces(in: snap)
    }

    func pinnedWorkspaces(in snapshot: Snapshot) -> [AWorkspace] {
        pinned.compactMap { name in snapshot.workspaces.first { $0.name == name } }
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
        guard !awaitingSnapshot, busyDesk == nil, snap.session != nil else { return }
        let scene = Scene(name: name, snapshot: snap)
        if let index = scenes.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
            scenes[index] = scene
        } else {
            scenes.append(scene)
        }
        status = Status(command: "saved scene \"\(name)\" (\(scene.entries.count) windows)", error: nil)
    }

    func restore(_ scene: Scene) {
        guard !awaitingSnapshot, busyDesk == nil, snap.session != nil else { return }
        let plan = scene.plan(in: snap)
        if plan.commands.isEmpty {
            let note = plan.skipped.isEmpty ? "Everything is in place" : "No windows moved"
            status = Status(command: "\(scene.name) · \(note)\(plan.skipped)", error: nil)
        } else {
            execMany(plan.commands, label: "\(scene.name) · moved \(plan.commands.count)\(plan.skipped)")
        }
    }

    func deleteScene(_ scene: Scene) { scenes.removeAll { $0.name == scene.name } }

    /// Sends every window back to the workspace its `on-window-detected` rule assigns.
    private func tidy() {
        guard let session = snap.session else { return }
        let snapshot = snap
        work.async { [client] in
            let rules = client.homeRules(for: snapshot)
            let commands = snapshot.windows.compactMap { window -> [String]? in
                guard let rule = rules.first(where: { $0.matches(window) }), rule.workspace != window.workspace
                else { return nil }
                return ["move-node-to-workspace", "--window-id", String(window.id), rule.workspace]
            }
            DispatchQueue.main.async {
                guard self.snap.session == session else { return }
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
        let process = CompanionRuntime.current.childProcess()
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
        guard busyDesk == nil else { return }
        browserMode.toggle()
        inputSelected = false
        tabBrowser = nil
        tabQuery = ""
        tabIndex = 0
        if browserMode { loadTabs() }
    }

    func loadTabs() {
        guard interactive else { return }
        tabRequest += 1
        let request = tabRequest
        tabsLoading = true
        let extra = config.browsers ?? [:]
        DispatchQueue.global(qos: .userInitiated).async {
            let (tabs, problem) = Browsers.fetch(extra: extra)
            DispatchQueue.main.async {
                guard request == self.tabRequest else { return }
                self.tabsLoading = false
                self.tabs = tabs
                if let browser = self.tabBrowser, !tabs.contains(where: { $0.bundleId == browser }) {
                    self.tabBrowser = nil
                }
                self.tabsProblem = problem
                self.tabIndex = min(self.tabIndex, max(0, self.filteredTabs.count - 1))
                if !tabs.isEmpty { self.defaults?.set(true, forKey: "browserUsed") }
                self.noteTabUsage(tabs.filter(\.active).map { ($0.bundleId, $0.windowKey, $0.url) })
                // Forget tabs that are no longer open (only a full listing can tell).
                if problem == nil {
                    let kept = Self.openTabUsage(self.tabUsed, tabs: tabs)
                    if kept != self.tabUsed {
                        self.tabUsed = kept
                        self.defaults?.set(kept, forKey: "tabUsed")
                    }
                }
                self.harvestTabPreviews()
            }
        }
    }

    /// Legacy history used URLs alone. Retain a timestamp only when its browser is unambiguous.
    static func openTabUsage(_ history: [String: Double], tabs: [BrowserTab]) -> [String: Double] {
        var result: [String: Double] = [:]
        for (url, group) in Dictionary(grouping: tabs, by: \.url) where !url.isEmpty {
            let keys = Set(group.map(\.usageKey))
            for key in keys {
                result[key] = history[key] ?? (keys.count == 1 ? history[url] : nil)
            }
        }
        return result
    }

    var tabSources: [BrowserTab] {
        var seen = Set<String>()
        return tabs.filter { seen.insert($0.bundleId).inserted }
    }

    func filterBrowser(_ bundleID: String?) {
        tabBrowser = bundleID
        tabIndex = 0
    }

    /// Tabs matching the filter: recently used ones first (most recent first), then the rest in the
    /// browsers' own window and tab order.
    var filteredTabs: [BrowserTab] {
        let tokens = tabQuery.lowercased().split(separator: " ")
        let matching = tabs.filter { tab in
            if let tabBrowser, tab.bundleId != tabBrowser { return false }
            if tokens.isEmpty { return true }
            let haystack = (tab.title + " " + tab.url + " " + tab.app).lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
        let recent = matching.filter { tabUsed[$0.usageKey] != nil }
            .sorted { (tabUsed[$0.usageKey] ?? 0) > (tabUsed[$1.usageKey] ?? 0) }
        return recent + matching.filter { tabUsed[$0.usageKey] == nil }
    }

    /// Section a tab is listed under: "recent", or its browser window.
    func tabSection(_ tab: BrowserTab) -> String { tabUsed[tab.usageKey] != nil ? "recent" : tab.windowKey }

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
            let key = BrowserTab.usageKey(bundleId: tab.bundleId, url: tab.url)
            if let previous = lastActiveTab[tab.windowKey], previous != tab.url { used[key] = now }
            if isFrontWindow, tab.bundleId == front { used[key] = now }
            lastActiveTab[tab.windowKey] = tab.url
        }
        if used != tabUsed {
            tabUsed = used
            self.defaults?.set(used, forKey: "tabUsed")
        }
    }

    /// Background look, kept cheap: it runs only while a browser is the front app (otherwise no tab is
    /// being used), asks that one browser for just its active tabs, and only once browser mode has been
    /// used (so the permission exists).
    func trackTabs() {
        guard interactive, Store.harvestsTabs, !browserMode, self.defaults?.bool(forKey: "browserUsed") == true,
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

    /// A browser window's preview is a picture of its active tab; remember it under that tab's URL.
    private func harvestTabPreviews() {
        guard !tabs.isEmpty, !thumbnails.isEmpty else { return }
        var next = tabPreviews
        for tab in tabs where tab.active && !tab.url.isEmpty {
            if let window = snap.browserWindow(for: tab, activeTitle: tab.title), let image = thumbnails[window.id] {
                next[tab.usageKey] = image
            }
        }
        if next.count > 400 {
            let keys = Set(tabs.map(\.usageKey))
            next = next.filter { keys.contains($0.key) }
        }
        tabPreviews = next
    }

    func activate(_ tab: BrowserTab) {
        guard interactive, !tabActionPending else { return }
        tabActionPending = true
        let sequence = openSequence
        let session = snap.session
        let desk = snap.desks?.active
        let hide = config.hideBackgroundTabs != false
        let previousTitle = tabs.first { $0.windowKey == tab.windowKey && $0.active }?.title
        let previous = snap.browserWindow(for: tab, activeTitle: previousTitle)
        work.async { [client] in
            let activated = Browsers.activate(tab)
            DispatchQueue.main.async {
                self.tabActionPending = false
                guard self.openSequence == sequence else { return }
                guard activated else {
                    self.tabsProblem = "Couldn’t open that \(tab.app) tab. Reload the tab list with ⌘R."
                    return
                }
                if !tab.url.isEmpty {
                    self.tabUsed[tab.usageKey] = Date().timeIntervalSince1970
                    self.defaults?.set(self.tabUsed, forKey: "tabUsed")
                    self.lastActiveTab[tab.windowKey] = tab.url
                }
                self.close()
            }
            // Browser mode also works offline. Only ask the original manager to follow the tab.
            guard activated, let session else { return }
            let snapshot = client.fetch(hideBackgroundTabs: hide)
            guard snapshot.session == session, snapshot.desks?.active == desk,
                  let target = snapshot.activatedBrowserWindow(for: tab, previous: previous) else { return }
            let revision = snapshot.capabilities.contains("expected-revision") ? snapshot.revision : nil
            _ = client.execute([["focus", "--window-id", String(target.id)]], on: session, expectedRevision: revision)
        }
    }

    func closeTab(_ tab: BrowserTab) {
        guard interactive, !tabActionPending else { return }
        tabActionPending = true
        DispatchQueue.global(qos: .userInitiated).async {
            let closed = Browsers.close(tab)
            DispatchQueue.main.async {
                self.tabActionPending = false
                if closed { self.loadTabs() }
                else { self.tabsProblem = "Couldn’t close that \(tab.app) tab. Reload the tab list with ⌘R." }
            }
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
            if !tabQuery.isEmpty { tabQuery = ""; tabIndex = 0 }
            else if tabBrowser != nil { filterBrowser(nil) }
            else { browserMode = false }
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
        if awaitingSnapshot || busyDesk != nil {
            if code == 53 || code == 36 || code == 76 { close() }
            return
        }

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

        handleShortcut(Key(name, mods))
    }

    func handleShortcut(_ key: Key) {
        guard !awaitingSnapshot, busyDesk == nil else { return }
        var name = key.name
        let mods = key.mods
        if snap.session == nil {
            if name == "r", mods == .cmd { refresh() }
            if name == "b", mods == .shift { toggleBrowserMode() }
            return
        }
        if mods == .ctrl, (name == "[" || name == "]"), keyMap[key] == nil,
           let picker = DeskPickerState(snap), let target = picker.adjacent(step: name == "[" ? -1 : 1) {
            selectDesk(target, from: picker)
            return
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
