import SwiftUI

/// The panel controller and keyboard navigator use these same measurements.
private struct DeckMetrics {
    let rail: Bool
    // Keep 22 points of clear space at each edge, including the panel shadow.
    static let reserved: CGFloat = 44
    var row: CGFloat { rail ? 58 : 66 }
    var spacing: CGFloat { rail ? 3 : 6 }
    var header: CGFloat { rail ? 62 : 64 }
    func footer(compact: Bool) -> CGFloat { compact ? 68 : 50 }
    static let narrowAction: CGFloat = 40
    static let compactWidth: CGFloat = 500
    var inset: CGFloat { rail ? 10 : 14 }
    var radius: CGFloat { rail ? 19 : 23 }

    func columns(entries: Int, panelWidth: CGFloat) -> Int {
        !rail && entries >= 7 && panelWidth >= 836 ? 2 : 1
    }

    func size(entries: Int, available: CGSize, showsQuit: Bool) -> CGSize {
        let count = columns(entries: entries, panelWidth: available.width - Self.reserved)
        let ideal: CGFloat = rail ? 358 : (count == 2 ? 884 : 558)
        let width = min(ideal, max(1, available.width - Self.reserved))
        let compact = width < Self.compactWidth
        let controls = header + footer(compact: compact) + (showsQuit && compact ? Self.narrowAction : 0)
        let limit = max(1, available.height - Self.reserved)
        let capacity = max(1, Int((limit - controls + spacing) / (row + spacing)))
        let rows = entries == 0 ? 2 : min(rail ? 12 : 8, (entries + count - 1) / count)
        let height = controls + CGFloat(min(rows, capacity)) * (row + spacing) - spacing
        return CGSize(width: width, height: min(height, limit))
    }
}

/// Scoped to the lifetime of a deck. Arrow-key changes never rescan running applications.
@MainActor private final class DeckIcons: ObservableObject {
    private var images: [String: NSImage] = [:]
    private var unavailable: Set<String> = []
    let mark = Bundle.main.url(forResource: "Airframe", withExtension: "icns").flatMap(NSImage.init(contentsOf:))

    func icon(pid: Int32, bundleID: String) -> NSImage? {
        let key = bundleID.isEmpty ? "pid-\(pid)" : bundleID
        if let image = images[key] { return image }
        guard !unavailable.contains(key) else { return nil }
        let app = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
        let liveIcon = bundleID.isEmpty || app?.bundleIdentifier == bundleID ? app?.icon : nil
        if let icon = liveIcon ?? installedIcon(bundleID: bundleID) {
            images[key] = icon
            return icon
        }
        unavailable.insert(key)
        return nil
    }

