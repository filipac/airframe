import AppKit
import SwiftUI

private func layoutLabel(_ layout: String) -> String {
    switch layout {
    case "h_tiles": "Horizontal tiles"
    case "v_tiles": "Vertical tiles"
    case "h_accordion": "Horizontal accordion"
    case "v_accordion": "Vertical accordion"
    default: layout.replacingOccurrences(of: "_", with: " ")
    }
}

enum Theme {
    static let accent = Color(red: 1.0, green: 0.74, blue: 0.29)
    static let scrim = Color.black.opacity(0.62)
    static let card = Color(white: 0.11).opacity(0.94)
    static let cardHover = Color(white: 0.17).opacity(0.96)
    static let line = Color.white.opacity(0.09)
    static let dim = Color.white.opacity(0.52)
    static let faint = Color.white.opacity(0.32)
    static let error = Color(red: 1.0, green: 0.45, blue: 0.42)
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for bundleId: String) -> NSImage {
        if let cached = cache[bundleId] { return cached }
        let image: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Application")
                ?? NSWorkspace.shared.icon(for: .application)
        }
        cache[bundleId] = image
        return image
    }
}

struct KeyCap: View {
    let label: String
    var active = false

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(active ? Color.black : Color.white.opacity(0.85))
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 19)
            .background(RoundedRectangle(cornerRadius: 4).fill(active ? Theme.accent : Color.white.opacity(0.13)))
    }
}

struct OverlayView: View {
    @ObservedObject var store: Store

    var body: some View {
        ZStack {
            Theme.scrim
                .contentShape(Rectangle())
                .onTapGesture { store.close() }
            GeometryReader { geometry in
            let wide = geometry.size.width >= 1700
            VStack(alignment: .leading, spacing: 16) {
                HeaderView(store: store)
                if store.browserMode {
                    BrowserView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if store.snap.session == nil {
                    ManagerUnavailableView(store: store)
                } else {
                    if let picker = DeskPickerState(store.snap) {
                        DeskPicker(store: store, state: picker)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        ScrollView(.vertical, showsIndicators: false) {
                            WorkspacesView(store: store)
                                .coordinateSpace(name: "workspaces")
                        }
                        // The controller reveals the focused workspace on each open; this covers the
                        // list being rebuilt when leaving browser mode.
                        .onAppear { store.revealFocused() }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        ScrollView(.vertical, showsIndicators: false) {
                            CommandsView(store: store, wide: wide)
                        }
                        .frame(width: wide ? 852 : 420)
                    }
                    .id(store.snap.session)
                    .id(store.switchingDesk ?? store.snap.desks?.active)
                    .disabled(store.busyDesk != nil)
                    .allowsHitTesting(store.busyDesk == nil)
                }
                FooterView(store: store)
            }
            .allowsHitTesting(!store.awaitingSnapshot)
            .padding(.horizontal, 36)
            .padding(.top, 44)
            .padding(.bottom, 24)
            .frame(maxWidth: 1760)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Any click that no card, window row or button claims closes the overlay.
            .contentShape(Rectangle())
            .onTapGesture { if store.busyDesk == nil { store.close() } }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)

    }
}

extension View {
    /// Keeps this view's frame within the workspace list recorded in the store under `key`.
    func cursorAnchor(_ key: String, in store: Store) -> some View {
        background(GeometryReader { geometry in
            let frame = geometry.frame(in: .named("workspaces"))
            Color.clear
                .onAppear { store.frames[key] = frame }
                .onChange(of: frame) { _, frame in store.frames[key] = frame }
        })
    }
}

// MARK: Header

struct HeaderView: View {
    @ObservedObject var store: Store

    var body: some View {
        let snapshot = store.displayedSnapshot
        HStack(spacing: 14) {
            if store.browserMode {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Browser tabs").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.accent)
                        InputText(text: store.tabQuery, selected: store.inputSelected)
                        Tag(text: "\(store.filteredTabs.count) of \(store.tabs.count)")
                        if store.tabsLoading { Tag(text: "loading…") }
                    }
                    Text("type to filter · arrows select · ⏎ switch to tab · ⌘W close tab · ⌘R reload list · ⌘A select all · esc back")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                }
            } else if let target = store.switchingDesk, snapshot.focusedWindow == nil {
                VStack(alignment: .leading, spacing: 2) {
                    Text(target).font(.system(size: 20, weight: .semibold))
                    let count = snapshot.windows.count
                    Text(store.loadingDesk == nil ? "\(count) window\(count == 1 ? "" : "s")" : "Loading windows…")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                }
            } else if let pending = store.pending, store.switchingDesk == nil {
                PromptView(store: store, pending: pending)
            } else if !store.marked.isEmpty && store.switchingDesk == nil {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(store.marked.count) window\(store.marked.count == 1 ? "" : "s") selected")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    Text("M send to workspace · P pull here · X close · O float · N minimize · F fullscreen · drag one to move all · esc clear")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.dim)
                }
            } else if let window = snapshot.focusedWindow {
                Image(nsImage: AppIcons.icon(for: window.bundleId))
                    .resizable()
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(window.app).font(.system(size: 20, weight: .semibold))
                    Text(window.title.isEmpty ? "untitled" : window.title)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Tag(text: "Workspace \(window.workspace)", accent: true)
                if snapshot.supportsGroups, let workspace = snapshot.focusedWorkspace,
                   workspace.zoomed, let active = workspace.activeGroup {
                    Tag(text: "Zoom · \(active + 1) of \(workspace.groups.count)", accent: true)
                } else if let viewport = snapshot.focusedWorkspace?.viewport, !window.isFloating {
                    Tag(text: viewport.label)
                } else {
                    Tag(text: layoutLabel(window.layout))
                }
                if window.fullscreen { Tag(text: "fullscreen") }
            } else if store.snap.session == nil {
                Text("Companion").font(.system(size: 20, weight: .semibold))
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("No focused window").font(.system(size: 20, weight: .semibold))
                    Text("Workspace \(store.snap.focusedWorkspace?.name ?? "–") is empty")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.dim)
                }
            }
            if let manager = store.snap.session {
                HStack(spacing: 5) {
                    Image(systemName: manager.instance == nil ? "rectangle.split.2x1" : "square.stack.3d.up")
                        .foregroundStyle(Theme.accent)
                    Text(manager.name)
                }
                .font(.system(size: 12, weight: .medium))
                .fixedSize()
                .accessibilityLabel("Connected to \(manager.name)")
            }
            Spacer(minLength: 12)
            if store.awaitingSnapshot {
                ProgressView().controlSize(.small)
                Text("Refreshing windows…").font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            if snapshot.mode != "main" { Tag(text: "mode: \(snapshot.mode)", accent: true) }
            Chip(action: { store.toggleBrowserMode() }) {
                Image(systemName: store.browserMode ? "rectangle.3.group" : "globe").font(.system(size: 11))
                Text(store.browserMode ? "Workspaces" : "Browser tabs").font(.system(size: 12))
                KeyCap(label: store.browserMode ? "esc" : "⇧B")
            }
            .disabled(store.busyDesk != nil)
        }
        .frame(height: 48)
    }
}

