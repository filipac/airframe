import Common
import SwiftUI

/// A notice replaces the previous one, even when several writes arrive during a fade.
@MainActor final class ConfigReloadHUD {
    static let shared = ConfigReloadHUD()
    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?

    private init() {}

    func show(title: String, details: [String], isError: Bool) {
        guard !isUnitTest, !serverArgs.isReadOnly, let screen = activeScreen() else { return }
        let bounds = Self.safeBounds(frame: screen.frame, visible: screen.visibleFrame, insets: screen.safeAreaInsets)
        guard bounds.width > 0, bounds.height > 0 else { return }
        dismissal?.cancel()
        panel?.close()

        let notice = ConfigReloadNotice(title: title, details: details, isError: isError)
        let content = NSHostingView(rootView: ConfigReloadView(notice: notice, width: min(bounds.width, notice.width)))
        let size = content.fittingSize
        let rect = Self.placement(size: size, within: bounds)
        let hud = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        hud.backgroundColor = .clear
        hud.isOpaque = false
        hud.hasShadow = true
        hud.ignoresMouseEvents = true
        hud.hidesOnDeactivate = false
        hud.isReleasedWhenClosed = false
        hud.animationBehavior = .none
        hud.level = .statusBar
        hud.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenAuxiliary]
        hud.contentView = content
        panel = hud
        hud.alphaValue = fadeDuration > 0 ? 0 : 1
        hud.orderFrontRegardless()
        fade(hud, to: 1)
        unsafe NSAccessibility.post(element: hud, notification: .announcementRequested, userInfo: [
            .announcement: notice.announcement,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])

        dismissal = Task { @MainActor [weak self] in
            try? await Task.sleep(for: notice.duration)
            guard !Task.isCancelled, let self, self.panel === hud else { return }
            if self.fadeDuration > 0 {
                self.fade(hud, to: 0)
                try? await Task.sleep(for: .seconds(self.fadeDuration))
            }
            guard !Task.isCancelled, self.panel === hud else { return }
            hud.close()
            self.panel = nil
            self.dismissal = nil
        }
    }

    private func activeScreen() -> NSScreen? {
        let screens = NSScreen.screens
        if DesktopState.shared.ready, let monitor = globalFocus.workspace.nodeMonitorInfo {
            let index = monitor.monitorAppKitNsScreenScreensId - 1
            if screens.indices.contains(index) { return screens[index] }
        }
        let pointer = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(pointer) } ?? screens.first
    }

    /// Menu bar, Dock and cutout exclusions overlap. Intersect them instead of summing their heights.
    nonisolated static func safeBounds(frame: CGRect, visible: CGRect, insets: NSEdgeInsets) -> CGRect {
        let safe = CGRect(x: frame.minX + insets.left, y: frame.minY + insets.bottom,
                          width: frame.width - insets.left - insets.right, height: frame.height - insets.top - insets.bottom)
        let area = visible.intersection(safe)
        guard !area.isNull, !area.isEmpty else { return .zero }
        return area.insetBy(dx: min(18, area.width / 4), dy: min(18, area.height / 4))
    }

    nonisolated static func placement(size: CGSize, within bounds: CGRect) -> CGRect {
        let width = min(bounds.width, ceil(size.width))
        let height = min(bounds.height, ceil(size.height))
        return CGRect(x: bounds.midX - width / 2, y: bounds.maxY - height, width: width, height: height)
    }

    private var fadeDuration: TimeInterval {
        guard AirframeEffects.shared.isEnabled, config.effects.motion != .none,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return 0 }
        return min(0.16, Double(config.effects.durationMS) / 1000)
    }

    private func fade(_ hud: NSPanel, to opacity: CGFloat) {
        guard fadeDuration > 0 else { hud.alphaValue = opacity; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = fadeDuration
            hud.animator().alphaValue = opacity
        }
    }
}

struct ConfigReloadNotice: Equatable, Sendable {
    let title: String
    let details: [String]
    let remaining: Int
    let isError: Bool

    init(title: String, details: [String], isError: Bool) {
        let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = heading.isEmpty ? (isError ? "Config reload failed" : "Config reloaded") : heading
        let lines = details.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        self.details = Array(lines.prefix(3))
        remaining = lines.count - self.details.count
        self.isError = isError
    }

    var duration: Duration { .seconds(isError ? 6 : 3) }
    var width: CGFloat { details.isEmpty ? 316 : 424 }
    var announcement: String {
        let heading = title.localizedCaseInsensitiveContains("Airframe") ? title : "Airframe. " + title
        let spoken = ([heading] + details).joined(separator: ". ")
        return String(spoken.prefix(420)) + (remaining > 0 ? ". And \(remaining) more." : "")
    }
}

struct ConfigReloadView: View {
    let notice: ConfigReloadNotice
    let width: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private var tint: Color { notice.isError ? .orange : .teal }
    private var symbol: String { notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill" }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        HStack(alignment: notice.details.isEmpty ? .center : .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, notice.isError ? Color.orange : Color(nsColor: .systemGreen))
                .frame(width: 35, height: 35)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: notice.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                ForEach(notice.details.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if notice.details.count > 1 {
                            Text("•").foregroundStyle(tint)
                        }
                        Text(verbatim: notice.details[index])
                            .lineLimit(notice.isError && notice.details.count == 1 ? 3 : 2)
                            .truncationMode(.tail)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.76))
                }
                if notice.remaining > 0 {
                    Text("And \(notice.remaining) more").font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .frame(width: width)
        .background {
            if !opaque { shape.fill(.regularMaterial) }
            shape.fill(scheme == .dark ? Color(white: 0.125) : Color(white: 0.98))
                .opacity(opaque ? 1 : 0.78)
            shape.fill(LinearGradient(colors: [tint.opacity(0.08), .clear], startPoint: .topLeading, endPoint: .center))
        }
        .overlay { shape.strokeBorder(.primary.opacity(0.14), lineWidth: 0.75) }
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notice.announcement)
    }
}
