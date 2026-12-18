import Common
import SwiftUI

/// The drawing and mouse tracking use the same rectangles, including the
/// outer slots. Long strips and tall stacks scroll instead of shrinking away.
struct InspectorMap: Equatable {
    struct Tile: Equatable {
        let member: InspectorLayout.Member
        let frame: CGRect
    }
    struct Card: Equatable {
        let group: InspectorLayout.Group
        let frame: CGRect
        let tiles: [Tile]
    }

    let layout: InspectorLayout
    let size: CGSize
    let gaps: [CGRect]
    let cards: [Card]

    init(_ layout: InspectorLayout, available: CGSize) {
        self.layout = layout
        let horizontal = layout.horizontal
        let groups = layout.groups
        let count = CGFloat(groups.count)
        let members = CGFloat(groups.map(\.members.count).max() ?? 1)
        let gap: CGFloat = layout.readOnly ? 5 : 24
        let minimum: CGFloat = horizontal ? 118 : 76
        let across = max(horizontal ? available.width : available.height, minimum * count + gap * (count + 1))
        let along = max(horizontal ? available.height : available.width, members * (horizontal ? 44 : 112) + (horizontal ? 30 : 12))
        size = horizontal ? CGSize(width: across, height: along) : CGSize(width: along, height: across)
        let free = across - minimum * count - gap * (count + 1)
        let total = groups.reduce(CGFloat.zero) { $0 + $1.weight }

        func band(_ start: CGFloat, _ length: CGFloat) -> CGRect {
            horizontal ? CGRect(x: start, y: 0, width: length, height: along)
                : CGRect(x: 0, y: start, width: along, height: length)
        }
        var x = CGFloat.zero
        var gaps: [CGRect] = []
        var cards: [Card] = []
        for group in groups {
            gaps.append(band(x, gap))
            x += gap
            let length = minimum + free * group.weight / total
            let frame = band(x, length)
            let extent = (along - (horizontal ? 30 : 12)) / CGFloat(max(1, group.members.count))
            let tiles = group.members.enumerated().map { index, member in
                let offset = CGFloat(index) * extent
                let tile = horizontal
                    ? CGRect(x: x + 5, y: 28 + offset, width: length - 10, height: extent - 4)
                    : CGRect(x: 8 + offset, y: x + 28, width: extent - 4, height: length - 34)
                return Tile(member: member, frame: tile)
            }
            cards.append(Card(group: group, frame: frame, tiles: tiles))
            x += length
        }
        gaps.append(band(x, gap))
        self.gaps = gaps
        self.cards = cards
    }

    func tile(at point: CGPoint) -> Tile? {
        cards.first { $0.frame.contains(point) }?.tiles.first { $0.frame.contains(point) }
    }

    func target(at point: CGPoint) -> InspectorLayout.Target? {
        guard !layout.readOnly, CGRect(origin: .zero, size: size).contains(point) else { return nil }
        if let slot = gaps.firstIndex(where: { $0.contains(point) }) { return .gap(slot) }
        guard let card = cards.first(where: { $0.frame.contains(point) }), !card.group.pinned else { return nil }
        let horizontal = layout.horizontal
        let tile = card.tiles.first { horizontal ? point.y < $0.frame.maxY + 2 : point.x < $0.frame.maxX + 2 } ?? card.tiles.last
        guard let tile else { return nil }
        return .window(tile.member.id, before: horizontal ? point.y < tile.frame.midY : point.x < tile.frame.midX)
    }
}

struct InspectorPreview: Equatable {
    let source: OpaqueWindowId
    let target: InspectorLayout.Target?
    let marker: InspectorLayout.Target?
    let caption: String
}

/// Track a local mouse gesture. Nothing is put on the pasteboard and the
/// real window stays put until mouse-up inside a valid, visible target.
final class InspectorMouseView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var map: InspectorMap? {
        didSet { if map != oldValue { press = nil } }
    }
    var show: (InspectorPreview?) -> Void = { _ in }
    var submit: (InspectorLayout, OpaqueWindowId, InspectorLayout.Target?) -> Void = { $0.perform($1, drop: $2) }
    private var press: (point: CGPoint, id: OpaqueWindowId)?
    private var dragging = false
    private var preview: InspectorPreview?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragging = false
        preview = nil
        press = map?.tile(at: point).map { (point, $0.member.id) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let map, let press else { return }
        _ = autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        guard dragging || hypot(point.x - press.point.x, point.y - press.point.y) >= 4 else { return }
        dragging = true
        let target = visibleRect.contains(point) ? map.target(at: point) : nil
        if let preview, target == preview.target { return }
        preview = target.flatMap { map.layout.preview(press.id, $0) }
            ?? InspectorPreview(source: press.id, target: nil, marker: nil, caption: "Release here to cancel")
        show(preview)
    }

    override func mouseUp(with event: NSEvent) {
        defer { press = nil; preview = nil; show(nil) }
        guard let map, let press else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard visibleRect.contains(point) else { return }
        if dragging {
            guard let target = preview?.target, target == map.target(at: point) else { return }
            submit(map.layout, press.id, target)
        } else if map.tile(at: point)?.member.id == press.id {
            submit(map.layout, press.id, nil)
        }
    }

    override func resetCursorRects() {
        guard let map, !map.layout.readOnly else { return }
        for card in map.cards where !card.group.pinned {
            for tile in card.tiles { addCursorRect(tile.frame, cursor: .openHand) }
        }
    }
}