struct PromptView: View {
    @ObservedObject var store: Store
    let pending: Pending

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(pending.kind == .raw ? store.snap.session?.name.lowercased() ?? "Run command" : pending.kind.prompt)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                switch pending.kind {
                case .recent:
                    // The most recently used windows, in order; Tab walks along this strip.
                    let windows = Array(store.recentWindows.prefix(9))
                    ForEach(Array(windows.enumerated()), id: \.element.id) { index, window in
                        HStack(spacing: 5) {
                            Image(nsImage: AppIcons.icon(for: window.bundleId)).resizable().frame(width: 18, height: 18)
                            Text(window.app).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(index == pending.index ? Theme.accent.opacity(0.35) : Color.white.opacity(0.07)))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(index == pending.index ? Theme.accent : .clear))
                    }
                    if pending.index >= windows.count, let id = store.highlightId,
                       let window = store.snap.windows.first(where: { $0.id == id }) {
                        Text("… \(window.app)").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accent)
                    }
                case .launch:
                    ForEach(store.config.apps ?? []) { app in
                        HStack(spacing: 5) {
                            KeyCap(label: app.key.uppercased())
                            Text(app.name).font(.system(size: 12, weight: .medium))
                        }
                    }
                    if (store.config.apps ?? []).isEmpty {
                        Text("no apps in config.json").font(.system(size: 13)).foregroundStyle(Theme.dim)
                    }
                case .restoreScene:
                    InputText(text: pending.buffer, selected: store.inputSelected)
                    ForEach(store.sceneMatches) { scene in Tag(text: scene.name, accent: true) }
                default:
                    InputText(text: pending.buffer, selected: store.inputSelected)
                }
            }
            Text(pending.kind.hint)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
        }
    }
}

/// The text being typed in a prompt, with a caret; highlighted as a whole after ⌘A.
struct InputText: View {
    let text: String
    let selected: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text(text)
                .foregroundStyle(selected ? Color.black : .white)
                .padding(.horizontal, selected ? 3 : 0)
                .background(RoundedRectangle(cornerRadius: 3).fill(selected ? Theme.accent : .clear))
            Text("▏")
        }
        .font(.system(size: 20, weight: .semibold, design: .monospaced))
    }
}

struct Tag: View {
    let text: String
    var accent = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(accent ? Theme.accent : Theme.dim)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().stroke(accent ? Theme.accent.opacity(0.55) : Theme.line))
    }
}

// MARK: Workspaces

struct WorkspacesView: View {
    @ObservedObject var store: Store

