import Foundation
import Observation

/// One review shared by every display for a single presentation. A confirmation
/// can only submit the exact processes shown to the user, once.
@MainActor @Observable
final class WindowDeckQuit {
    typealias Candidate = WindowlessApps.Candidate

    enum State: Equatable {
        case checking
        case ready([Candidate])
        case reviewing([Candidate])
        case sending
        case finished(Int)
        case closed
    }

    private(set) var state: State = .checking
    private let scan: @MainActor () async -> [Candidate]
    private let send: @MainActor ([Candidate]) async -> Int
    private let interact: @MainActor () -> Bool
    private let onCancel: @MainActor () -> Void
    @ObservationIgnored private var pendingScan: Task<Void, Never>?

    init(scan: @escaping @MainActor () async -> [Candidate],
         send: @escaping @MainActor ([Candidate]) async -> Int,
         interact: @escaping @MainActor () -> Bool,
         onCancel: @escaping @MainActor () -> Void = {}) {
        self.scan = scan
        self.send = send
        self.interact = interact
        self.onCancel = onCancel
    }

    var blocksSwitching: Bool {
        switch state {
            case .checking, .ready: false
            case .reviewing, .sending, .finished, .closed: true
        }
    }

    var count: Int? {
        switch state {
            case .ready(let apps), .reviewing(let apps): apps.count
            default: nil
        }
    }

    var canReview: Bool { !blocksSwitching && (count ?? 0) > 0 }

    var help: String {
        guard case .ready(let apps) = state else { return "Checking for apps without open windows…" }
        guard !apps.isEmpty else {
            return "No apps to quit. Airframe skips hidden apps, apps with minimized windows or windows on other desktops, and apps it can’t verify."
        }
        let names = apps.prefix(6).map(\.name).joined(separator: ", ")
        return "Review before quitting \(names)\(apps.count > 6 ? " and \(apps.count - 6) more" : "")."
    }

    @discardableResult
    func refresh() -> Task<Void, Never>? {
        guard !blocksSwitching else { return nil }
        pendingScan?.cancel()
        state = .checking
        let request = Task { [weak self, scan] in
            let apps = await scan()
            guard !Task.isCancelled, let self, self.state == .checking else { return }
            self.pendingScan = nil
            self.state = .ready(apps)
        }
        pendingScan = request
        return request
    }

    func hovered() { _ = interact() }

    func review() {
        guard case .ready(let apps) = state, !apps.isEmpty, interact() else { return }
        state = .reviewing(apps)
    }

    func cancel() {
        guard case .reviewing(let apps) = state, interact() else { return }
        state = .ready(apps)
        onCancel()
        refresh()
    }

    /// This path is deliberately only wired to an explicit button. The backend
    /// rechecks process identity and any new windows immediately before each quit.
    @discardableResult
    func confirm() -> Task<Void, Never>? {
        guard case .reviewing(let apps) = state, interact() else { return nil }
        state = .sending
        return Task { [weak self, send] in
            let count = await send(apps)
            guard let self, self.state == .sending else { return }
            self.state = .finished(count)
        }
    }

    func close() {
        pendingScan?.cancel()
        pendingScan = nil
        state = .closed
    }
}