    private func installedIcon(bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

@MainActor
struct WindowDeckView: View {
    @ObservedObject var model: WindowDeckModel
    @StateObject private var icons = DeckIcons()
    @State private var hoveringQuit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    nonisolated static func preferredSize(rail: Bool, entries: Int, available: CGSize, showsQuit: Bool = false) -> CGSize {
        DeckMetrics(rail: rail).size(entries: entries, available: available, showsQuit: showsQuit)
    }

    nonisolated static func columnCount(rail: Bool, entries: Int, available: CGSize) -> Int {
        DeckMetrics(rail: rail).columns(entries: entries, panelWidth: available.width - DeckMetrics.reserved)
    }

    nonisolated static func reviewSize(apps: Int, available: CGSize) -> CGSize {
        let width = min(456, max(1, available.width - (available.width < 345 ? 12 : 24)))
        let rows = min(7, max(0, apps))
        let height = 62 + 54 + max(0, rows * 44 - 2)
        return CGSize(width: width, height: min(CGFloat(height), max(1, available.height - 16)))
    }

    private var metrics: DeckMetrics { DeckMetrics(rail: model.isRail) }
    private var motion: Animation? {
        guard !reduceMotion, AirframeEffects.shared.isEnabled, config.effects.motion != .none else { return nil }
        return .easeOut(duration: min(0.14, Double(config.effects.durationMS) / 1000))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.radius, style: .continuous)
        GeometryReader { proxy in
            let columns = metrics.columns(entries: model.entries.count, panelWidth: proxy.size.width)
            let compact = proxy.size.width < DeckMetrics.compactWidth
            let reviewing = model.quit?.blocksSwitching == true
            VStack(spacing: 0) {
                heading(compact: compact).frame(height: metrics.header)
                if compact, let quit = model.quit {
                    quitButton(quit, compact: true)
                        .padding(.horizontal, 3)
                        .frame(height: DeckMetrics.narrowAction, alignment: .top)
                }
                if model.entries.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: "macwindow").font(.title2)
                        Text("No windows or apps to show").font(.callout)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    entries(columns: columns, compact: compact)
                }
                shortcuts(compact: compact, columns: columns).frame(height: metrics.footer(compact: compact))
            }
            .padding(.horizontal, metrics.inset)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .allowsHitTesting(!reviewing)
            .accessibilityHidden(reviewing)
            .blur(radius: reviewing && !reduceTransparency ? 2 : 0)
            .opacity(reviewing ? 0.55 : 1)
            .background {
                if !reduceTransparency { shape.fill(.regularMaterial) }
                shape.fill(scheme == .dark ? Color(white: 0.125) : Color(white: 0.975))
                    .opacity(reduceTransparency ? 1 : 0.72)
                shape.fill(LinearGradient(colors: [.indigo.opacity(0.085), .clear],
                                          startPoint: .topLeading, endPoint: .center))
            }
            .overlay {
                if let quit = model.quit, reviewing {
                    reviewOverlay(quit, available: proxy.size)
                }
            }
            .overlay { shape.strokeBorder(.primary.opacity(0.15), lineWidth: 0.8).allowsHitTesting(false) }
            .clipShape(shape)
            .animation(motion, value: model.selection)
            .animation(motion, value: model.hover?.entry.id)
        }
    }

    private func heading(compact: Bool) -> some View {
        HStack(spacing: 9) {
            if let mark = icons.mark {
                Image(nsImage: mark).resizable().frame(width: 34, height: 34).accessibilityHidden(true)
            } else {
                Image(systemName: "rectangle.stack.fill").font(.title2).foregroundStyle(.indigo)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Window Deck").font(.system(size: 15, weight: .semibold))
                    .accessibilityHint(model.accessibleHint)
                Text(model.contextLabel.isEmpty ? model.displayName : model.contextLabel)
                    .font(.system(size: 11)).foregroundStyle(.primary.opacity(0.65)).lineLimit(1)
                    .help(model.displayName)
            }
            Spacer(minLength: 8)
            if !compact, let quit = model.quit {
                quitButton(quit, compact: false)
                    .padding(.trailing, 5)
            }
            let total = model.entries.count
            if let index = model.entries.firstIndex(where: { $0.id == model.selection }) {
                HStack(spacing: 5) {
                    Text("\(index + 1)").fontWeight(.semibold).contentTransition(.numericText())
                    Text("/").foregroundStyle(.tertiary)
                    Text("\(total)").foregroundStyle(.secondary)
                }
                .font(.system(size: 12, design: .rounded).monospacedDigit())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Item \(index + 1) of \(total)")
            } else if total > 0 {
                Text("\(total) items").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 3)
        .padding(.trailing, 10)
    }

    private func quitButton(_ quit: WindowDeckQuit, compact: Bool) -> some View {
        let hovered = hoveringQuit && quit.canReview
        return Button {
            quit.review()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "power").font(.system(size: 12, weight: .semibold))
                Text("Quit Windowless Apps").lineLimit(1).minimumScaleFactor(0.9)
                if compact { Spacer(minLength: 0) }
                Text(quit.count.map(String.init) ?? "…")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .frame(minWidth: 12, minHeight: 18)
                    .padding(.horizontal, 4)
                    .background(.primary.opacity(0.09), in: Capsule())
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 31)
            .foregroundStyle(.primary.opacity(quit.canReview ? 0.9 : 0.5))
            .background(.primary.opacity(hovered ? 0.13 : 0.06), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!quit.canReview)
        .help(quit.help)
        .accessibilityLabel("Quit Windowless Apps")
        .accessibilityValue(quit.count.map(String.init) ?? "Checking")
        .accessibilityHint("Review app names before confirming.")
        .onHover { inside in
            hoveringQuit = inside
            if inside { quit.hovered() }
        }
    }

    private func reviewOverlay(_ quit: WindowDeckQuit, available: CGSize) -> some View {
        let count = if case .reviewing(let list) = quit.state { list.count } else { 0 }
        let size = Self.reviewSize(apps: count, available: available)
        let card = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            Color.black.opacity(scheme == .dark ? 0.22 : 0.12)
                .onTapGesture { quit.cancel() }
            VStack(spacing: 0) {
                review(quit, compact: size.width < 380)
            }
            .padding(.horizontal, 12)
            .frame(width: size.width, height: size.height)
            .background(scheme == .dark ? Color(white: 0.165) : Color(white: 0.99), in: card)
            .overlay { card.strokeBorder(.primary.opacity(0.12), lineWidth: 0.8).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.23), radius: 13, y: 5)
            .accessibilityAddTraits(.isModal)
        }
    }

    @ViewBuilder private func review(_ quit: WindowDeckQuit, compact: Bool) -> some View {
        switch quit.state {
            case .reviewing(let apps):
                HStack(spacing: 10) {
                    Image(systemName: "power")
                        .font(.system(size: 18, weight: .medium)).foregroundStyle(.red)
                        .frame(width: 34, height: 34).background(.red.opacity(0.11), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Quit Windowless Apps?").font(.system(size: 15, weight: .semibold))
                        Text("Apps with windows will be skipped.")
                            .foregroundStyle(.secondary).font(.system(size: 11))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 3)
                .frame(height: 62)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(apps, id: \.self) { app in
                            HStack(spacing: 10) {
                                Group {
                                    if let icon = icons.icon(pid: app.pid, bundleID: app.bundleID) {
                                        Image(nsImage: icon).resizable().accessibilityHidden(true)
                                    } else {
                                        Image(systemName: "app.dashed").font(.title2)
                                    }
                                }
                                .frame(width: 28, height: 28)
                                .overlay(alignment: .topTrailing) {
                                    if let badge = model.badges[app.pid, app.bundleID] {
                                        DeckBadgeView(badge: badge, compact: true)
                                    }
                                }
                                Text(app.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Spacer(minLength: 4)
                                if !compact, !app.bundleID.isEmpty {
                                    Text(app.bundleID).foregroundStyle(.secondary).font(.system(size: 11))
                                        .lineLimit(1).truncationMode(.middle).layoutPriority(-1)
                                }
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 42)
                            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                            .help(app.name)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                HStack(spacing: 8) {
                    Text("Release \(model.releaseKeys) to cancel")
                        .foregroundStyle(.secondary).font(.system(size: 11)).lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Cancel") { quit.cancel() }
                        .buttonStyle(DeckReviewButtonStyle(destructive: false))
                    Button(role: .destructive) {
                        quit.confirm()
                    } label: {
                        Text(apps.count == 1 ? "Quit 1 App" : "Quit \(apps.count) Apps")
                    }
                    .buttonStyle(DeckReviewButtonStyle(destructive: true))
                }
                .padding(.horizontal, 2)
                .frame(height: 54)
            case .sending:
                ProgressView("Asking apps to quit…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .finished(let count):
                VStack(spacing: 8) {
                    Image(systemName: count == 0 ? "info.circle" : "checkmark.circle").font(.title)
                    Text(count == 1 ? "Asked 1 app to quit" : count == 0 ? "No quit requests sent" : "Asked \(count) apps to quit")
                        .font(.headline)
                    Text("Release \(model.releaseKeys) to dismiss").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .checking, .ready, .closed:
                EmptyView()
        }
    }

    private func entries(columns: Int, compact: Bool) -> some View {
        let hovered = model.hover.flatMap { value in
            model.entries.firstIndex { $0.id == model.selection && $0.representsSameTarget(as: value.entry) }
        }
        return ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns),
                          spacing: metrics.spacing) {
                    ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                        GeometryReader { slot in
                            let cell = WindowDeckHoverCell(
                                index: index, hovered: hovered, count: model.entries.count, columns: columns,
                                row: metrics.row, rail: model.isRail,
                                viewport: hovered == index ? slot.bounds(of: .scrollView) : nil
                            )
                            row(entry, image: hovered == index ? model.hover?.image : nil, cell: cell, compact: compact)
                        }
                        .frame(height: metrics.row)
                        .id(entry.id)
                    }
                }
            }
            .scrollClipDisabled(model.entries.count == 1)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: model.selection, initial: true) { _, selected in
                if let selected { reader.scrollTo(selected) }
            }
            .onChange(of: model.hover?.entry.id) { _, id in
                // A manual scroll can leave the selected row partly visible.
                if let id { reader.scrollTo(id) }
            }
        }
    }

    private func row(_ entry: WindowDeckEntry, image: CGImage?, cell: WindowDeckHoverCell, compact: Bool) -> some View {
        let selected = entry.id == model.selection
        let badge = model.badges[entry.pid, entry.bundleID]
        return Button {
            model.activate(id: entry.id)
        } label: {
            DeckRow(entry: entry, icon: icons.icon(pid: entry.pid, bundleID: entry.bundleID), selected: selected,
                    display: model.displayName, rail: compact, showDesk: model.scope == .all, badge: badge,
                    thumbnail: image)
                .frame(height: cell.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onContinuousHover { phase in
            switch phase {
                case .active: model.select(id: entry.id)
                case .ended: model.onLeave(entry.id)
            }
        }
        .onDisappear { model.onLeave(entry.id) }
        .help(image == nil ? [entry.title.isEmpty ? entry.applicationName : entry.title, badge?.accessibilityLabel]
            .compactMap { $0 }.joined(separator: " · ") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .offset(y: cell.offset)
        .frame(height: metrics.row)
    }

    private func shortcuts(compact: Bool, columns: Int) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 13))
        return layout {
            HStack(spacing: 1) {
                ForEach(Array(WindowDeckConfig.Scope.allCases.enumerated()), id: \.element) { index, scope in
                    scopeButton(scope, keyNumber: index + 1, compact: compact)
                }
            }
            .padding(2)
            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            HStack(spacing: columns == 1 ? 7 : 13) {
                if !model.entries.isEmpty {
                    if columns > 1 {
                        key("←↑↓→", "Select")
                        key("Tab", "Next")
                    }
                    key("Space", "Hold to peek").help("Hold Space to peek without switching windows")
                }
                Spacer(minLength: 0)
                if !model.entries.isEmpty {
                    let release = Text(columns == 1 ? "Release \(model.releaseKeys)" : model.releaseHint)
                        .accessibilityLabel(model.accessibleHint)
                        .help(model.accessibleHint)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: columns == 1 ? 8 : 13) {
                            release.fixedSize()
                            key("Esc", "Cancel")
                        }
                        release.lineLimit(1).minimumScaleFactor(0.75)
                    }
                } else {
                    key("Esc", "Cancel")
                }
            }
            .foregroundStyle(.primary.opacity(0.65))
        }
        .font(.system(size: 11))
        .padding(.horizontal, 5)
    }

    private func scopeButton(_ scope: WindowDeckConfig.Scope, keyNumber: Int, compact: Bool) -> some View {
        let selected = model.scope == scope
        let title = switch scope {
            case .workspace: "Workspace"
            case .desk: "Desk"
            case .all: "All"
        }
        return Button {
            model.onScope(scope)
        } label: {
            HStack(spacing: 5) {
                key(String(keyNumber), "")
                Text(title).lineLimit(1).minimumScaleFactor(0.85)
            }
            .fontWeight(.medium)
            .foregroundStyle(selected ? .white : Color.primary.opacity(0.82))
            .padding(.horizontal, compact ? 4 : 7)
            .frame(maxWidth: compact ? .infinity : nil, minHeight: 25)
            .background(selected ? Color(red: 0.34, green: 0.29, blue: 0.83) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(scope.label) (\(keyNumber)) · A toggles Workspace and All")
        .accessibilityLabel(scope.label)
        .accessibilityHint("Press \(keyNumber)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func key(_ glyph: String, _ description: String) -> some View {
        HStack(spacing: 5) {
            Text(glyph)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .frame(minWidth: 12, minHeight: 17)
                .padding(.horizontal, 4)
                .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 4))
            if !description.isEmpty { Text(description) }
        }
        .fixedSize()
    }
}

