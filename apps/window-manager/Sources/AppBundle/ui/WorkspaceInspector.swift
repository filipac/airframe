import Common
import SwiftUI

/// A nonactivating palette keeps the editor or browser in front for AX focus decisions.
@MainActor final class WorkspaceInspectorPanel: NSPanel {
    static let shared = WorkspaceInspectorPanel()

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 512, height: 576),
                   styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow],
                   backing: .buffered, defer: true)
        title = "Airframe · Workspace Inspector"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        contentMinSize = NSSize(width: 414, height: 488)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func show() {
        let model = TrayMenuModel.shared
        if !isVisible {
            model.inspector = InspectorLayout(globalFocus.workspace)
            contentView = NSHostingView(rootView: WorkspaceInspector(model: model))
            let index = model.overview?.screenIndex ?? 0
            if let screen = NSScreen.screens.getOrNil(atIndex: index) ?? NSScreen.main {
                let visible = screen.visibleFrame
                setFrameTopLeftPoint(NSPoint(x: max(visible.minX, visible.maxX - frame.width - 18), y: visible.maxY - 18))
            }
        }
        makeKeyAndOrderFront(nil)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func close() {
        super.close()
        // Stop observing the tray and looking up application icons when dismissed.
        contentView = nil
        TrayMenuModel.shared.inspector = nil
    }
}

