import AppKit
import Common

public final class TrayMenuModel: ObservableObject {
    @MainActor public static let shared = TrayMenuModel()

    private init() {}

    @Published var trayText: String = ""
    @Published var waitingAgents: Int = 0
    @Published var trayItems: [TrayItem] = []
    @Published var isEnabled: Bool = true
    @Published var workspaces: [WorkspaceViewModel] = []
    @Published var overview: GroupOverview?
    @Published var inspector: InspectorLayout?
    @Published var desks: DeskMenuState?
    @Published var experimentalUISettings = ExperimentalUISettings()
    @Published var lastReloadConfigContainedWarnings = false
    @Published var axPermissionStatus: AxPermissionStatus = .waitingWithPrompt
}

enum AxPermissionStatus: Equatable {
    case granted
    case waiting
    case waitingWithPrompt
}

@MainActor func updateTrayText() {
    let model = TrayMenuModel.shared
    AgentTerminal.shared.updateWaitingCount()
    let focus = globalFocus
    let overview = GroupOverview(focus.workspace)
    let desks = DeskActions.state
    let workspaces = Workspace.all.map { workspace in
        let windows = workspace.allInhabitedLeafWindowsRecursive
        let apps = Set(windows.compactMap(\.app.name).filter { !$0.isEmpty })
        let suffix = switch true {
            case !apps.isEmpty: " · " + apps.sorted().joinTruncating(separator: ", ", length: 34)
            case workspace.isVisible: " · " + workspace.workspaceMonitorInfo.name
            default: ""
        }
        return WorkspaceViewModel(
            name: workspace.name,
            suffix: suffix,
            isFocused: focus.workspace == workspace,
            isEffectivelyEmpty: windows.isEmpty,
            isVisible: workspace.isVisible,
            hasFullscreenWindows: windows.contains { $0.isFullscreen },
        )
    }

    let monitors = globalSortedMonitorInfos
    var items = monitors.map { monitor in
        let visible = monitor.visibleWorkspace
        return TrayItem(
            type: .workspace,
            name: visible.name,
            isActive: visible == focus.workspace,
            hasFullscreenWindows: workspaces.first { $0.name == visible.name }?.hasFullscreenWindows ?? false,
        )
    }
    let mode = activeMode?.takeIf { $0 != mainModeId }?.first.map { $0.uppercased() }
    let text = (mode.map { "(\($0)) " } ?? "") + items.map { item in
        let prefix = item.isActive && monitors.count > 1 ? "*" : ""
        let name = item.hasFullscreenWindows ? "[\(item.name)]" : item.name
        return prefix + name + (item.isActive ? overview.traySuffix : "")
    }.joined(separator: " │ ")
    if let mode {
        items.insert(TrayItem(type: .mode, name: mode, isActive: true, hasFullscreenWindows: false), at: 0)
    }

    // AX delivers many redundant notifications. Avoid repeatedly rasterizing identical menu labels.
    if model.overview != overview { model.overview = overview }
    if let current = model.inspector {
        let next = InspectorLayout(focus.workspace)
        if current != next { model.inspector = next }
    }
    if model.desks != desks { model.desks = desks }
    if model.workspaces != workspaces { model.workspaces = workspaces }
    if model.trayItems != items { model.trayItems = items }
    if model.trayText != text { model.trayText = text }
}

struct WorkspaceViewModel: Hashable {
    let name: String
    let suffix: String
    let isFocused: Bool
    let isEffectivelyEmpty: Bool
    let isVisible: Bool
    let hasFullscreenWindows: Bool
}

enum TrayItemType: String, Hashable {
    case mode
    case workspace
}

private let validLetters = "A" ... "Z"

struct TrayItem: Hashable, Identifiable {
    let type: TrayItemType
    let name: String
    let isActive: Bool
    let hasFullscreenWindows: Bool
    var systemImageName: String? {
        // System image type is only valid for numbers 0 to 50 and single capital char workspace name
        switch Int(name) {
            case let number?: if !(0 ... 50).contains(number) { return nil }
            case nil where name.count == 1: if !validLetters.contains(name) { return nil }
            default: return nil
        }
        let lowercasedName = name.lowercased()
        return switch type {
            case .mode: "\(lowercasedName).circle"
            case .workspace where isActive: "\(lowercasedName).square.fill"
            case .workspace: "\(lowercasedName).square"
        }
    }
    var id: String {
        return type.rawValue + name
    }
}
