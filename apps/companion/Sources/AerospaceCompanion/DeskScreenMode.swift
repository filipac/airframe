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
    case includePin = "focus-pinned include"
    case skipPin = "focus-pinned skip"
    case configuredPin = "focus-pinned config"
    case tabs, balance
    case stackLeft = "stack-left"
    case stackRight = "stack-right"
    case tabLeft = "tab-left"
    case tabRight = "tab-right"
    case popLeft = "pop-left"
    case popRight = "pop-right"
    case moveLeft = "move left"
    case moveRight = "move right"
    case moveFirst = "move first"
    case moveLast = "move last"
    case first = "focus first"
    case last = "focus last"
    case center
    case fullWidth = "full-width"
    case cycleWidth = "cycle-width"
    case resetWidth = "reset-width"
    case pinLeft = "pin-left"
    case pinRight = "pin-right"
    case unpin
    case centerOnce = "center-once"
    case centerOverflow = "center-overflow"
    case fixedWidths = "fixed-widths"
    case wrapOptionScroll = "wrap-option-scroll"
    case icons
    case focusBorder = "focus-border"
    case dimInactive = "dim-inactive"
    case resetOptions = "reset-options"

    var title: String {
        switch self {
        case .includePin: "Include pinned column"
        case .skipPin: "Skip pinned column"
        case .configuredPin: "Use configuration"
        case .tabs: "Show as tabs"
        case .balance: "Equal heights"
        case .stackLeft: "Stack with left"
        case .stackRight: "Stack with right"
        case .tabLeft: "Tab with left"
        case .tabRight: "Tab with right"
        case .popLeft: "Pop out to left"
        case .popRight: "Pop out to right"
        case .moveLeft: "Move column left"
        case .moveRight: "Move column right"
        case .moveFirst: "Move column to start"
        case .moveLast: "Move column to end"
        case .first: "Focus first column"
        case .last: "Focus last column"
        case .pinLeft: "Pin left"
        case .pinRight: "Pin right"
        case .unpin: "Unpin column"
        case .center: "Center on focus"
        case .centerOnce: "Center once"
        case .centerOverflow: "Center on overflow"
        case .fixedWidths: "Keep widths when windows close"
        case .wrapOptionScroll: "Loop ⌥ scroll at ends"
        case .icons: "Show app icons in the bar"
        case .focusBorder: "Keep focus border visible"
        case .dimInactive: "Dim inactive windows"
        case .resetOptions: "Use configured preferences"
        case .fullWidth: "Full width"
        case .cycleWidth: "Cycle width"
        case .resetWidth: "Automatic width"
        }
    }

    func tiledTitle(tabbed: Bool) -> String {
        switch self {
        case .tabs where tabbed: "Restore split"
        case .moveLeft: "Move group left"
        case .moveRight: "Move group right"
        default: title
        }
    }

    var icon: String {
        switch self {
        case .includePin: "pin"
        case .skipPin: "pin.slash"
        case .configuredPin: "arrow.counterclockwise"
        case .tabs, .tabLeft, .tabRight: "rectangle.on.rectangle"
        case .balance: "equal"
        case .stackLeft, .stackRight: "rectangle.split.1x2"
        case .popLeft, .moveLeft: "arrow.left"
        case .popRight, .moveRight: "arrow.right"
        case .first, .moveFirst: "arrow.left.to.line"
        case .last, .moveLast: "arrow.right.to.line"
        case .pinLeft: "sidebar.left"
        case .pinRight: "sidebar.right"
        case .unpin: "pin.slash"
        case .center, .centerOnce: "align.horizontal.center"
        case .centerOverflow: "arrow.left.and.right.square"
        case .fixedWidths: "rectangle.split.3x1"
        case .wrapOptionScroll: "repeat"
        case .icons: "square.grid.2x2"
        case .focusBorder: "rectangle.dashed"
        case .dimInactive: "circle.lefthalf.filled"
        case .resetOptions: "arrow.counterclockwise"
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
    let controls: DesktopSnapshot.ColumnControls?
    let index: Int?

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
        controls = snapshot.capabilities.contains("column-tools") ? workspace.columnControls : nil
        index = workspace.scrollingIndex
        if snapshot.capabilities.contains("column-actions"), !workspace.zoomed,
           let window = snapshot.focusedWindow, window.session == workspace.session,
           window.workspace == workspace.name, !window.fullscreen, !window.isFloating, !window.suppressedByZoom {
            focusedWindow = window.id
        } else {
            focusedWindow = nil
        }
    }

    func isSelected(_ action: ColumnAction) -> Bool {
        (action == .tabs && controls?.tabbed == true) ||
        (action == .includePin && controls?.focusPinned == true) ||
        (action == .skipPin && controls?.focusPinned == false) ||
        (action == .configuredPin && controls?.followsConfig == true) ||
        (action == .center && (controls?.style.map { $0.center == "always" } ?? centered)) ||
        (action == .centerOverflow && controls?.style?.center == "overflow") ||
        (action == .icons && controls?.style?.icons == true) ||
        (action == .focusBorder && controls?.style?.focusBorder == true) ||
        (action == .dimInactive && (controls?.style?.dim ?? 0) > 0) ||
        (action == .fixedWidths && controls?.style?.fixedWidths == true) ||
        (action == .wrapOptionScroll && controls?.style?.wrapOptionScroll == true) ||
        (action == .fullWidth && fullWidth) ||
        (pinFocused && ((action == .pinLeft && pinSide == "left") || (action == .pinRight && pinSide == "right")))
    }

    func allows(_ action: ColumnAction) -> Bool {
        switch action {
        case .includePin, .skipPin, .configuredPin: return controls != nil
        case .centerOnce: return controls?.style != nil && !pinFocused
        case .wrapOptionScroll: return controls?.style?.wrapOptionScroll != nil
        case .centerOverflow, .fixedWidths, .icons, .focusBorder, .dimInactive, .resetOptions:
            return controls?.style != nil
        case .tabs: return (controls?.stackSize ?? 0) > 1
        case .balance: return controls?.canBalance == true
        case .popLeft, .popRight: return !pinFocused && (controls?.stackSize ?? 0) > 1
        case .moveLeft, .moveFirst, .tabLeft, .stackLeft:
            return controls != nil && !pinFocused && (index ?? 0) > 0
        case .moveRight, .moveLast, .tabRight, .stackRight:
            return controls != nil && !pinFocused && index != nil && (index ?? 0) < (viewport?.total ?? 0) - 1
        case .first, .last: return controls != nil && (viewport?.total ?? 0) > 1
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
    let tiledTabs: DesktopSnapshot.TiledTabs?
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
            if current.screenMode == .tiling, !current.zoomed, snapshot.capabilities.contains("tiled-tabs"),
               let tabs = current.tiledTabs, let focused = snapshot.focusedWindow,
               focused.session == current.session, focused.workspace == current.name,
               focused.id == Int(exactly: tabs.window), !focused.isFloating,
               !focused.suppressedByZoom, !focused.fullscreen {
                tiledTabs = tabs
            } else { tiledTabs = nil }
        } else {
            workspace = nil
            effectiveMode = nil
            columns = nil
            tiledTabs = nil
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
        guard !picker.desks.suspended else { return nil }
        if let tabs = tiledTabs {
            let allowed = switch action {
                case .tabs: tabs.canToggle
                case .tabLeft: tabs.canJoinLeft
                case .tabRight: tabs.canJoinRight
                case .moveLeft: tabs.tabbed && tabs.canMoveLeft == true
                case .moveRight: tabs.tabbed && tabs.canMoveRight == true
                case .popLeft, .popRight: tabs.tabbed
                default: false
            }
            guard allowed else { return nil }
            return ["column"] + action.rawValue.components(separatedBy: " ") + ["--window-id", String(tabs.window)]
        }
        guard let columns, columns.allows(action), let id = columns.focusedWindow else { return nil }
        return ["column"] + action.rawValue.components(separatedBy: " ") + ["--window-id", String(id)]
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
            } else if let shown, let tabs = shown.tiledTabs {
                Menu {
                    ForEach([ColumnAction.tabs, .moveLeft, .moveRight, .tabLeft, .tabRight, .popLeft, .popRight], id: \.self) { action in
                        if shown.columnCommand(action) != nil {
                            Button {
                                store.changeColumn(action, from: state)
                            } label: {
                                Label(action.tiledTitle(tabbed: tabs.tabbed),
                                      systemImage: action == .tabs && tabs.tabbed ? "rectangle.split.2x1" : action.icon)
                            }
                        }
                    }
                } label: {
                    Label("Tabs", systemImage: "rectangle.on.rectangle")
                }
                .deskMenuStyle(accent: tabs.tabbed)
                .help("Group windows as tabs or restore their original layout.")
            }
        }
        .disabled(state.picker.desks.suspended || store.busyDesk != nil || store.awaitingSnapshot)
    }

    @ViewBuilder private func actions(_ items: [ColumnAction], _ columns: ScrollingColumns) -> some View {
        ForEach(items.filter(columns.allows), id: \.self) { action in
            Button {
                store.changeColumn(action, from: state)
            } label: {
                Label(action.title, systemImage: columns.isSelected(action) ? "checkmark" : action.icon)
            }
            .accessibilityAddTraits(columns.isSelected(action) ? .isSelected : [])
        }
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
                    if columns.controls?.style != nil {
                        Menu("Centering") { actions([.centerOnce, .center, .centerOverflow], columns) }
                        actions([.fullWidth, .cycleWidth, .resetWidth, .tabs], columns)
                        Menu("Scrolling preferences") {
                            actions([.wrapOptionScroll, .fixedWidths, .icons, .focusBorder, .dimInactive], columns)
                            Divider()
                            actions([.resetOptions], columns)
                        }
                    } else {
                        actions([.center, .fullWidth, .cycleWidth, .resetWidth, .tabs], columns)
                    }
                    let arrange: [ColumnAction] = [.tabLeft, .tabRight, .stackLeft, .stackRight, .popLeft, .popRight, .balance]
                    if arrange.contains(where: columns.allows) {
                        Menu("Stacks and tabs") { actions(arrange, columns) }
                    }
                    if columns.allows(.first) {
                        Menu("Move and focus") {
                            actions([.moveLeft, .moveRight, .moveFirst, .moveLast, .first, .last], columns)
                        }
                    }
                }
                if columns.allowsPins {
                    Section("Pinning") {
                        actions([.pinLeft, .pinRight, .unpin], columns)
                        if let controls = columns.controls {
                            Menu("⌥H/L and wheel · \(controls.focusPinned ? "Include pin" : "Skip pin")") {
                                actions([.includePin, .skipPin], columns)
                                Divider()
                                actions([.configuredPin], columns)
                            }
                        }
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
