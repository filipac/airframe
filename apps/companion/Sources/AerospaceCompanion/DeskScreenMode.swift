import AirframeProtocol
import SwiftUI

enum DeskScreenMode: String, CaseIterable {
    case tiling, scrolling, config

    var title: String {
        switch self {
        case .tiling: "Tiling"
        case .scrolling: "Scrolling"
        case .config: "Use configuration"
        }
    }

    var icon: String {
        switch self {
        case .tiling: "rectangle.split.2x2"
        case .scrolling: "rectangle.split.3x1"
        case .config: "arrow.counterclockwise"
        }
    }
}

struct ScrollingViewport: Equatable {
    let columns: Range<Int>
    let total: Int

    init?(_ workspace: DesktopSnapshot.Space) {
        guard workspace.screenMode == "scrolling", let start = workspace.scrollingFirst,
              let visible = workspace.scrollingVisibleCount, let total = workspace.scrollingColumnCount,
              start >= 0, visible > 0, visible <= total, start <= total - visible else { return nil }
        columns = start..<(start + visible)
        self.total = total
    }

    var label: String {
        let first = columns.lowerBound + 1
        return columns.count == 1 ? "Column \(first) of \(total)" : "Columns \(first)–\(columns.upperBound) of \(total)"
    }
}

enum ColumnAction: String, CaseIterable {
    case center
    case fullWidth = "full-width"
    case cycleWidth = "cycle-width"
    case resetWidth = "reset-width"
    case pinLeft = "pin-left"
    case pinRight = "pin-right"
    case unpin

    var title: String {
        switch self {
        case .pinLeft: "Pin left"
        case .pinRight: "Pin right"
        case .unpin: "Unpin column"
        case .center: "Center on focus"
        case .fullWidth: "Full width"
        case .cycleWidth: "Cycle width"
        case .resetWidth: "Automatic width"
        }
    }

    var icon: String {
        switch self {
        case .pinLeft: "sidebar.left"
        case .pinRight: "sidebar.right"
        case .unpin: "pin.slash"
        case .center: "align.horizontal.center"
        case .fullWidth: "arrow.left.and.right"
        case .cycleWidth: "rectangle.3.group"
        case .resetWidth: "arrow.counterclockwise"
        }
    }
}

/// Capacity is a workspace preference. The actual viewport can be smaller
/// (for example two columns on a workspace set to show three). A stack still
/// occupies a single column. Neither value can be inferred from window count.
struct ScrollingColumns: Equatable {
    static let choices = 1...5
    let capacity: Int?
    let viewport: ScrollingViewport?
    let focusedWindow: Int?
    let centered: Bool
    let fullWidth: Bool
    let allowsPins: Bool
    let pinSide: String?
    let pinFocused: Bool

    init?(_ workspace: AWorkspace, in snapshot: Snapshot) {
        guard workspace.screenMode == .scrolling, snapshot.capabilities.contains("scrolling-columns") else { return nil }
        if let count = workspace.scrollingCapacity, !Self.choices.contains(count) { return nil }
        capacity = workspace.scrollingCapacity
        viewport = workspace.viewport
        centered = workspace.scrollingCentered
        fullWidth = workspace.scrollingFullWidthFocused
        allowsPins = snapshot.capabilities.contains("column-pinning")
        pinSide = workspace.scrollingPinSide
        pinFocused = workspace.scrollingPinFocused
        if snapshot.capabilities.contains("column-actions"), !workspace.zoomed,
           let window = snapshot.focusedWindow, window.session == workspace.session,
           window.workspace == workspace.name, !window.fullscreen, !window.isFloating, !window.suppressedByZoom {
            focusedWindow = window.id
        } else {
            focusedWindow = nil
        }
    }

    func isSelected(_ action: ColumnAction) -> Bool {
        (action == .center && centered) || (action == .fullWidth && fullWidth) ||
        (pinFocused && ((action == .pinLeft && pinSide == "left") || (action == .pinRight && pinSide == "right")))
    }