struct WorkspaceInspector: View {
    @ObservedObject var model: TrayMenuModel
    @ObservedObject private var layoutDebug = LayoutDebugOverlay.shared
    @ObservedObject private var effects = AirframeEffects.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var transition: Animation? {
        let settings = config.effects
        guard !reduceMotion, effects.isEnabled else { return nil }
        let duration = Double(settings.durationMS) / 1000
        return switch settings.motion {
            case .spring: .spring(duration: duration, bounce: 0.1)
            case .easeOut: .easeOut(duration: duration)
            case .none: nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.isEnabled, let overview = model.overview {
                layout(overview)
                    .animation(transition, value: overview)
            } else {
                ContentUnavailableView("Airframe is paused", systemImage: "pause.circle",
                                       description: Text("Resume Airframe from the menu bar to manage groups."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Toggle("Window Effects", isOn: $effects.isEnabled)
                    .help("Highlight the focused window and show group changes")
                Spacer()
                if serverArgs.onlyPID == nil && !serverArgs.isReadOnly {
                    Toggle("Layout Debug", isOn: $layoutDebug.isEnabled)
                        .disabled(!model.isEnabled)
                        .help("Outline groups and windows on the focused display")
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 414, idealWidth: 512, maxWidth: .infinity, minHeight: 488, idealHeight: 576, maxHeight: .infinity)
        .tint(.indigo)
    }

    @ViewBuilder private func layout(_ overview: GroupOverview) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Workspace \(overview.workspace)").font(.title2.weight(.semibold))
                Text(overview.display).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer()
            if let percent = overview.centerPercent {
                Text("Center Focus · \(percent)%")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(.indigo)
                    .fixedSize()
            } else if let active = overview.activeGroup {
                Text(overview.isZoomed ? "Zoomed · \(active.number)/\(overview.groups.count)" : "Group \(active.number)/\(overview.groups.count)")
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(overview.isZoomed ? Color.indigo : Color.secondary)
                    .fixedSize()
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)

        if overview.groups.isEmpty && !overview.isCentered {
            ContentUnavailableView("No tiled windows", systemImage: "rectangle.split.2x1",
                                   description: Text(overview.centerTarget == nil
                                    ? "Open a tiled window to see its group here."
                                    : "Center the focused floating window or open a tiled window to see groups."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Group {
                if let target = overview.centerTarget, let percent = overview.centerPercent {
                    CenterMap(target: target, percent: percent)
                } else if let snapshot = model.inspector {
                    InspectorLayoutMap(layout: snapshot)
                        .transaction { $0.animation = nil }
                }
            }
            .frame(minHeight: 168, idealHeight: 222, maxHeight: 320)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 3) {
                        if overview.isCentered {
                            Text(overview.isZoomed ? "Restore Layout resumes Group Zoom."
                                 : "Restore Layout returns windows to their places.")
                                .font(.callout).foregroundStyle(.secondary)
                                .padding(.bottom, 5)
                        }
                        ForEach(overview.groups) { group in
                            groupRow(group, in: overview)
                        }
                        if !overview.canNavigate && !overview.isCentered {
                            Text("Add a second tiled group to use Group Zoom.")
                                .font(.callout).foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .onChange(of: overview.activeGroup?.id, initial: true) { _, selected in
                    if let selected { reader.scrollTo(selected) }
                }
            }
        }
        if overview.centerTarget != nil || overview.canNavigate {
            Divider()
            controls(overview)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
    }

    private func controls(_ overview: GroupOverview) -> some View {
        HStack(spacing: 7) {
            if overview.canNavigate {
                Button("Previous Group", systemImage: "chevron.left") { overview.step(forward: false) }
                    .keyboardShortcut("[")
                    .help("Previous group (⌘[)")
                    .labelStyle(.iconOnly)
                Button("Next Group", systemImage: "chevron.right") { overview.step(forward: true) }
                    .keyboardShortcut("]")
                    .help("Next group (⌘])")
                    .labelStyle(.iconOnly)
            }
            Spacer(minLength: 0)
            if overview.canZoom {
                Button(overview.isZoomed ? "Restore Split" : "Zoom Group",
                       systemImage: overview.isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    overview.toggleZoom()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .help(overview.isZoomed ? "Restore all groups (⌘↩)" : "Expand this group (⌘↩)")
            }
            if overview.centerTarget != nil {
                let center = Button(overview.centerLabel, systemImage: overview.centerSymbol) { overview.toggleCenterFocus() }
                    .help(overview.centerLabel + (overview.hasCenterShortcut ? " (⌥⇧\\)" : ""))
                if overview.canZoom { center } else { center.buttonStyle(.borderedProminent) }
            }
        }
    }

    private func groupRow(_ group: GroupOverview.Branch, in overview: GroupOverview) -> some View {
        let selected = overview.isSelected(group)
        return HStack(spacing: 8) {
            Button {
                overview.select(group)
            } label: {
                HStack(spacing: 10) {
                    if let icon = NSRunningApplication(processIdentifier: group.pid)?.icon {
                        Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                    } else {
                        Image(systemName: "macwindow").font(.title2).frame(width: 28, height: 28)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.label).font(.body.weight(.medium))
                        Text(group.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.indigo)
                    }
                }
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Focus \(group.label), \(group.detail)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help("Focus \(group.label)")
            if overview.canZoom {
                let restore = selected && overview.isZoomed
                let title = restore ? "Restore split" : "Zoom \(group.label)"
                Button(title, systemImage: restore ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    if restore { overview.toggleZoom() } else { overview.select(group, zoom: true) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(title)
            }
        }
        .padding(.horizontal, 10)
        .background(selected ? Color.indigo.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 9))
    }
}

/// Draw the same fraction of each axis that the layout uses on this display.
private struct CenterMap: View {
    let target: GroupOverview.CenterTarget
    let percent: Int

    var body: some View {
        GeometryReader { proxy in
            let fraction = CGFloat(percent) / 100
            let width = proxy.size.width * fraction
            let height = proxy.size.height * fraction
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.indigo.opacity(0.18))
                .overlay {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Color.indigo, lineWidth: 2)
                    HStack(spacing: 7) {
                        let side = min(28, max(1, height - 8))
                        if let icon = NSRunningApplication(processIdentifier: target.pid)?.icon {
                            Image(nsImage: icon).resizable().frame(width: side, height: side)
                        } else {
                            Image(systemName: "macwindow").foregroundStyle(.indigo)
                        }
                        if width > 108 {
                            Text(target.name).font(.body.weight(.medium)).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .frame(width: width, height: height)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .padding(6)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(target.name) centered at \(percent) percent")
    }
}