private struct DeckReviewButtonStyle: ButtonStyle {
    let destructive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(destructive ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(destructive ? Color(red: 0.78, green: 0.14, blue: 0.19) : Color.primary.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 8))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .fixedSize()
    }
}

private struct DeckBadgeView: View {
    let badge: WindowDeckBadge
    let compact: Bool

    var body: some View {
        let diameter: CGFloat = compact ? 16 : 18
        Group {
            if let caption = badge.caption {
                Text(verbatim: caption)
                    .font(.system(size: compact ? 10 : 11, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .frame(minWidth: diameter, minHeight: diameter)
            } else {
                Color.clear.frame(width: 11, height: 11)
            }
        }
        .background(Color(red: 0.84, green: 0.09, blue: 0.19), in: Capsule())
        .overlay { Capsule().stroke(.white, lineWidth: 1.4) }
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
        .offset(x: badge == .dot ? 0 : 4, y: badge == .dot ? 0 : -3)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.accessibilityLabel)
    }
}

private struct DeckRow: View {
    let entry: WindowDeckEntry
    let icon: NSImage?
    let selected: Bool
    let display: String
    let rail: Bool
    let showDesk: Bool
    let badge: WindowDeckBadge?
    let thumbnail: CGImage?

    private var title: String { entry.title.isEmpty || entry.isApp ? entry.applicationName : entry.title }
    private var detail: String {
        if entry.isApp { return entry.windowless ? "Reopen window" : "Open app" }
        var parts = [entry.applicationName == title ? "Window" : entry.applicationName]
        if showDesk, let desk = entry.desk { parts.insert(desk, at: 0) }
        if rail || thumbnail != nil, let group = entry.group { parts.append(group) }
        if let other = entry.displayName, !other.isEmpty, other != display { parts.append(other) }
        return parts.joined(separator: "  ·  ")
    }