    func allows(_ action: ColumnAction) -> Bool {
        switch action {
        case .pinLeft, .pinRight:
            return allowsPins && (capacity ?? 0) > 1 && ((viewport?.total ?? 0) > 1 || pinSide != nil)
        case .unpin: return allowsPins && pinSide != nil
        case .fullWidth: return !pinFocused
        default: return true
        }
    }

    static func label(_ count: Int) -> String {
        count == 1 ? "Up to 1 column" : "Up to \(count) columns"
    }

    var title: String { capacity.map(Self.label) ?? "Custom widths" }
    var details: String {
        (viewport.map { title + ". " + $0.label } ?? title) + (pinSide.map { ". One column pinned \($0)" } ?? "")
    }
}

/// A menu action is tied to the exact manager, desk and display mapping on
/// which the menu opened. A missing focused display never means “all”.
struct DeskScreenModeState: Equatable {
    enum Scope {
        case workspace, focusedDisplay, deskDefault

        func actionTitle(_ mode: DeskScreenMode) -> String {
            guard mode == .config else { return mode.title }
            switch self {
            case .workspace: return "Clear workspace override"
            case .focusedDisplay: return "Clear display override"
            case .deskDefault: return "Reset all overrides on this desk"
            }
        }
    }

    let picker: DeskPickerState
    let revision: UInt64
    let focusedDisplay: AMonitor?
    let workspace: String?
    let effectiveMode: DeskScreenMode?
    let columns: ScrollingColumns?
    private let displays: [AMonitor]

    init?(_ snapshot: Snapshot) {
        guard let picker = DeskPickerState(snapshot), let revision = picker.revision,
              snapshot.capabilities.isSuperset(of: ["desk-screen-mode", "expected-revision"]) else { return nil }
        self.picker = picker
        self.revision = revision
        displays = snapshot.monitors
        let focused = snapshot.workspaces.filter(\.focused)
        let current = focused.count == 1 ? focused.first : nil
        focusedDisplay = displays.first { monitor in
            monitor.id > 0 && monitor.id == snapshot.focusedMonitorId &&
                (current?.monitorId ?? monitor.id) == monitor.id
        }
        if let current, current.session == picker.session, !current.name.isEmpty {
            workspace = current.name
            effectiveMode = current.screenMode
            columns = ScrollingColumns(current, in: snapshot)
        } else {
            workspace = nil
            effectiveMode = nil
            columns = nil
        }
    }

    var title: String {
        guard let workspace, let effectiveMode else { return "Screen mode" }
        // Keep room for the horizontally scrolling desk list. The menu target
        // and the command always use the full workspace name.
        let short = workspace.count > 14 ? String(workspace.prefix(13)) + "…" : workspace
        return "\(short) · \(effectiveMode.title)"
    }

    func target(_ scope: Scope) -> String? {
        switch scope {
        case .workspace: workspace.map { "This workspace · \($0) on \(picker.desks.active)" }
        case .focusedDisplay: focusedDisplay.map { "Focused display · \($0.name)" }
        case .deskDefault: "Desk default · \(picker.desks.active)"
        }
    }

    func columnCommand(_ action: ColumnAction) -> [String]? {
        guard !picker.desks.suspended, let columns, columns.allows(action), let id = columns.focusedWindow else { return nil }
        return ["column", action.rawValue, "--window-id", String(id)]
    }

    func command(_ mode: DeskScreenMode, scope: Scope, columns count: Int? = nil) -> [String]? {
        guard !picker.desks.suspended else { return nil }
        let args = ["desk", "mode", mode.rawValue]
        if let count {
            guard mode == .scrolling, scope == .workspace, let workspace, columns != nil,
                  ScrollingColumns.choices.contains(count) else { return nil }
            return args + ["--workspace", workspace, "--columns", String(count)]
        }
        switch scope {
        case .workspace: return workspace.map { args + ["--workspace", $0] }
        case .focusedDisplay: return focusedDisplay.map { args + ["--monitor", String($0.id)] }
        case .deskDefault: return args
        }
    }
}

struct DeskScreenModeMenu: View {
    @ObservedObject var store: Store
    let state: DeskScreenModeState