    private let cardColumns = [GridItem(.adaptive(minimum: 270, maximum: 440), spacing: 10, alignment: .top)]
    private let chipColumns = [GridItem(.adaptive(minimum: 46, maximum: 70), spacing: 6)]
    private let pinnedColumns = [GridItem(.adaptive(minimum: 400), spacing: 10, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            let snapshot = store.displayedSnapshot
            let pinned = store.pinnedWorkspaces(in: snapshot)
            if let target = store.loadingDesk {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Opening \(target)…").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim)
                }
                .frame(maxWidth: .infinity, minHeight: 88)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
            }
            if !pinned.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "pin.fill")
                        Text("Pinned").font(.system(size: 13, weight: .semibold))
                        Rectangle().fill(Theme.line).frame(height: 1)
                    }
                    .foregroundStyle(Theme.dim)
                    LazyVGrid(columns: pinnedColumns, alignment: .leading, spacing: 10) {
                        ForEach(Array(pinned.enumerated()), id: \.element.id) { index, workspace in
                            WorkspaceCard(store: store, workspace: workspace, rank: index + 1)
                        }
                    }
                }
                .cursorAnchor("section-pinned", in: store)
            }
            ForEach(snapshot.monitors) { monitor in
                let all = snapshot.workspaces.filter { $0.monitorId == monitor.id && !store.isPinned($0.name) }
                let busy = all.filter { $0.visible || $0.focused || !snapshot.windows(in: $0.name).isEmpty }
                let empty = all.filter { workspace in !busy.contains(workspace) }
                if !all.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "display")
                            Text(monitor.name).font(.system(size: 13, weight: .semibold))
                            if monitor.id == snapshot.focusedMonitorId { Tag(text: "focused", accent: true) }
                            Rectangle().fill(Theme.line).frame(height: 1)
                        }
                        .foregroundStyle(Theme.dim)
                        LazyVGrid(columns: cardColumns, alignment: .leading, spacing: 10) {
                            ForEach(busy) { WorkspaceCard(store: store, workspace: $0) }
                        }
                        if !empty.isEmpty {
                            LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 6) {
                                ForEach(empty) { WorkspaceChip(store: store, workspace: $0) }
                            }
                        }
                    }
                    .cursorAnchor("section-monitor-\(monitor.id)", in: store)
                }
            }
        }
    }
}

/// Shared behaviour of anything that represents a workspace: click, ⌥click, drop target, context menu.
struct WorkspaceTarget: ViewModifier {
    @ObservedObject var store: Store
    let workspace: AWorkspace
    @Binding var dropping: Bool

    func body(content: Content) -> some View {
        let snapshot = store.displayedSnapshot
        return content
            .id("workspace-" + workspace.name)
            // An empty focused workspace has no window to point at, so the card itself is the target.
            .cursorAnchor("workspace-" + workspace.name, in: store)
            .contentShape(Rectangle())
            .onTapGesture {
                guard workspace.session == snapshot.session else { return }
                store.withDesktop(snapshot) {
                    if NSEvent.modifierFlags.contains(.option) {
                        store.sendFocusedWindow(to: workspace.name)
                    } else {
                        store.goTo(workspace: workspace.name)
                    }
                }
            }
            .dropDestination(for: String.self) { items, _ in
                guard let token = items.first, snapshot.desks?.active == store.snap.desks?.active else { return false }
                return store.drop(token, on: workspace)
            } isTargeted: { dropping = $0 }
            .contextMenu {
                Button("Go to workspace \(workspace.name)") { store.withDesktop(snapshot) { store.goTo(workspace: workspace.name) } }
                Button("Send focused window here") { store.withDesktop(snapshot) { store.sendFocusedWindow(to: workspace.name) } }
                Button("Summon to focused monitor") { store.withDesktop(snapshot) { store.exec(["summon-workspace", workspace.name]) } }
                let moves = WorkspaceLayoutMove.choices(for: workspace, in: snapshot)
                if !moves.isEmpty {
                    Menu("Move layout to…") {
                        ForEach(moves, id: \.destination) { move in
                            let monitor = snapshot.workspaces.first { $0.name == move.destination }?.monitorId
                            let display = snapshot.monitors.first { $0.id == monitor && $0.id != workspace.monitorId }
                            Button(move.destination + (display.map { "  ·  \($0.name)" } ?? "")) {
                                store.moveLayout(move)
                            }
                        }
                    }
                }
                Menu("Move to monitor") {
                    ForEach(snapshot.monitors) { monitor in
                        Button(monitor.name) {
                            store.withDesktop(snapshot) {
                                store.exec(["move-workspace-to-monitor", "--workspace", workspace.name, monitor.name])
                            }
                        }
                    }
                }
                Divider()
                Button(store.isPinned(workspace.name) ? "Unpin" : "Pin") { store.togglePin(workspace.name) }
                if store.isPinned(workspace.name) {
                    Button("Move pin earlier") { store.movePin(workspace.name, by: -1) }
                        .disabled(store.pinned.first == workspace.name)
                    Button("Move pin later") { store.movePin(workspace.name, by: 1) }
                        .disabled(store.pinned.last == workspace.name)
                }
                Divider()
                Button("Balance sizes") { store.withDesktop(snapshot) { store.exec(["balance-sizes", "--workspace", workspace.name]) } }
                Button("Flatten tree") { store.withDesktop(snapshot) { store.exec(["flatten-workspace-tree", "--workspace", workspace.name]) } }
            }
    }
}

extension View {
    /// Dim or highlight a workspace while the user is typing a workspace name.
    func typedMatch(_ store: Store, _ name: String) -> some View {
        let typing = store.switchingDesk == nil && store.pending?.kind.isWorkspace == true
        let hit = typing && store.workspaceMatches.contains(name)
        return opacity(typing && !hit ? 0.28 : 1)
    }
}

struct WorkspaceCard: View {
    @ObservedObject var store: Store
    let workspace: AWorkspace
    /// 1-based pin rank; pinned cards are drawn larger and answer to that digit key.
    var rank: Int?
    @State private var hovering = false
    @State private var dropping = false