    var body: some View {
        HStack(spacing: rail ? 9 : 12) {
            if let thumbnail {
                preview(thumbnail).transition(AsymmetricTransition(insertion: OpacityTransition(), removal: IdentityTransition()))
            } else {
                applicationIcon
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: rail ? 13 : 14, weight: .medium))
                    .lineLimit(thumbnail == nil ? 1 : 2)
                    .foregroundStyle(selected ? .white : Color.primary)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.primary.opacity(0.66))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if entry.isApp {
                Image(systemName: "arrow.up.forward")
                    .font(.caption.weight(.semibold))
                    .accessibilityLabel("Open application")
                    .foregroundStyle(selected ? .white : Color.secondary)
            } else {
                metadata
            }
        }
        .padding(.horizontal, rail ? 10 : 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: rail ? 11 : 13, style: .continuous)
            shape.fill(.primary.opacity(0.038))
            shape.fill(LinearGradient(colors: [Color(red: 0.36, green: 0.31, blue: 0.85),
                                               Color(red: 0.28, green: 0.23, blue: 0.71)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(selected ? 1 : 0)
        }
    }

    private func preview(_ image: CGImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Image(decorative: image, scale: 1)
            .resizable().interpolation(.high).scaledToFit()
            .frame(width: rail ? 99 : 134)
            .frame(maxHeight: .infinity)
            .background(.black.opacity(0.26))
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.24), lineWidth: 0.8) }
            .overlay(alignment: .bottomTrailing) {
                applicationIcon.shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .offset(x: 7, y: 3)
            }
            .padding(.vertical, 7)
            .padding(.trailing, 5)
    }

    private var applicationIcon: some View {
        let size: CGFloat = thumbnail == nil ? (rail ? 35 : 40) : (rail ? 24 : 28)
        return Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "macwindow").font(.title2)
                    .foregroundStyle(selected ? .white : Color.secondary)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(selected ? 1 : 0.94)
        .overlay(alignment: .topTrailing) {
            if let badge { DeckBadgeView(badge: badge, compact: rail || thumbnail != nil) }
        }
        .overlay(alignment: .bottomTrailing) {
            if entry.isFocused {
                Circle().fill(Color.mint)
                    .overlay { Circle().strokeBorder(.white.opacity(0.88), lineWidth: 1.5) }
                    .frame(width: 10, height: 10)
                    .accessibilityLabel("Current window")
            }
        }
    }

    private var metadata: some View {
        HStack(spacing: 7) {
            if entry.isParked {
                Image(systemName: "eye.slash").font(.caption2)
                    .accessibilityLabel("Hidden by the active layout")
            }
            if thumbnail == nil, !rail, let group = entry.group {
                Text(group).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            if let workspace = entry.workspace {
                Text(workspace)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(minWidth: 14, maxWidth: rail ? 42 : 62, minHeight: 23)
                    .padding(.horizontal, 4)
                    .background((selected ? Color.white : Color.secondary).opacity(selected ? 0.17 : 0.11),
                                in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Workspace \(workspace)")
            }
        }
        .foregroundStyle(selected ? Color.white.opacity(0.93) : Color.primary.opacity(0.66))
        .fixedSize()
    }
}