    var body: some View {
        // During a slide, reflect the destination without giving its preview
        // authority to create requests.
        let shown = store.switchingDesk == nil ? state : DeskScreenModeState(store.displayedSnapshot)
        let title = shown?.title ?? "Screen mode"
        let active = shown?.effectiveMode
        HStack(spacing: 6) {
            Menu {
                choices(.workspace)
                choices(.focusedDisplay)
                choices(.deskDefault)
            } label: {
                Label(title, systemImage: active?.icon ?? "rectangle.3.group")
            }
            .deskMenuStyle(accent: active == .scrolling)
            .help("Workspace overrides take priority. A desk default replaces display overrides. Resetting the desk restores its configuration.")
            .accessibilityLabel("Screen mode")
            .accessibilityValue(shown?.workspace.map { $0 + " · " + (active?.title ?? "Screen mode") } ?? title)
            if let shown, let columns = shown.columns, let workspace = shown.workspace {
                columnMenu(columns, target: "\(workspace) on \(shown.picker.desks.active)")
            }
        }
        .disabled(state.picker.desks.suspended || store.busyDesk != nil || store.awaitingSnapshot)
    }

    private func columnMenu(_ columns: ScrollingColumns, target: String) -> some View {
        Menu {
            Section("Maximum columns · \(target)") {
                ForEach(ScrollingColumns.choices, id: \.self) { count in
                    let selected = columns.capacity == count
                    Button {
                        store.setScreenMode(.scrolling, scope: .workspace, columns: count, from: state)
                    } label: {
                        if selected {
                            Label(ScrollingColumns.label(count), systemImage: "checkmark")
                        } else {
                            Text(ScrollingColumns.label(count))
                        }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            if columns.focusedWindow != nil {
                Section("Focused column") {
                    ForEach(ColumnAction.allCases.filter(columns.allows), id: \.self) { action in
                        Button {
                            store.changeColumn(action, from: state)
                        } label: {
                            Label(action.title, systemImage: columns.isSelected(action) ? "checkmark" : action.icon)
                        }
                        .accessibilityAddTraits(columns.isSelected(action) ? .isSelected : [])
                    }
                }
            }
        } label: {
            Text(columns.title)
        }
        .deskMenuStyle(accent: false)
        .help("\(columns.details). Choose a maximum and reset manual widths for \(target). A stack counts as one column.")
        .accessibilityLabel("Visible columns for \(target)")
        .accessibilityValue(columns.details)
        .accessibilityHint("Choose a limit from one to five. Fewer columns share the display. A stack counts once.")
    }

    @ViewBuilder private func choices(_ scope: DeskScreenModeState.Scope) -> some View {
        if let target = state.target(scope) {
            Section(target) {
                ForEach(DeskScreenMode.allCases, id: \.self) { mode in
                    Button {
                        store.setScreenMode(mode, scope: scope, from: state)
                    } label: {
                        // Only the effective workspace mode is known. A workspace
                        // override can differ from either of the parent defaults.
                        let current = scope == .workspace && mode == state.effectiveMode
                        Label(scope.actionTitle(mode), systemImage: current ? "checkmark" : mode.icon)
                    }
                }
            }
        }
    }
}

private extension View {
    func deskMenuStyle(accent: Bool) -> some View {
        menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .menuOrder(.fixed)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(accent ? Theme.accent.opacity(0.13) : Theme.line))
            .overlay(Capsule().stroke(accent ? Theme.accent.opacity(0.34) : Theme.line))
    }
}

struct ScrollingViewportLabel: View {
    let viewport: ScrollingViewport?

    var body: some View {
        HStack(spacing: 5) {
            if let viewport, viewport.total <= 9 {
                HStack(spacing: 2) {
                    ForEach(0..<viewport.total, id: \.self) { column in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(viewport.columns.contains(column) ? Theme.accent : Color.white.opacity(0.2))
                            .frame(width: 4, height: 12)
                    }
                }
            } else {
                Image(systemName: DeskScreenMode.scrolling.icon)
            }
            Text(viewport?.label ?? "Scrolling").monospacedDigit()
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .foregroundStyle(Theme.accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(viewport.map { "Scrolling, " + $0.label } ?? "Scrolling")
    }
}