    var body: some View {
        let windows = store.displayedSnapshot.windows(in: workspace.name)
        let large = rank != nil
        VStack(alignment: .leading, spacing: large ? 8 : 6) {
            HStack(spacing: 8) {
                Text(workspace.name)
                    .font(.system(size: large ? 22 : 17, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .help(workspace.name)
                    .foregroundStyle(workspace.focused ? Color.black : .white)
                    .padding(.horizontal, large ? 9 : 7)
                    .frame(minWidth: large ? 38 : 30, minHeight: large ? 32 : 26)
                    .background(RoundedRectangle(cornerRadius: 6)
                        .fill(workspace.focused ? Theme.accent : Color.white.opacity(0.13)))
                if large, let monitor = store.displayedSnapshot.monitors.first(where: { $0.id == workspace.monitorId }) {
                    Text(monitor.name).font(.system(size: 11)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                if workspace.visible && !workspace.focused {
                    Text("visible").font(.system(size: 11)).foregroundStyle(Theme.dim)
                }
                Spacer()
                if let rank, rank <= 9 { KeyCap(label: String(rank)) }
                if workspace.screenMode == .scrolling {
                    ScrollingViewportLabel(viewport: workspace.viewport)
                } else {
                    Text(layoutLabel(workspace.rootLayout))
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .foregroundStyle(Theme.dim)
                }
            }
            if store.displayedSnapshot.supportsGroups, workspace.groups.count > 1 {
                WorkspaceGroupMap(store: store, workspace: workspace)
            }
            if windows.isEmpty {
                Text("empty").font(.system(size: 12)).foregroundStyle(Theme.faint).padding(.leading, 2)
            } else if store.previewsEnabled {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: large ? 175 : 150), spacing: 6, alignment: .top)],
                          spacing: 6) {
                    ForEach(windows) { WindowTile(store: store, window: $0, large: large) }
                }
            } else {
                VStack(spacing: 1) {
                    ForEach(windows) { WindowRow(store: store, window: $0) }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(hovering ? Theme.cardHover : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(dropping ? Theme.accent : (workspace.focused ? Theme.accent.opacity(0.6) : Theme.line),
                    lineWidth: dropping ? 2 : 1))
        .onHover { hovering = $0 }
        .modifier(WorkspaceTarget(store: store, workspace: workspace, dropping: $dropping))
        .typedMatch(store, workspace.name)
    }
}

struct WorkspaceChip: View {
    @ObservedObject var store: Store
    let workspace: AWorkspace
    @State private var hovering = false
    @State private var dropping = false

    var body: some View {
        Text(workspace.name)
            .font(.system(size: 13, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .help(workspace.name)
            .foregroundStyle(hovering ? .white : Theme.dim)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Theme.cardHover : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(dropping ? Theme.accent : Theme.line, lineWidth: dropping ? 2 : 1))
            .onHover { hovering = $0 }
            .modifier(WorkspaceTarget(store: store, workspace: workspace, dropping: $dropping))
            .typedMatch(store, workspace.name)
    }
}

/// Click, drag and context menu shared by the row and tile presentations of a window.
struct WindowTarget: ViewModifier {
    @ObservedObject var store: Store
    let window: AWindow

    func body(content: Content) -> some View {
        let snapshot = store.displayedSnapshot
        return content
            .cursorAnchor("window-\(window.id)", in: store)
            .contentShape(Rectangle())
            .opacity(store.switchingDesk != nil || store.matches(window) ? 1 : 0.22)
            .onTapGesture {
                guard window.session == snapshot.session else { return }
                store.withDesktop(snapshot) {
                    if NSEvent.modifierFlags.contains(.command) {
                        store.toggleMark(window.id)
                    } else {
                        store.focus(window: window)
                    }
                }
            }
            .draggable(window.dragToken)
            .contextMenu {
                let id = String(window.id)
                Button("Focus") { store.withDesktop(snapshot) { store.focus(window: window) } }
                if snapshot.supportsGroups,
                   let workspace = snapshot.workspaces.first(where: { $0.name == window.workspace }),
                   workspace.groups.count > 1,
                   let index = workspace.groups.firstIndex(where: { $0.windows.contains(UInt64(window.id)) }) {
                    let restore = workspace.zoomed && workspace.activeGroup == index
                    Button(restore ? "Restore split" : "Zoom this group") {
                        store.withDesktop(snapshot) { store.zoom(window: window, restore: restore) }
                    }
                }
                Button("Pull here") { store.withDesktop(snapshot) { store.pull([window.id]) } }
                Button(store.marked.contains(window.id) ? "Deselect" : "Select") { store.withDesktop(snapshot) { store.toggleMark(window.id) } }
                Menu("Send to workspace") {
                    ForEach(snapshot.workspaces) { workspace in
                        Button(workspace.name) { store.withDesktop(snapshot) { store.move(windowId: window.id, to: workspace.name) } }
                    }
                }
                let moves = WindowDeskMove.choices(for: window, in: snapshot)
                if moves.count == 1, let move = moves.first {
                    Button("Move to \(move.destination) · Workspace \(window.workspace)") { store.sendWindow(move) }
                } else if !moves.isEmpty {
                    Menu("Move to desk · Workspace \(window.workspace)") {
                        ForEach(moves, id: \.destination) { move in
                            Button(move.destination) { store.sendWindow(move) }
                        }
                    }
                }
                Divider()
                Button("Float / tile") { store.withDesktop(snapshot) { store.exec(["layout", "--window-id", id, "floating", "tiling"]) } }
                Button("Fullscreen") { store.withDesktop(snapshot) { store.exec(["fullscreen", "--window-id", id]) } }
                Button("Minimize") { store.withDesktop(snapshot) { store.exec(["macos-native-minimize", "--window-id", id]) } }
                Divider()
                Button("Close") { store.withDesktop(snapshot) { store.exec(["close", "--window-id", id]) } }
            }
    }
}

/// A window shown as a live preview with its app icon and name underneath.
struct WindowTile: View {
    @ObservedObject var store: Store
    let window: AWindow
    var large = false
    @State private var hovering = false

    var body: some View {
        let focused = window.id == store.displayedSnapshot.focusedWindowId
        let marked = store.switchingDesk == nil && store.marked.contains(window.id)
        let hit = store.switchingDesk == nil && (store.highlightId == window.id || marked)
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35))
                if let preview = store.displayedThumbnails[window.id] {
                    Image(nsImage: preview)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .padding(3)
                } else {
                    Image(nsImage: AppIcons.icon(for: window.bundleId))
                        .resizable()
                        .frame(width: 34, height: 34)
                        .opacity(0.85)
                }
            }
            .frame(height: large ? 124 : 104)
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(focused || hit ? Theme.accent : Color.white.opacity(hovering ? 0.4 : 0.1),
                        lineWidth: hit ? 2.5 : (focused ? 1.5 : 1)))
            .overlay(alignment: .topLeading) {
                if store.switchingDesk == nil, let label = store.hints[window.id] { HintLabel(text: label).padding(5) }
            }
            .overlay(alignment: .topTrailing) {
                if let badge = store.badges[window.bundleId] { UnreadBadge(text: badge).padding(4) }
            }
            .overlay(alignment: .bottomTrailing) {
                if marked {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.black, Theme.accent)
                        .padding(4)
                }
            }
            HStack(spacing: 5) {
                Image(nsImage: AppIcons.icon(for: window.bundleId))
                    .resizable()
                    .frame(width: 15, height: 15)
                Text(window.app)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(focused ? Theme.accent : .white)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if window.suppressedByZoom { ParkedIcon() }
                if window.isFloating {
                    Image(systemName: "macwindow.on.rectangle").font(.system(size: 9)).foregroundStyle(Theme.faint)
                }
            }
            Text(window.title.isEmpty ? " " : window.title)
                .font(.system(size: 10))
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 7)
            .fill(hit ? Theme.accent.opacity(0.25) : Color.white.opacity(hovering ? 0.1 : 0)))
        .onHover { hovering = $0 }
        .help(window.title)
        .modifier(WindowTarget(store: store, window: window))
    }
}

