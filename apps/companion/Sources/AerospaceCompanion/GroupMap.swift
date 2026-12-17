import AirframeProtocol
import SwiftUI

/// The manager's branch order and weights describe the unzoomed split. Give even a very
/// narrow branch enough room for a click target, redistributing only the space it needs.
enum GroupProjection {
    static func spans(_ weights: [Double], length: CGFloat, minimum: CGFloat, gap: CGFloat = 4) -> [CGFloat] {
        guard !weights.isEmpty else { return [] }
        var available = max(0, length - CGFloat(weights.count - 1) * gap)
        let lowerBound = min(minimum, available / CGFloat(weights.count))
        let weights = weights.map { $0.isFinite && $0 > 0 ? $0 : 1 }
        var total = weights.reduce(0, +)
        var spans = [CGFloat](repeating: 0, count: weights.count)
        for i in weights.indices.sorted(by: { weights[$0] < weights[$1] }) {
            let ideal = available * weights[i] / total
            spans[i] = min(available, max(lowerBound, ideal))
            available -= spans[i]
            total -= weights[i]
        }
        return spans
    }
}

struct WorkspaceGroupMap: View {
    @ObservedObject var store: Store
    let workspace: AWorkspace

    var body: some View {
        let snapshot = store.displayedSnapshot
        let vertical = workspace.rootLayout.hasPrefix("v_")
        let height: CGFloat = vertical ? CGFloat(workspace.groups.count) * 34 : 43
        VStack(spacing: 5) {
            GeometryReader { geo in
                let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
                let spans = GroupProjection.spans(workspace.groups.map(\.weight),
                                                  length: vertical ? height : geo.size.width,
                                                  minimum: vertical ? 24 : 36)
                layout {
                    ForEach(workspace.groups.indices, id: \.self) { index in
                        let group = workspace.groups[index]
                        let recent = snapshot.windows.first { $0.id == Int(exactly: group.recent) }
                        let active = index == workspace.activeGroup
                        let restore = active && workspace.zoomed
                        GroupFace(group: group, index: index, window: recent, active: active, expanded: restore) {
                            if let recent { store.withDesktop(snapshot) { store.zoom(window: recent, restore: restore) } }
                        }
                        .frame(width: vertical ? geo.size.width : spans[index],
                               height: vertical ? spans[index] : height)
                    }
                }
            }
            .frame(height: height)
            if workspace.focused {
                GeometryReader { geo in
                    HStack(spacing: 4) {
                        ForEach(store.groupCommands) { command in
                            let toggle = command.key?.name == "z"
                            let title = toggle && workspace.zoomed ? "Restore split" : command.title
                            Chip(action: {
                                store.withDesktop(snapshot) { store.perform(command) }
                            }) {
                                if command.key?.name == "[" { Image(systemName: "chevron.left") }
                                if toggle {
                                    Text(geo.size.width >= 240 ? title : workspace.zoomed ? "Restore" : "Zoom")
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity)
                                } else if geo.size.width >= 360 {
                                    Text(command.key?.name == "[" ? "Previous" : "Next").fixedSize()
                                }
                                if let key = store.shortcut(for: command) {
                                    KeyCap(label: key, active: store.flash == command.id)
                                }
                                if command.key?.name == "]" { Image(systemName: "chevron.right") }
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .help(title)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(title)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { store.withDesktop(snapshot) { store.perform(command) } }
                        }
                    }
                }
                .frame(height: 26)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct GroupFace: View {
    let group: DesktopSnapshot.Group
    let index: Int
    let window: AWindow?
    let active: Bool
    let expanded: Bool
    let action: () -> Void
    @State private var hovering = false

    private var details: String {
        let members = group.windows.count
        let layout = group.layout.replacingOccurrences(of: "v_", with: "vertical ")
            .replacingOccurrences(of: "h_", with: "horizontal ")
        return members == 1 ? "1 window" : "\(members) windows, \(layout)"
    }

    var body: some View {
        let name = window?.app ?? "Group \(index + 1)"
        let label = expanded ? "Restore split" : "Zoom group \(index + 1)"
        let accent = active || hovering
        let tint = accent ? Theme.accent : Color.white
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 5) {
            if let window {
                Image(nsImage: AppIcons.icon(for: window.bundleId)).resizable().frame(width: 19, height: 19)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Text(name).font(.system(size: 12, weight: .medium)).fixedSize()
                    if group.windows.count > 1 {
                        Text("×\(group.windows.count)").font(.system(size: 11, design: .monospaced))
                        BranchGlyph(group: group).padding(.leading, 3)
                    }
                }
                if group.windows.count > 1 {
                    HStack(spacing: 5) {
                        Text("×\(group.windows.count)").font(.system(size: 11, design: .monospaced))
                        BranchGlyph(group: group)
                    }
                }
                Text(group.windows.count > 1 ? "×\(group.windows.count)" : "\(index + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                Color.clear.frame(width: 0)
            }
            if expanded { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10)) }
        }
        .foregroundStyle(accent ? Theme.accent : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(tint.opacity(expanded || hovering ? 0.19 : active ? 0.10 : 0.045)))
        .overlay(shape.stroke(tint.opacity(accent ? 0.68 : 0.15), lineWidth: expanded ? 1.5 : 1))
        .contentShape(Rectangle())
        .clipped()
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
        .help("\(label) · \(name) · \(details)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(name), \(details)")
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { action() }
    }
}

/// A compact indication of the split inside a branch. Accordion tabs collapse towards
/// the most recently active member. Long groups keep the exact count in the text label.
private struct BranchGlyph: View {
    let group: DesktopSnapshot.Group

    var body: some View {
        let vertical = group.layout.hasPrefix("v_")
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 1)) : AnyLayout(HStackLayout(spacing: 1))
        let count = min(4, group.windows.count)
        let recent = min(count - 1, group.windows.firstIndex(of: group.recent) ?? 0)
        layout {
            ForEach(0..<count, id: \.self) { index in
                let collapsed = group.layout.hasSuffix("accordion") && recent != index
                RoundedRectangle(cornerRadius: 1.25)
                    .opacity(index == recent ? 0.9 : 0.48)
                    .frame(width: collapsed && !vertical ? 2 : nil, height: collapsed && vertical ? 2 : nil)
            }
        }
        .frame(width: 16, height: 12)
        .accessibilityHidden(true)
    }
}

struct ManagerUnavailableView: View {
    @ObservedObject var store: Store

    private var message: String {
        switch store.snap.selection {
        case .offline: "Enable Airframe or AeroSpace. Your pinned workspaces and scenes will return when it connects."
        case .conflict: "Airframe and AeroSpace both manage windows. Pause one to resume window commands."
        case .unavailable: "Waiting for a verified manager response. Commands are paused while the companion reconnects."
        case .connected: ""
        }
    }

    var body: some View {
        VStack(spacing: 15) {
            Image(systemName: store.snap.selection == .conflict ? "exclamationmark.triangle" : "rectangle.dashed")
                .font(.system(size: 32, weight: .light)).foregroundStyle(Theme.accent)
            Text(store.snap.selection == .conflict ? "Two active managers" : store.snap.selection.label)
                .font(.system(size: 21, weight: .semibold))
            Text(message).font(.system(size: 14)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Chip(action: { store.refresh() }) {
                Image(systemName: "arrow.clockwise")
                Text("Retry")
                KeyCap(label: "⌘R")
            }.font(.system(size: 13, weight: .medium))
        }
        .padding(32)
        .frame(maxWidth: 450)
        .background(RoundedRectangle(cornerRadius: 16).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
