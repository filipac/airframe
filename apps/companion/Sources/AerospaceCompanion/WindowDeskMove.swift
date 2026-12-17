/// A menu item belongs to the window and desk that were visible when it opened.
/// Airframe resolves the same workspace on the destination desk in one transaction.
struct WindowDeskMove: Equatable {
    let destination: String
    let revision: UInt64
    private let source: String
    private let window: AWindow
    private let monitorId: Int

    var command: [String] { ["desk", "send", "--window-id", String(window.id), destination] }
    var label: String { "\(window.app) → \(destination) · Workspace \(window.workspace)" }

    private static func context(in snapshot: Snapshot) -> (DeskPickerState, UInt64)? {
        guard let picker = DeskPickerState(snapshot), let revision = picker.revision,
              snapshot.capabilities.isSuperset(of: ["desk-send-window", "expected-revision"]),
              !picker.desks.suspended, picker.desks.names.count > 1 else { return nil }
        return (picker, revision)
    }

    private static func workspace(for window: AWindow, in snapshot: Snapshot) -> AWorkspace? {
        guard window.id > 0, window.session == snapshot.session,
              ["h_tiles", "v_tiles", "h_accordion", "v_accordion", "floating"].contains(window.layout) else { return nil }
        return snapshot.workspaces.first { $0.name == window.workspace && $0.session == window.session }
    }

    static func available(in snapshot: Snapshot) -> Bool {
        context(in: snapshot) != nil && snapshot.windows.contains { workspace(for: $0, in: snapshot) != nil }
    }

    static func choices(for window: AWindow, in snapshot: Snapshot) -> [Self] {
        guard let (picker, revision) = context(in: snapshot), snapshot.windows.contains(window),
              let workspace = workspace(for: window, in: snapshot) else { return [] }
        return picker.desks.names.filter(picker.canSelect).map {
            Self(destination: $0, revision: revision, source: picker.desks.active,
                 window: window, monitorId: workspace.monitorId)
        }
    }

    func isCurrent(in snapshot: Snapshot) -> Bool {
        Self.choices(for: window, in: snapshot).contains(self)
    }
}