struct ParkedIcon: View {
    var body: some View {
        Image(systemName: "rectangle.dashed")
            .font(.system(size: 11)).foregroundStyle(Theme.dim)
            .help("Outside the current view. Focus this window to reveal it.")
            .accessibilityLabel("Outside the current view")
    }
}

struct WindowRow: View {
    @ObservedObject var store: Store
    let window: AWindow
    @State private var hovering = false

    var body: some View {
        let focused = window.id == store.displayedSnapshot.focusedWindowId
        let marked = store.switchingDesk == nil && store.marked.contains(window.id)
        let hit = store.switchingDesk == nil && (store.highlightId == window.id || marked)
        HStack(spacing: 7) {
            if store.switchingDesk == nil, let label = store.hints[window.id] { HintLabel(text: label) }
            if marked { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
            Image(nsImage: AppIcons.icon(for: window.bundleId))
                .resizable()
                .frame(width: 18, height: 18)
            Text(window.app)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(focused ? Theme.accent : .white)
                .lineLimit(1)
                .layoutPriority(1)
            Text(window.title)
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let badge = store.badges[window.bundleId] { UnreadBadge(text: badge) }
            if window.suppressedByZoom { ParkedIcon() }
            if window.isFloating {
                Image(systemName: "macwindow.on.rectangle").font(.system(size: 10)).foregroundStyle(Theme.faint)
            }
            if window.fullscreen {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9))
                    .foregroundStyle(Theme.faint)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6)
            .fill(hit ? Theme.accent.opacity(0.28) : (hovering ? Color.white.opacity(0.12) : (focused ? Theme.accent.opacity(0.1) : .clear))))
        .onHover { hovering = $0 }
        .modifier(WindowTarget(store: store, window: window))
    }
}

// MARK: Browser tabs

struct BrowserView: View {
    @ObservedObject var store: Store

    var body: some View {
        let tabs = store.filteredTabs
        let position = Dictionary(uniqueKeysWithValues: tabs.enumerated().map { ($1.id, $0) })
        // Recently used tabs lead; the rest keep the browser's own window order.
        let windowKeys = tabs.reduce(into: [String]()) { keys, tab in
            let section = store.tabSection(tab)
            if keys.last != section { keys.append(section) }
        }
        GeometryReader { geometry in
            let columnCount = max(1, Int((geometry.size.width + 10) / 250))
            let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columnCount)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if store.tabSources.count > 1 { BrowserSources(store: store) }
                        if let problem = store.tabsProblem {
                            Text(problem).font(.system(size: 13)).foregroundStyle(Theme.error)
                        }
                        if tabs.isEmpty && store.tabsProblem == nil {
                            Text(store.tabsLoading ? "Reading tabs…" : "No tabs match")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.dim)
                        }
                        ForEach(windowKeys, id: \.self) { key in
                            let group = tabs.filter { store.tabSection($0) == key }
                            if let first = group.first {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 8) {
                                        if key == "recent" {
                                            Image(systemName: "clock")
                                            Text("Recently used").font(.system(size: 13, weight: .semibold))
                                        } else {
                                            Image(nsImage: AppIcons.icon(for: first.bundleId))
                                                .resizable()
                                                .frame(width: 16, height: 16)
                                            Text(first.app).font(.system(size: 13, weight: .semibold))
                                        }
                                        Text("\(group.count) tab\(group.count == 1 ? "" : "s")")
                                            .font(.system(size: 11))
                                        Rectangle().fill(Theme.line).frame(height: 1)
                                    }
                                    .foregroundStyle(Theme.dim)
                                    LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                                        ForEach(group) { tab in
                                            TabTile(store: store, tab: tab,
                                                    selected: position[tab.id] == store.tabIndex)
                                                .id(tab.id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .onChange(of: store.selectedTab?.id) { _, _ in
                    if let tab = store.selectedTab { proxy.scrollTo(tab.id) }
                }
            }
            .onAppear { store.tabColumns = columnCount }
            .onChange(of: columnCount) { _, count in store.tabColumns = count }
        }
    }
}

