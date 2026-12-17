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
        } else {
            workspace = nil
            effectiveMode = nil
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

    func command(_ mode: DeskScreenMode, scope: Scope) -> [String]? {
        guard !picker.desks.suspended else { return nil }
        let args = ["desk", "mode", mode.rawValue]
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
        Menu {
            choices(.workspace)
            choices(.focusedDisplay)
            choices(.deskDefault)
        } label: {
            Label(title, systemImage: active?.icon ?? "rectangle.3.group")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .menuOrder(.fixed)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule().fill(active == .scrolling ? Theme.accent.opacity(0.13) : Theme.line))
        .overlay(Capsule().stroke(active == .scrolling ? Theme.accent.opacity(0.34) : Theme.line))
        .disabled(state.picker.desks.suspended || store.busyDesk != nil || store.awaitingSnapshot)
        .help("Workspace overrides take priority. A desk default replaces display overrides. Resetting the desk restores its configuration.")
        .accessibilityLabel("Screen mode")
        .accessibilityValue(shown?.workspace.map { $0 + " · " + (active?.title ?? "Screen mode") } ?? title)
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
