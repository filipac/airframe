import AppKit
import SwiftUI

/// The terminal lives in a separate process. Keep this panel outside its text
/// area and refuse keyboard focus, even when clicking a tab in another app.
@MainActor
final class AgentTerminalTabStrip {
    var onSelect: (Int) -> Void = { _ in }
    var onNew: () -> Void = {}
    var onRename: (Int) -> Void = { _ in }
    var onCopyID: (Int) -> Void = { _ in }
    var onClear: (Int) -> Void = { _ in }
    var onPin: (Int, AgentTerminalPin?) -> Void = { _, _ in }
    private var editor: AgentTerminalNameEditor?
    var onClose: () -> Void = {}
    var onRespond: (Bool) -> Void = { _ in }

    private var window: TabStripPanel?
    private var previous: TabStripContent?

    func show(above panel: CGRect, in visible: CGRect, titles: [String], selected: Int,
              pins: [Int: AgentTerminalPin] = [:], signals: [Int: AgentSignal] = [:], confirming: Bool = false) -> Bool {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let longest = titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let accessories: CGFloat = (pins.isEmpty ? 40 : 56) + (signals.isEmpty ? 0 : 25)
        let width = confirming ? 94 : min(200, max(94, ceil(longest) + accessories))
        guard titles.indices.contains(selected),
              let layout = AgentTerminalTabLayout(above: panel, in: visible, count: confirming ? 3 : titles.count,
                                                 tabWidth: width),
              let primaryHeight = NSScreen.screens.first?.frame.maxY else { hide(); return false }
        let frame = layout.appKitFrame(primaryHeight: primaryHeight)
        let content = TabStripContent(titles: titles, selected: selected, pins: pins, signals: signals,
                                      width: layout.frame.width, confirming: confirming)
        let strip = window ?? TabStripPanel()
        window = strip
        if strip.frame != frame { strip.setFrame(frame, display: false) }
        if previous != content {
            previous = content
            let root = TabStripView(content: content) { [weak self] action in
                guard let self, self.previous == content else { return }
                switch action {
                    case .select(let index): self.onSelect(index)
                    case .rename(let index): self.onRename(index)
                    case .pin(let index, let pin): self.onPin(index, pin)
                    case .clear(let index): self.onClear(index)
                    case .copyID(let index): self.onCopyID(index)
                    case .newTab: self.onNew()
                    case .close: self.onClose()
                    case .respond(let confirmed): self.onRespond(confirmed)
                }
            }
            if let host = strip.contentView as? TabStripHost { host.rootView = root }
            else { strip.contentView = TabStripHost(rootView: root) }
        }
        if !strip.isVisible { strip.orderFrontRegardless() }
        return strip.isVisible
    }

    static func isRenameClick(_ event: NSEvent?) -> Bool {
        // AppKit raises an exception if clickCount is read on a key event.
        guard let event, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.clickCount == 2
    }

    func rename(current: String?, placeholder: String, completion: @escaping (String?) -> Void) {
        guard let window, window.isVisible, editor == nil else { return }
        let editor = AgentTerminalNameEditor(anchor: window, current: current, placeholder: placeholder)
        self.editor = editor
        editor.begin { [weak self] name in
            self?.editor = nil
            completion(name)
        }
    }

    func hide() {
        editor?.dismiss()
        editor = nil
        window?.orderOut(nil)
        previous = nil
    }
}

private final class TabStripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isFloatingPanel = true
        level = .init(rawValue: NSWindow.Level.floating.rawValue + 1)
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setAccessibilityLabel("Agent terminal tabs")
    }
}

private final class TabStripHost: NSHostingView<TabStripView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct AgentTerminalTabLayout: Equatable, Sendable {
    static let height: CGFloat = 38
    static let gap: CGFloat = 6
    static let maxTabs = 9
    let frame: CGRect

    init?(above panel: CGRect, in visible: CGRect, count: Int, tabWidth: CGFloat = 94) {
        guard (1...Self.maxTabs).contains(count), !panel.isEmpty, !visible.isEmpty,
              visible.height >= Self.height, visible.intersects(panel) else { return nil }

        // Five points of padding at each end, a 28-point add button, a
        // divider and three points between each pair of controls.
        let controls = CGFloat(39 + (count + 1) * 3)
        let minimum = controls + 24 * CGFloat(count)
        let ideal = controls + CGFloat(count) * tabWidth
        let gap = Self.gap, height = Self.height
        guard visible.width >= minimum else { return nil }
        let width = min(ideal, visible.width)
        let x = min(max((panel.midX - width / 2).rounded(), visible.minX), visible.maxX - width)
        if panel.minY - visible.minY >= height + gap {
            frame = CGRect(x: x, y: panel.minY - height - gap, width: width, height: height)
        } else if visible.maxY - panel.maxY >= height + gap {
            frame = CGRect(x: x, y: panel.maxY + gap, width: width, height: height)
        } else {
            // A tall terminal can still leave room for a compact row at its
            // side. Never cover the shell if the user fills the entire screen.
            let left = panel.minX - visible.minX - gap
            let right = visible.maxX - panel.maxX - gap
            let side = min(ideal, max(left, right))
            guard side >= minimum else { return nil }
            let y = min(max(panel.minY, visible.minY), visible.maxY - height)
            frame = CGRect(x: right >= left ? panel.maxX + gap : panel.minX - gap - side,
                           y: y, width: side, height: height)
        }
    }

    func appKitFrame(primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}

private enum StripAction {
    case select(Int), rename(Int), pin(Int, AgentTerminalPin?), copyID(Int), clear(Int), newTab, close, respond(Bool)
}

private extension AgentSignal {
    var label: String {
        switch self {
            case .needsInput: "Needs input"
            case .done: "Done"
            case .failed: "Failed"
            case .clear: "Clear"
        }
    }