private struct BrowserSources: View {
    @ObservedObject var store: Store

    var body: some View {
        let counts = Dictionary(grouping: store.tabs, by: \.bundleId).mapValues(\.count)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                choice(nil, title: "All browsers", count: store.tabs.count)
                ForEach(store.tabSources, id: \.bundleId) { tab in
                    choice(tab.bundleId, title: tab.app, count: counts[tab.bundleId] ?? 0)
                }
            }
        }
    }

    private func choice(_ id: String?, title: String, count: Int) -> some View {
        let selected = store.tabBrowser == id
        return Button { store.filterBrowser(id) } label: {
            HStack(spacing: 6) {
                if let id {
                    Image(nsImage: AppIcons.icon(for: id)).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: "globe")
                }
                Text(title)
                Text(String(count)).monospacedDigit().opacity(0.7)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(selected ? Color.black : Color.white)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(selected ? Theme.accent : Theme.cardHover))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TabTile: View {
    @ObservedObject var store: Store
    let tab: BrowserTab
    let selected: Bool
    @State private var hovering = false

    static func age(since time: Double) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince1970 - time))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.35))
                if let preview = store.tabPreviews[tab.usageKey] {
                    Image(nsImage: preview)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .padding(3)
                } else {
                    // No picture exists for a tab that has not been on screen; show the site instead.
                    VStack(spacing: 4) {
                        Text(String((tab.host.isEmpty ? tab.app : tab.host).prefix(1)).uppercased())
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text(tab.host).font(.system(size: 10)).foregroundStyle(Theme.faint).lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                }
            }
            .frame(height: 110)
            .overlay(alignment: .topTrailing) {
                if tab.active { Tag(text: "active", accent: true).padding(4) }
            }
            Text(tab.displayTitle)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            HStack(spacing: 5) {
                Image(nsImage: AppIcons.icon(for: tab.bundleId)).resizable().frame(width: 13, height: 13)
                Text(tab.app).fontWeight(.semibold).foregroundStyle(Color.white.opacity(0.82)).lineLimit(1).layoutPriority(1)
                Text(tab.host).lineLimit(1)
                Spacer(minLength: 0)
                if let used = store.tabUsed[tab.usageKey] { Text(Self.age(since: used)).fixedSize() }
            }
            .font(.system(size: 10))
            .foregroundStyle(Theme.dim)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9)
            .fill(selected ? Theme.accent.opacity(0.2) : (hovering ? Theme.cardHover : Theme.card)))
        .overlay(RoundedRectangle(cornerRadius: 9)
            .stroke(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { store.activate(tab) }
        .help("\(tab.app) · \(tab.url.isEmpty ? tab.displayTitle : tab.url)")
        .contextMenu {
            Button("Switch to tab") { store.activate(tab) }
            Button("Close tab") { store.closeTab(tab) }
        }
    }
}

// MARK: Commands

struct CommandsView: View {
    @ObservedObject var store: Store
    let wide: Bool

    var body: some View {
        let groups = store.commandGroups
        if wide {
            // Two balanced columns so every shortcut is visible without scrolling.
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) {
                    DirectionPanel(store: store)
                    ForEach(groups.prefix(2)) { GroupPanel(store: store, group: $0) }
                    ScenesPanel(store: store)
                    LemonPanel(store: store)
                    MailPanel(store: store)
                }
                VStack(spacing: 12) {
                    ForEach(groups.dropFirst(2)) { GroupPanel(store: store, group: $0) }
                    AppsPanel(store: store)
                }
            }
        } else {
            VStack(spacing: 12) {
                DirectionPanel(store: store)
                LemonPanel(store: store)
                MailPanel(store: store)
                ForEach(groups) { GroupPanel(store: store, group: $0) }
                ScenesPanel(store: store)
                AppsPanel(store: store)
            }
        }
    }
}

/// Label typed to pick a window in the jump, pull and select modes.
struct HintLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 15, weight: .heavy, design: .rounded))
            .foregroundStyle(.black)
            .padding(.horizontal, 6)
            .frame(minWidth: 24, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.accent))
            .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
    }
}

/// The app's Dock badge (unread count).
struct UnreadBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(Color(red: 0.93, green: 0.23, blue: 0.2)))
    }
}

/// Small clickable chip used for scenes and launcher apps.
struct Chip<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) { label }
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(hovering ? 0.16 : 0.05)))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
    }
}

