import AppKit
import Carbon
import Common

typealias AgentTerminalAction = AgentTerminalCmdArgs.Action

/// The order and selection are saved separately from the desktop layout.
/// Validate a PID against its launch date before using it, even after a crash.
struct AgentTerminalTabs {
    static let limit = 9
    private(set) var order: [AgentTerminalIdentity] = []
    private(set) var selected: AgentTerminalIdentity?

    private(set) var names: [AgentTerminalIdentity: String] = [:]
    var attention: AgentTerminalAttention
    var routing: AgentTerminalRouting

    init(order: [AgentTerminalIdentity] = [], selected: AgentTerminalIdentity? = nil,
         names: [AgentTerminalIdentity: String] = [:], routing: AgentTerminalRouting = .init(),
         attention: AgentTerminalAttention = .init()) {
        self.attention = attention
        self.routing = routing
        for owner in order where self.order.count < Self.limit && !self.order.contains(owner) {
            self.order.append(owner)
        }
        self.routing.prune(to: self.order)
        self.attention.reconcile(self.order)
        for (id, name) in names { rename(id, to: name) }
        self.selected = selected.flatMap { self.order.contains($0) ? $0 : nil } ?? self.order.first
    }

    var index: Int? { selected.flatMap { order.firstIndex(of: $0) } }

    var titles: [String] {
        order.enumerated().map { index, id in names[id] ?? "Shell \(index + 1)" }
    }

    mutating func rename(_ id: AgentTerminalIdentity, to raw: String) {
        guard order.contains(id) else { return }
        let name = String(raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
        names[id] = name.isEmpty ? nil : name
    }

    mutating func select(_ owner: AgentTerminalIdentity) {
        if !order.contains(owner) {
            guard order.count < Self.limit else { return }
            order.append(owner)
            attention.reconcile(order)
        }
        selected = owner
    }

    mutating func prune(in context: AgentTerminalContext? = nil, _ isAlive: (AgentTerminalIdentity) -> Bool) {
        let previous = order
        let oldIndex = index ?? 0
        order.removeAll { !isAlive($0) }
        names = names.filter { order.contains($0.key) }
        routing.prune(to: order)
        attention.reconcile(order)
        if index == nil {
            let neighbors = previous.dropFirst(oldIndex) + previous.prefix(oldIndex).reversed()
            selected = neighbors.first { id in
                order.contains(id) && (context.map { routing.allows(id, in: $0) } ?? true)
            } ?? order.first
        }
    }

    func target(_ action: AgentTerminalAction) -> AgentTerminalIdentity? {
        guard let index else { return nil }
        switch action {
            case .toggle, .rename: return selected
            case .newTab, .reloadConfig, .nextWaiting, .status: return nil
            case .next: return order[(index + 1) % order.count]
            case .prev: return order[(index + order.count - 1) % order.count]
            case .select(let position): return order.indices.contains(position) ? order[position] : nil
        }
    }

    /// Key codes only. No shell text, titles or command history are read.
    static func shortcut(keyCode: Int64, flags: CGEventFlags) -> AgentTerminalAction? {
        let modifiers = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        if modifiers == .maskCommand {
            if keyCode == kVK_ANSI_T { return .newTab }
            let numbers = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                           kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            if let index = numbers.firstIndex(of: Int(keyCode)) { return .select(index) }
        }
        if modifiers == [.maskCommand, .maskShift] {
            if keyCode == kVK_ANSI_R { return .rename }
            if keyCode == kVK_ANSI_LeftBracket { return .prev }
            if keyCode == kVK_ANSI_RightBracket { return .next }
        }
        if keyCode == kVK_Tab {
            if modifiers == .maskControl { return .next }
            if modifiers == [.maskControl, .maskShift] { return .prev }
        }
        return nil
    }
}

enum TerminalCloseKey: Equatable {
    case prompt, cancel, confirm

    init?(keyCode: Int64, flags: CGEventFlags, confirming: Bool) {
        let modifiers = flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift])
        if modifiers == .maskCommand, keyCode == kVK_ANSI_W { self = .prompt; return }
        guard modifiers.isEmpty, confirming else { return nil }
        switch Int(keyCode) {
            case kVK_Escape: self = .cancel
            case kVK_Return, kVK_ANSI_KeypadEnter: self = .confirm
            default: return nil
        }
    }
}

/// Listen only for shortcuts delivered to the visible, dedicated Ghostty
/// instance. Regular Ghostty sessions and every other app keep their keys.
@MainActor
final class AgentTerminalShortcuts {
    private var tap: CFMachPort?
    private var target: pid_t?

    func stop() {
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        target = nil
    }

    func start(for pid: pid_t) {
        if target == pid, let tap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
            return
        }
        stop()
        guard let port = unsafe CGEvent.tapCreateForPid(
            pid: pid, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, type, event, _ in
                if type == .tapDisabledByTimeout {
                    Task { @MainActor in AgentTerminal.shared.refreshShortcuts() }
                }
                guard type == .keyDown else { return unsafe Unmanaged.passUnretained(event) }
                let code = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags
                let repeating = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                let handled = MainActor.assumeIsolated {
                    let terminal = AgentTerminal.shared
                    if let key = TerminalCloseKey(keyCode: code, flags: flags, confirming: terminal.isConfirmingClose) {
                        if !repeating { terminal.closeKey(key) }
                        return true
                    }
                    guard let action = AgentTerminalTabs.shortcut(keyCode: code, flags: flags) else { return false }
                    if !repeating { terminal.request(action) }
                    return true
                }
                if handled { return nil }
                return unsafe Unmanaged.passUnretained(event)
            }, userInfo: nil
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        tap = port
        target = pid
    }
}
