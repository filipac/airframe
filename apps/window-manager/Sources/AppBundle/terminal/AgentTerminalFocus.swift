import Common
import Foundation

/// Airframe's managed focus stays on the window underneath the Quick Terminal.
/// An unmanaged application is a valid fallback only in its original context.
struct AgentTerminalFocus: Equatable, Sendable {
    let desk: String?
    let workspace: String
    let window: OpaqueWindowId?

    @MainActor static var current: Self {
        let focus = globalFocus
        return Self(desk: DeskActions.state?.active, workspace: focus.workspace.name, window: focus.windowOrNil?.windowId)
    }

    enum Destination { case keep, window, application }

    func destination(
        terminal: pid_t, frontmost: pid_t?, underlying: pid_t?, external: pid_t?, previous: Self?,
    ) -> Destination {
        // A click or a switcher selection made while the terminal was visible
        // already put a real application in front. Never undo that selection.
        if let frontmost, frontmost != terminal { return .keep }
        if self == previous, let external, external != terminal, external != underlying { return .application }
        if window != nil, let underlying, underlying != terminal { return .window }
        return .keep
    }
}