/// This month's lemon.io interview earnings: totals, anything not logged yet, and what is coming up.
struct LemonPanel: View {
    @ObservedObject var store: Store

    static func money(_ amount: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = amount.rounded() == amount ? 0 : 2
        formatter.maximumFractionDigits = 2
        formatter.locale = Locale(identifier: "en_US")
        return "$" + (formatter.string(from: NSNumber(value: amount)) ?? String(amount))
    }

    static func hours(_ value: Double) -> String {
        (value.rounded() == value ? String(Int(value)) : String(format: "%g", value)) + "h"
    }

    private var note: String {
        if store.lemonLoading { return "updating…" }
        guard let updated = store.lemonUpdated else { return "" }
        let minutes = Int(Date().timeIntervalSince(updated) / 60)
        if minutes < 1 { return "updated just now" }
        return minutes < 60 ? "updated \(minutes)m ago" : "updated \(minutes / 60)h ago"
    }

    var body: some View {
        if store.config.lemon != false, let lemon = store.lemon {
            let pending = lemon.notLoggedYet?.items ?? []
            Panel(title: "Lemon · \(lemon.monthTitle)", note: note) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        LemonStat(label: "Made", amount: lemon.logged.amount, hours: lemon.logged.hours)
                        if let waiting = lemon.notLoggedYet, waiting.amount > 0 {
                            LemonStat(label: "Not logged", amount: waiting.amount, hours: waiting.hours, warning: true)
                        }
                        LemonStat(label: "Upcoming", amount: lemon.upcoming.amount, hours: lemon.upcoming.hours)
                        LemonStat(label: "Total", amount: lemon.total, hours: lemon.totalHours, accent: true)
                    }
                    if !pending.isEmpty {
                        LemonList(title: "Done, not logged yet", items: pending, warning: true)
                    }
                    if !lemon.upcoming.items.isEmpty {
                        LemonList(title: "Upcoming", items: lemon.upcoming.items) { store.openMeet($0) }
                    }
                    if let problem = store.lemonProblem {
                        Text(problem).font(.system(size: 11)).foregroundStyle(Theme.error).lineLimit(2)
                    }
                }
                .contentShape(Rectangle())
                .contextMenu {
                    Button(store.lemonLoading ? "Refreshing…" : "Refresh") { store.refreshLemon(force: true) }
                        .disabled(store.lemonLoading)
                }
                .help("Right-click to refresh")
            }
        }
    }
}

struct LemonStat: View {
    let label: String
    let amount: Double
    let hours: Double
    var accent = false
    var warning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold))
                .kerning(0.8)
                .foregroundStyle(warning ? Theme.error : Theme.faint)
            Text(LemonPanel.money(amount))
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(accent ? Theme.accent : (warning ? Theme.error : .white))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(LemonPanel.hours(hours)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.dim)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.05)))
    }
}

struct LemonList: View {
    let title: String
    let items: [LemonSummary.Item]
    var warning = false
    /// Called when a row with a Meet link is clicked. Rows are not clickable without it.
    var open: ((LemonSummary.Item) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(warning ? Theme.error : Theme.dim)
                .padding(.horizontal, 4)
            ForEach(items) { item in
                LemonRow(item: item, open: item.meet == nil ? nil : open)
            }
        }
    }
}

struct LemonRow: View {
    let item: LemonSummary.Item
    let open: ((LemonSummary.Item) -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Text(item.when)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.dim)
                .frame(width: 112, alignment: .leading)
            Text(item.title).font(.system(size: 12)).lineLimit(1)
            if open != nil {
                Image(systemName: "video.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(hovering ? Theme.accent : Theme.faint)
            }
            Spacer(minLength: 4)
            Text(LemonPanel.hours(item.hours)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.faint)
            Text(LemonPanel.money(item.amount))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 20)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(hovering && open != nil ? 0.12 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { open?(item) }
        .help(open == nil ? "" : "Open Google Meet")
    }
}

/// Unread mail from Spark: totals per category and the latest messages. Click to go to Spark.
struct MailPanel: View {
    @ObservedObject var store: Store
    @State private var hovering = false

    var body: some View {
        if let mail = store.mail {
            let breakdown = SparkMail.categories.keys.sorted().compactMap { category -> String? in
                guard let count = mail.byCategory[category], count > 0 else { return nil }
                return "\(count) \(SparkMail.categories[category] ?? "other")"
            }.joined(separator: " · ")
            Panel(title: mail.total == 0 ? "Mail" : "Mail · \(mail.total) unread", note: breakdown) {
                if mail.items.isEmpty {
                    Text("Inbox zero").font(.system(size: 12)).foregroundStyle(Theme.faint)
                } else {
                    VStack(spacing: 3) {
                        ForEach(mail.items) { item in
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(item.category == 1 ? Theme.accent : Color.white.opacity(0.25))
                                    .frame(width: 6, height: 6)
                                Text(item.sender)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                    .frame(width: 118, alignment: .leading)
                                Text(item.subject.isEmpty ? "(no subject)" : item.subject)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(item.age)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Theme.faint)
                            }
                            .frame(minHeight: 20)
                        }
                    }
                    .padding(.horizontal, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(hovering ? 0.06 : 0)))
                    .contentShape(Rectangle())
                    .onHover { hovering = $0 }
                    .onTapGesture { store.openMail() }
                    .help("Open Spark")
                }
            }
        }
    }
}

