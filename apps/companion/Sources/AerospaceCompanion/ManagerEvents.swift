import AirframeProtocol
import Foundation

struct ManagerEvent: Decodable {
    let _event: String
    let instance: UUID?
    let revision: UInt64?
    let windowId: UInt64?

    func belongs(to session: ManagerSession) -> Bool {
        guard session.instance == instance else { return false }
        if session.instance == nil { return _event == "focus-changed" }
        return _event == "state-changed" && revision != nil
    }
}

/// Keep recent focus across overlay opens. Old callbacks (including a disconnect after cancel)
/// cannot disturb a new subscription, even if its window IDs overlap with the old one.
@MainActor
final class ManagerEvents {
    var onEvent: ((ManagerSession, ManagerEvent) -> Void)?
    var retry: (() -> Void)?
    private var generation = 0
    typealias Subscribe = @Sendable (ManagerSession, [String], @escaping @Sendable (Data) -> Void) throws
        -> (@Sendable () -> Void)
    private let subscribe: Subscribe
    private var cancelStream: (@Sendable () -> Void)?
    private var session: ManagerSession?
    private var retryTask: Task<Void, Never>?
    private var backoff: UInt64 = 1

    init(subscribe: @escaping Subscribe = { session, events, receive in
        let stream = try session.subscribe(events, onEvent: receive)
        return { stream.cancel() }
    }) {
        self.subscribe = subscribe
    }

    var streaming: Bool { cancelStream != nil }

    func follow(_ next: ManagerSession?) {
        guard next != session || next == nil && retryTask == nil else { return }
        stop()
        guard let next else { reconnect(); return }
        session = next
        let token = generation
        let event = next.instance == nil ? "focus-changed" : "state-changed"
        DispatchQueue.global(qos: .utility).async { [weak self, subscribe] in
            let cancel = try? subscribe(next, [event]) { [weak self] data in
                let event = try? JSONDecoder().decode(ManagerEvent.self, from: data)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    guard let event, event.belongs(to: next) else { self.reconnect(); return }
                    self.backoff = 1
                    self.onEvent?(next, event)
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { cancel?(); return }
                guard let cancel else { self.reconnect(); return }
                self.cancelStream = cancel
            }
        }
    }

    private func reconnect() {
        stop()
        let delay = backoff
        backoff = min(15, delay * 2)
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.retryTask = nil
            self?.retry?()
        }
    }

    func stop() {
        generation += 1
        retryTask?.cancel()
        retryTask = nil
        cancelStream?()
        cancelStream = nil
        session = nil
    }
}