    var symbol: String {
        switch self {
            case .needsInput: "questionmark.circle.fill"
            case .done: "checkmark.circle.fill"
            case .failed: "exclamationmark.triangle.fill"
            case .clear: "circle"
        }
    }

    var color: Color {
        switch self {
            case .needsInput: .yellow
            case .done: .mint
            case .failed: .red
            case .clear: .secondary
        }
    }
}

private struct TabStripContent: Equatable {
    let titles: [String]
    let selected: Int
    let pins: [Int: AgentTerminalPin]
    let signals: [Int: AgentSignal]
    let width: CGFloat
    let confirming: Bool
}

private struct TabStripView: View {
    let content: TabStripContent
    let activate: (StripAction) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let surface = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let limit = content.titles.count == AgentTerminalTabLayout.maxTabs
        HStack(spacing: 3) {
            if content.confirming {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.leading, 7)
                Text("End \(content.titles[content.selected])?")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 2)
                Button("Cancel") { activate(.respond(false)) }
                    .keyboardShortcut(.cancelAction).help("Keep this shell (Esc)")
                Button("End Tab", role: .destructive) { activate(.respond(true)) }
                    .buttonStyle(.borderedProminent).tint(.red).help("End the shell and its running commands (Return)")
            } else {
                ForEach(content.titles.indices, id: \.self) { index in
                    tab(index)
                }
                Rectangle().fill(.primary.opacity(contrast == .increased ? 0.6 : 0.16)).frame(width: 1, height: 16)
                Button { activate(.newTab) } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(TabButtonStyle(selected: false))
                .disabled(limit)
                .opacity(limit ? 0.4 : 1)
                .help(limit ? "Nine shells open" : "New shell (⌘T)")
                .accessibilityLabel("New shell")
            }
        }
        .padding(5)
        .frame(width: content.width, height: AgentTerminalTabLayout.height)
        .background {
            if !opaque { surface.fill(.regularMaterial) }
            surface.fill(scheme == .dark ? Color(white: 0.12) : Color(white: 0.975))
                .opacity(opaque || contrast == .increased ? 1 : 0.72)
        }
        .overlay {
            surface.strokeBorder(.primary.opacity(contrast == .increased ? 0.7 : 0.16), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .clipShape(surface)
    }

    private func tab(_ index: Int) -> some View {
        let selected = index == content.selected
        let title = content.titles[index].isEmpty ? "Shell \(index + 1)" : content.titles[index]
        let pin = content.pins[index]
        let signal = content.signals[index]
        let scope = pin.map { "Pinned to \($0.label)" } ?? "Shared across desks"
        return Button {
            activate(AgentTerminalTabStrip.isRenameClick(NSApp.currentEvent) ? .rename(index) : .select(index))
        } label: {
            HStack(spacing: 5) {
                if let signal {
                    Image(systemName: signal.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black.opacity(0.78), signal.color)
                        .fixedSize()
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) {
                        if pin != nil || (!selected && signal == nil) {
                            Image(systemName: pin != nil ? "pin.fill" : "terminal")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(title)
                    }.fixedSize()
                    Text(title).truncationMode(.tail)
                }
            }
            .font(.system(size: 12, weight: selected ? .semibold : .medium, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 28)
            .padding(.trailing, selected ? 19 : 0)
        }
        .buttonStyle(TabButtonStyle(selected: selected))
        .overlay(alignment: .trailing) {
            if selected {
                Button { activate(.close) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(.white.opacity(0.16), in: Circle())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close \(title) (⌘W)")
                .accessibilityLabel("Close \(title)")
                .padding(.trailing, 5)
            }
        }
        .contextMenu {
            Button("Rename Tab…") { activate(.rename(index)) }
            Divider()
            TabPinMenu(pin: pin) { activate(.pin(index, $0)) }
            Divider()
            if let signal {
                Button("Clear “\(signal.label)”") { activate(.clear(index)) }
            }
            Button("Copy Session ID") { activate(.copyID(index)) }
            if selected {
                Divider()
                Button("Close Tab…", role: .destructive) { activate(.close) }
            }
        }
        .help([title, signal?.label, scope, "Double-click to rename"].compactMap { $0 }.joined(separator: " · "))
        .accessibilityLabel(title)
        .accessibilityValue([scope, signal?.label].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Resolve the workspace when the menu opens. A user can keep the terminal
/// visible while changing workspaces underneath it.
private struct TabPinMenu: View {
    let pin: AgentTerminalPin?
    let update: (AgentTerminalPin?) -> Void

    var body: some View {
        let context = AgentTerminalContext.current
        if let pin, !pin.matches(context) {
            Text("Pinned to \(pin.label)")
        }
        choice(.workspace(context))
        if let desk = context.desk { choice(.desk(desk)) }
        choice(nil)
    }

    private func choice(_ value: AgentTerminalPin?) -> some View {
        Button {
            update(value)
        } label: {
            Label(value.map { "Pin to \($0.label)" } ?? "Share across desks",
                  systemImage: pin == value ? "checkmark" : value == nil ? "globe" : "pin")
        }
    }
}

private struct TabButtonStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return configuration.label
            .foregroundStyle(selected ? .white : Color.primary)
            .background {
                if selected {
                    shape.fill(LinearGradient(colors: [Color(red: 0.36, green: 0.31, blue: 0.85),
                                                        Color(red: 0.28, green: 0.23, blue: 0.71)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    shape.fill(.primary.opacity(hovered ? 0.12 : 0.025))
                }
            }
            .overlay {
                if contrast == .increased { shape.strokeBorder(.primary.opacity(0.7)) }
            }
            .opacity(configuration.isPressed ? 0.72 : 1)
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}
