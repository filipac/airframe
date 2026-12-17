import SwiftUI

/// The deck keeps keyboard focus and the selected app stays untouched.
@MainActor
final class WindowDeckPeekPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .popUpMenu
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }

    nonisolated static func placement(image: CGSize?, within screen: CGRect) -> CGRect {
        let limit = CGSize(width: min(2200, screen.width * 0.89), height: min(1550, screen.height * 0.88))
        var size = CGSize(width: 504, height: 236)
        if let image, image.width > 0, image.height > 0 {
            let ratio = min(max(1, limit.width - 24) / image.width, max(1, limit.height - 76) / image.height)
            size = CGSize(width: max(440, (ratio * image.width).rounded() + 24),
                          height: (ratio * image.height).rounded() + 76)
        }
        let bounded = CGSize(width: min(size.width, limit.width), height: min(size.height, limit.height))
        return WindowDeckPanel.placement(size: bounded, within: screen, rail: false)
    }

    func show(_ entry: WindowDeckEntry, within screen: CGRect, result: WindowDeckPeekRequest.Result) {
        let size: CGSize?
        if case .image(let image) = result { size = CGSize(width: image.width, height: image.height) }
        else { size = nil }
        let frame = Self.placement(image: size, within: screen)
        setFrame(frame, display: false)
        let view = WindowDeckPeekView(entry: entry, result: result)
        contentView = NSHostingView(rootView: view.frame(width: frame.width, height: frame.height))
        orderFrontRegardless()
    }
}

struct WindowDeckPeekView: View {
    let entry: WindowDeckEntry
    let result: WindowDeckPeekRequest.Result
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var context: String {
        let fields = [entry.title.isEmpty ? nil : entry.applicationName, entry.desk, entry.workspace.map { "Workspace \($0)" },
                      entry.group, entry.displayName]
        let caption = fields.compactMap { $0 }.joined(separator: "  ·  ")
        return caption.isEmpty ? "Running app" : caption
    }

    private var icon: NSImage? {
        guard entry.pid > 0, let app = NSRunningApplication(processIdentifier: entry.pid),
              entry.bundleID.isEmpty || app.bundleIdentifier == entry.bundleID else { return nil }
        return app.icon
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 36, height: 36).accessibilityHidden(true)
                } else {
                    Image(systemName: "macwindow").font(.title2).foregroundStyle(.indigo)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title.isEmpty ? entry.applicationName : entry.title)
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(context).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 5) { Text("Release"); spaceKey; Text("to return") }
                    spaceKey
                }
                .font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            .padding(.horizontal, 6)
            .frame(height: 64)
            Group {
                switch result {
                    case .image(let image):
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                            .accessibilityLabel("Read-only preview of \(entry.applicationName)")
                    case .loading:
                        ProgressView("Loading preview…").controlSize(.small)
                    case .needsAccess:
                        fallback(symbol: "lock", title: "Window preview is off",
                                 detail: "Allow Screen Recording for Airframe in System Settings to see window previews.")
                    case .unavailable:
                        fallback(symbol: "macwindow", title: entry.windowless ? "No open windows" : "No preview available",
                                 detail: entry.bundleID.isEmpty ? entry.applicationName : entry.bundleID)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding([.horizontal, .bottom], 12)
        .background {
            if !reduceTransparency { shape.fill(.regularMaterial) }
            shape.fill(scheme == .dark ? Color(white: 0.125) : Color(white: 0.975))
                .opacity(reduceTransparency ? 1 : 0.84)
        }
        .overlay { shape.strokeBorder(.primary.opacity(0.15), lineWidth: 0.8) }
        .clipShape(shape)
    }

    private var spaceKey: some View {
        Text("Space").font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 5))
    }

    private func fallback(symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.indigo)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineLimit(3).frame(maxWidth: 370)
        }
        .padding(.horizontal, 12)
    }
}