struct ScenesPanel: View {
    @ObservedObject var store: Store
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        Panel(title: "Scenes", note: "saved window arrangements") {
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Catalog.sceneCommands) { command in
                    CommandButton(command: command, active: store.flash == command.id) { store.perform(command) }
                }
                ForEach(store.scenes) { scene in
                    Chip(action: { store.restore(scene) }) {
                        Image(systemName: "rectangle.3.group").font(.system(size: 10)).foregroundStyle(Theme.dim)
                        Text(scene.name).font(.system(size: 12)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(scene.entries.count)").font(.system(size: 10)).foregroundStyle(Theme.faint)
                    }
                    .contextMenu {
                        Button("Restore") { store.restore(scene) }
                        Button("Overwrite with current layout") { store.saveScene(named: scene.name) }
                        Button("Delete") { store.deleteScene(scene) }
                    }
                }
            }
        }
    }
}

struct AppsPanel: View {
    @ObservedObject var store: Store
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        let apps = store.config.apps ?? []
        Panel(title: "Apps", note: "␣ then key · focus or launch") {
            if apps.isEmpty {
                Text("Add apps to ~/.config/aerospace-companion/config.json")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.faint)
            } else {
                LazyVGrid(columns: columns, spacing: 5) {
                    ForEach(apps) { app in
                        Chip(action: { store.launch(app) }) {
                            Text(app.name).font(.system(size: 12)).lineLimit(1)
                            Spacer(minLength: 0)
                            KeyCap(label: "␣ " + app.key.uppercased())
                        }
                    }
                }
            }
        }
    }
}

struct DirectionPanel: View {
    @ObservedObject var store: Store
    private let arrows = ["left": "←", "down": "↓", "up": "↑", "right": "→"]

    var body: some View {
        Panel(title: "Direction", note: "arrows or H J K L") {
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 5) {
                ForEach(Catalog.directionRows) { row in
                    GridRow {
                        Text(row.title)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .fixedSize()
                        Text(row.mods.label.isEmpty ? "plain" : row.mods.label)
                            .font(.system(size: row.mods.label.isEmpty ? 10 : 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(row.mods.label.isEmpty ? Theme.faint : Theme.accent)
                            .fixedSize()
                            .gridColumnAlignment(.trailing)
                        ForEach(Catalog.directions, id: \.self) { direction in
                            PadButton(
                                label: arrows[direction] ?? direction,
                                active: store.flash == row.commandId(direction)
                            ) { store.perform(row, direction) }
                        }
                    }
                }
            }
        }
    }
}

struct GroupPanel: View {
    @ObservedObject var store: Store
    let group: CommandGroup
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        Panel(title: group.title) {
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(group.commands) { command in
                    CommandButton(command: command, active: store.flash == command.id) {
                        store.perform(command)
                    }
                }
            }
        }
    }
}

struct Panel<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .kerning(1.2)
                    .foregroundStyle(Theme.dim)
                Spacer()
                if let note { Text(note).font(.system(size: 10)).foregroundStyle(Theme.faint) }
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
        // Swallow clicks in the gaps between buttons so a near miss does not close the overlay.
        .contentShape(Rectangle())
        .onTapGesture {}
    }
}

struct PadButton: View {
    let label: String
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Text(label)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(active ? Color.black : .white)
            .frame(maxWidth: .infinity, minHeight: 24)
            .background(RoundedRectangle(cornerRadius: 5)
                .fill(active ? Theme.accent : Color.white.opacity(hovering ? 0.2 : 0.08)))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
    }
}

struct CommandButton: View {
    let command: Command
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(command.title)
                .font(.system(size: 12))
                .foregroundStyle(active ? Color.black : .white)
                .lineLimit(1)
            Spacer(minLength: 2)
            if let key = command.key { KeyCap(label: key.label) }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(minHeight: 26)
        .background(RoundedRectangle(cornerRadius: 5)
            .fill(active ? Theme.accent : Color.white.opacity(hovering ? 0.16 : 0.05)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
    }
}

// MARK: Footer

struct FooterView: View {
    @ObservedObject var store: Store

    var body: some View {
        HStack(spacing: 10) {
            if let desk = store.switchingDesk {
                Label("Switching to \(desk)…", systemImage: "rectangle.3.group")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.dim)
            } else if let status = store.status {
                Image(systemName: status.error == nil ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(status.error == nil ? Theme.accent : Theme.error)
                Text(status.command).font(.system(size: 12, design: .monospaced))
                if let error = status.error {
                    Text(error).font(.system(size: 12)).foregroundStyle(Theme.error).lineLimit(1)
                }
            }
            Spacer()
            if store.snap.session != nil && !store.browserMode && store.switchingDesk == nil {
                Hint(key: "1–9", text: "pinned")
                Hint(key: "⌘click", text: "select")
                if store.status == nil {
                    Hint(key: "⌥click", text: "send window to workspace")
                    Hint(key: "drag", text: "window onto workspace")
                }
                let canMove = store.status == nil && WindowDeskMove.available(in: store.snap)
                Hint(key: "right-click", text: canMove ? "move to desk" : "more")
            }
            Hint(key: "esc", text: "close")
        }
        .frame(height: 22)
    }
}

struct Hint: View {
    let key: String
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            KeyCap(label: key)
            Text(text).font(.system(size: 11)).foregroundStyle(Theme.dim)
        }
    }
}
