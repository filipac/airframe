import AppKit
import SwiftUI

/// The terminal lives in a separate process. Keep this panel outside its text
/// area and refuse keyboard focus, even when clicking a tab in another app.
@MainActor
final class AgentTerminalTabStrip {
    var onSelect: (Int) -> Void = { _ in }
    var onNew: () -> Void = {}

    private var window: TabStripPanel?
    private var previous: TabStripContent?

    func show(above panel: CGRect, in visible: CGRect, titles: [String], selected: Int) {
        guard titles.indices.contains(selected),
              let layout = AgentTerminalTabLayout(above: panel, in: visible, count: titles.count),
              let primaryHeight = NSScreen.screens.first?.frame.maxY else { hide(); return }
        let frame = layout.appKitFrame(primaryHeight: primaryHeight)
        let content = TabStripContent(titles: titles, selected: selected, width: layout.frame.width)
        let strip = window ?? TabStripPanel()
        window = strip
        if strip.frame != frame { strip.setFrame(frame, display: false) }
        if previous != content {
            previous = content
            let root = TabStripView(content: content) { [weak self] index in
                guard let self, self.previous == content else { return }
                if let index { self.onSelect(index) }
                else { self.onNew() }
            }
            if let host = strip.contentView as? TabStripHost { host.rootView = root }
            else { strip.contentView = TabStripHost(rootView: root) }
        }
        if !strip.isVisible { strip.orderFrontRegardless() }
    }

    func hide() {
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

    init?(above panel: CGRect, in visible: CGRect, count: Int) {
        guard (1...Self.maxTabs).contains(count), !panel.isEmpty, !visible.isEmpty,
              visible.height >= Self.height, visible.intersects(panel) else { return nil }

        // Five points of padding at each end, a 28-point add button, a
        // divider and three points between each pair of controls.
        let controls = CGFloat(39 + (count + 1) * 3)
        let minimum = controls + 24 * CGFloat(count)
        let ideal = controls + CGFloat(count) * (count < 5 ? 94 : 80)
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

private struct TabStripContent: Equatable {
    let titles: [String]
    let selected: Int
    let width: CGFloat
}

private struct TabStripView: View {
    let content: TabStripContent
    let activate: (Int?) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let surface = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let limit = content.titles.count == AgentTerminalTabLayout.maxTabs
        HStack(spacing: 3) {
            ForEach(content.titles.indices, id: \.self) { index in
                tab(index)
            }
            Rectangle().fill(.primary.opacity(contrast == .increased ? 0.6 : 0.16)).frame(width: 1, height: 16)
            Button { activate(nil) } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(TabButtonStyle(selected: false))
            .disabled(limit)
            .opacity(limit ? 0.4 : 1)
            .help(limit ? "Nine shells open" : "New shell (⌘T)")
            .accessibilityLabel("New shell")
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
        return Button { activate(index) } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Image(systemName: "terminal").font(.system(size: 11, weight: .semibold))
                    Text(title)
                }.fixedSize()
                Text("Shell \(index + 1)").fixedSize()
                Text("\(index + 1)")
            }
            .font(.system(size: 12, weight: selected ? .semibold : .medium, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(TabButtonStyle(selected: selected))
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
