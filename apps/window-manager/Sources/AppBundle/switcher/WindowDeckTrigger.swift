import AppKit

extension WindowDeckConfig.Trigger {
    var modifiers: NSEvent.ModifierFlags {
        self == .option ? .option : [.option, .command]
    }

    /// Ignore Caps Lock and device-specific bits when matching a hold.
    func matches(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.option, .command, .shift, .control, .function, .help]) == modifiers
    }

    func includes(_ keyCode: UInt16) -> Bool {
        switch keyCode {
            case 58, 61: true // Left and right Option
            case 55, 54: self == .optionCommand // Left and right Command
            default: false
        }
    }
}

/// A two-key gesture may start with either modifier. Its delay starts when both are
/// down. A shortcut cancels the gesture until all required modifiers are released.
struct WindowDeckTrigger {
    enum Phase: Equatable {
        case idle, partial, waiting(UInt64), visible(navigated: Bool), suppressed
    }

    enum Effect: Equatable {
        case none, arm(UInt64), cancelDelay, show, dismiss, choose, toggleScope, move(WindowDeckKey)
    }

    let mode: WindowDeckConfig.Trigger
    private(set) var phase: Phase = .idle
    private var sequence: UInt64 = 0

    init(mode: WindowDeckConfig.Trigger = .option) {
        self.mode = mode
    }

    var isVisible: Bool {
        if case .visible = phase { return true }
        return false
    }

    var isWaiting: Bool {
        if case .waiting = phase { return true }
        return false
    }

    mutating func flagsChanged(_ flags: NSEvent.ModifierFlags, keyCode: UInt16, mouseButtons: Int) -> Effect {
        let held = flags.intersection(mode.modifiers)
        let isTriggerKey = mode.includes(keyCode)
        if held != mode.modifiers {
            if phase == .idle, !held.isEmpty, isTriggerKey, mouseButtons == 0,
               mode.matches(flags.union(mode.modifiers)) {
                phase = .partial
                return .none
            }
            // Releasing either modifier ends a visible gesture. A second release is inert.
            defer { phase = held.isEmpty ? .idle : .suppressed }
            switch phase {
                case .waiting: return .cancelDelay
                case .visible(let navigated):
                    let cleanRelease = mode.matches(flags.union(mode.modifiers).subtracting(.shift))
                    return navigated && isTriggerKey && mouseButtons == 0 && cleanRelease ? .choose : .dismiss
                case .idle, .partial, .suppressed: return .none
            }
        }
        // Shift-Tab is useful only after the deck appears.
        if isVisible, (keyCode == 56 || keyCode == 60), mode.matches(flags.subtracting(.shift)) {
            return .none
        }
        guard phase == .idle || phase == .partial, isTriggerKey, mode.matches(flags), mouseButtons == 0 else {
            return interrupt()
        }
        sequence &+= 1
        phase = .waiting(sequence)
        return .arm(sequence)
    }

    mutating func timeout(_ token: UInt64, stillAlone: Bool) -> Effect {
        guard phase == .waiting(token) else { return .none }
        guard stillAlone else { return interrupt() }
        phase = .visible(navigated: false)
        return .show
    }

    mutating func navigated(_ value: Bool) {
        if isVisible { phase = .visible(navigated: value) }
    }

    /// A registered Carbon shortcut can arrive before AppKit's contact monitor. Return
    /// false to keep the original binding active whenever the chooser hasn't appeared.
    mutating func keyDown(keyCode: UInt32, modifiers: NSEvent.ModifierFlags,
                          allowSelection: Bool = true) -> (handled: Bool, effect: Effect) {
        guard isVisible else { return (false, isWaiting || phase == .partial ? interrupt() : .none) }
        guard let key = WindowDeckKey(keyCode: keyCode, modifiers: modifiers, mode: mode) else {
            return (false, interrupt())
        }
        if !allowSelection, key != .escape { return (true, .none) }
        switch key {
            case .escape: return (true, interrupt())
            case .confirm: return (true, confirm())
            case .toggleScope:
                navigated(false)
                return (true, .toggleScope)
            default: return (true, .move(key))
        }
    }

    mutating func confirm() -> Effect {
        guard isVisible else { return .none }
        phase = .suppressed
        return .choose
    }

    mutating func interrupt() -> Effect {
        defer { phase = .suppressed }
        switch phase {
            case .waiting: return .cancelDelay
            case .visible: return .dismiss
            case .idle, .partial, .suppressed: return .none
        }
    }
}

/// Translate only navigation keys while the palette is visible. No text is extracted.
enum WindowDeckKey: Equatable {
    case next, previous, left, right, up, down, confirm, escape, toggleScope

    init?(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, mode: WindowDeckConfig.Trigger = .option) {
        // AppKit sets the function and numeric-pad bits on ordinary arrow keys.
        guard modifiers.intersection([.option, .command, .control]) == mode.modifiers else { return nil }
        if mode == .optionCommand, modifiers.contains(.shift), keyCode != 48 { return nil }
        switch keyCode {
            case 0: self = .toggleScope // A, only after the deck appears
            case 48: self = modifiers.contains(.shift) ? .previous : .next
            case 123: self = .left
            case 124: self = .right
            case 125: self = .down
            case 126: self = .up
            case 36, 76: self = .confirm
            case 53: self = .escape
            default: return nil
        }
    }
}

/// A row-major grid. Vertical movement wraps within the current column, including
/// the last short row. Left, right and Tab also work in a single-column sidebar.
struct WindowDeckSelection {
    private var choice: WindowDeckEntry?
    var id: String? { choice?.id }

    /// Return true when the old choice disappeared so releasing a modifier won't choose a substitute.
    mutating func reconcile(_ entries: [WindowDeckEntry]) -> Bool {
        if let choice, entries.contains(where: { choice.representsSameTarget(as: $0) }) { return false }
        let removed = choice != nil
        choice = entries.first(where: \.isFocused) ?? entries.first
        return removed
    }

    mutating func select(_ newID: String, in entries: [WindowDeckEntry]) -> Bool {
        guard id != newID, let entry = entries.first(where: { $0.id == newID }) else { return false }
        choice = entry
        return true
    }

    mutating func move(_ key: WindowDeckKey, in entries: [WindowDeckEntry], columns: Int) -> Bool {
        guard !entries.isEmpty else { return false }
        let index = entries.firstIndex { $0.id == id } ?? 0
        let width = min(entries.count, max(1, columns))
        let column = index % width
        let count = entries.count
        let next: Int
        switch key {
            case .next, .right: next = (index + 1) % count
            case .previous, .left: next = (index + count - 1) % count
            case .up: next = index >= width ? index - width : column + (count - column - 1) / width * width
            case .down: next = index + width < count ? index + width : column
            case .escape, .confirm, .toggleScope: return false
        }
        return select(entries[next].id, in: entries)
    }
}

struct WindowDeckPointer {
    var anchor: CGPoint = .zero

    /// A newly drawn row under the pointer isn't a choice. Ignore sub-pixel jitter and
    /// callbacks from other panels, including ones triggered by keyboard-driven scrolling.
    mutating func moved(to location: CGPoint, in frame: CGRect) -> Bool {
        guard frame.contains(location), hypot(location.x - anchor.x, location.y - anchor.y) >= 3 else { return false }
        anchor = location
        return true
    }
}