private struct InspectorMouseSurface: NSViewRepresentable {
    let map: InspectorMap
    @Binding var preview: InspectorPreview?

    func makeNSView(context: Context) -> InspectorMouseView { InspectorMouseView() }
    func updateNSView(_ view: InspectorMouseView, context: Context) {
        if view.map != map {
            view.map = map
            unsafe view.window?.invalidateCursorRects(for: view)
        }
        view.show = { preview = $0 }
    }
}

struct InspectorLayoutMap: View {
    let layout: InspectorLayout
    @State private var preview: InspectorPreview?

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let map = InspectorMap(layout, available: proxy.size)
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        if !layout.readOnly && (layout.groups.count > 1 || layout.singleStack) {
                            ForEach(map.gaps.indices, id: \.self) { i in
                                gap(map.gaps[i], active: preview?.target == .gap(i))
                            }
                        }
                        ForEach(map.cards.indices, id: \.self) { i in
                            card(map.cards[i], number: i + 1)
                        }
                    }
                    .frame(width: map.size.width, height: map.size.height, alignment: .topLeading)
                    .overlay { InspectorMouseSurface(map: map, preview: $preview) }
                    .onChange(of: map) { preview = nil }
                }
            }
            Text(hint).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.84)
                .foregroundStyle(preview?.target == nil ? Color.secondary : Color.indigo)
        }
    }

    private var hint: String {
        if layout.readOnly { return "Restore the layout to move windows." }
        if let preview { return "W\(preview.source)  ·  \(preview.caption)" }
        if layout.groups.count < 2 && !layout.singleStack { return "Open a second window to create groups." }
        return "Drag a window onto another to group them, or to + for a separate \(layout.horizontal ? "column" : "row")."
    }

    private func gap(_ frame: CGRect, active: Bool) -> some View {
        let color = active ? Color.indigo : Color.secondary
        return RoundedRectangle(cornerRadius: 6)
            .fill(color.opacity(active ? 0.22 : 0.05))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(color.opacity(active ? 1 : 0.35), style: StrokeStyle(lineWidth: active ? 2 : 1, dash: active ? [] : [3, 3]))
                Image(systemName: "plus").font(.caption.bold()).foregroundStyle(color)
            }
            .frame(width: frame.width - 6, height: frame.height - 6)
            .position(x: frame.midX, y: frame.midY)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func card(_ card: InspectorMap.Card, number: Int) -> some View {
        let selected = card.tiles.contains { $0.member.id == layout.focused }
        let color = selected ? Color.indigo : Color.secondary
        RoundedRectangle(cornerRadius: 10)
            .fill(color.opacity(selected ? 0.11 : 0.07))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(selected ? 0.8 : 0.3))
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    if card.group.pinned { Image(systemName: "pin.fill") }
                    Text("\(number)  ·  \(card.group.label)")
                    Spacer()
                    if card.tiles.count > 1 { Text("\(card.tiles.count)").monospacedDigit() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 10).frame(height: 27)
            }
            .frame(width: card.frame.width, height: card.frame.height)
            .position(x: card.frame.midX, y: card.frame.midY)
        ForEach(card.tiles, id: \.member.id) { tile in
            window(tile, pinned: card.group.pinned)
        }
    }

    private func window(_ tile: InspectorMap.Tile, pinned: Bool) -> some View {
        let member = tile.member
        let selected = member.id == layout.focused
        let before = preview?.marker == .window(member.id, before: true)
        let after = preview?.marker == .window(member.id, before: false)
        return HStack(spacing: 6) {
            if let icon = NSRunningApplication(processIdentifier: member.pid)?.icon {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(member.name).font(.callout.weight(.medium))
                Text(verbatim: "W\(member.id)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if tile.frame.width >= 132 && !pinned && !layout.readOnly {
                Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: tile.frame.width, height: tile.frame.height)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.indigo : .secondary.opacity(0.2))
        }
        .opacity(preview?.source == member.id ? 0.46 : 1)
        .overlay(alignment: layout.horizontal ? (before ? .top : .bottom) : (before ? .leading : .trailing)) {
            if before || after {
                Capsule().fill(Color.indigo)
                    .frame(width: layout.horizontal ? nil : 4, height: layout.horizontal ? 4 : nil)
            }
        }
        .position(x: tile.frame.midX, y: tile.frame.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Focus \(member.name), window \(member.id.description)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { layout.perform(member.id, drop: nil) }
    }
}
