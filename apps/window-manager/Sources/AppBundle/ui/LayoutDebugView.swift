import AppKit

/// One transparent canvas for the focused display. All marks use the same
/// identifiers and colors as the tree, including repeated windows of one app.
@MainActor
final class LayoutDebugView: NSView {
    private typealias Entry = LayoutDebugSnapshot.Entry
    private let snapshot: LayoutDebugSnapshot
    private let ink = NSColor(srgbRed: 0.045, green: 0.064, blue: 0.104, alpha: 0.96)
    private let mint = NSColor(srgbRed: 0.30, green: 1, blue: 0.77, alpha: 1)
    private let blue = NSColor(srgbRed: 0.45, green: 0.82, blue: 1, alpha: 1)
    private let amber = NSColor(srgbRed: 1, green: 0.76, blue: 0.36, alpha: 1)
    private let lavender = NSColor(srgbRed: 0.79, green: 0.69, blue: 1, alpha: 1)
    override var isFlipped: Bool { true }

    init(_ snapshot: LayoutDebugSnapshot, size: CGSize) {
        self.snapshot = snapshot
        super.init(frame: CGRect(origin: .zero, size: size))
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func accent(_ row: Entry) -> NSColor {
        if row.isWindow { return row.focused ? mint : blue }
        return row.depth.isMultiple(of: 2) ? amber : lavender
    }

    private func text(_ string: String, _ box: CGRect, _ color: NSColor, size: CGFloat = 12,
                      bold: Bool = false, mono: Bool = false, align: NSTextAlignment = .left) {
        guard box.width > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = align
        let weight: NSFont.Weight = bold ? .semibold : .medium
        let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                        : NSFont.systemFont(ofSize: size, weight: weight)
        let line = (font.ascender - font.descender + font.leading).rounded(.up)
        let y = (box.midY - line / 2).rounded()
        (string as NSString).draw(in: CGRect(x: box.minX, y: y, width: box.width, height: line + 2),
                                  withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rows = snapshot.entries
        let height = CGFloat(30)
        let available = max(1, Int((bounds.height * 0.62 - 76) / height))
        let count = min(rows.count, available)
        let focus = rows.firstIndex { $0.focused && $0.isWindow } ?? 0
        let start = min(max(0, focus - count / 2), rows.count - count)
        let cardHeight = 75 + CGFloat(max(1, count)) * height
        let card = CGRect(x: 22, y: bounds.height - cardHeight - 22,
                          width: min(358, max(0, bounds.width - 44)), height: cardHeight)
        var used = [card]
        for row in rows {
            guard let frame = row.frame else { continue }
            let inset = min(16, 2 + CGFloat(row.depth) * 4)
            let rect = frame.insetBy(dx: inset, dy: inset)
            guard rect.width > 10, rect.height > 10 else { continue }
            let color = accent(row)
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            let width: CGFloat = row.focused ? 3 : 1.8
            if !row.isWindow { unsafe path.setLineDash([8, 5], count: 2, phase: 0) }
            ink.withAlphaComponent(0.7).setStroke()
            path.lineWidth = width + 2
            path.stroke()
            color.setStroke()
            path.lineWidth = width
            path.stroke()
            if row.focused && row.isWindow {
                mint.withAlphaComponent(0.055).setFill()
                path.fill()
            }
        }
        // Give the focused leaf first choice when groups are narrow or nested.
        for row in rows.filter({ $0.isWindow && $0.focused }) + rows.filter({ !$0.isWindow || !$0.focused }) {
            guard let frame = row.frame else { continue }
            let color = accent(row)
            let label = row.id + "   " + row.name
            let measured = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
            let w = min(248, frame.width - 40, ceil(measured.width) + 24)
            guard w > 38 else { continue }
            let x = row.isWindow ? frame.minX + 20 : floor(frame.midX - w / 2)
            for offset in [20, 52, 84, 116] {
                let box = CGRect(x: x, y: frame.minY + CGFloat(offset), width: w, height: 25)
                guard frame.contains(box), !used.contains(where: { $0.intersects(box.insetBy(dx: -4, dy: -3)) }) else { continue }
                let badge = NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7)
                let active = row.focused && row.isWindow
                (active ? mint : ink).setFill()
                badge.fill()
                color.setStroke()
                badge.stroke()
                text(label, box.insetBy(dx: 8, dy: 0), active ? ink : color, bold: true, align: .center)
                used.append(box)
                break
            }
        }
        guard card.width >= 200 else { return }
        drawTree(card, rows: rows[start..<(start + count)])
    }

    private func drawTree(_ rect: CGRect, rows: ArraySlice<Entry>) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16)
        ink.setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.24).setStroke()
        path.stroke()
        let x = rect.minX + 16
        let width = rect.width - 32
        let y = rect.minY + 10
        let title = [snapshot.desk, "Workspace " + snapshot.workspace].compactMap { $0 }.joined(separator: "  ·  ")
        text(title, CGRect(x: x, y: y, width: width - 94, height: 22), .white, size: 14, bold: true)
        text(snapshot.mode, CGRect(x: rect.maxX - 106, y: y, width: 90, height: 22), mint, bold: true, align: .right)
        let windows = snapshot.entries.filter(\.isWindow).count
        let nodes = snapshot.entries.count - windows
        let range = rows.count < snapshot.entries.count ? "    \(rows.startIndex + 1)–\(rows.endIndex) / \(snapshot.entries.count)" : ""
        let subtitle = "\(nodes) \(nodes == 1 ? "node" : "nodes")   ·   \(windows) \(windows == 1 ? "leaf" : "leaves")" + range
        let muted = NSColor(white: 0.75, alpha: 1)
        text(subtitle, CGRect(x: x, y: y + 22, width: width, height: 18), muted, size: 11, mono: true)
        NSColor.white.withAlphaComponent(0.17).setFill()
        NSRect(x: x, y: y + 45, width: width, height: 1).fill()
        if rows.isEmpty {
            text("No managed windows", CGRect(x: x, y: y + 51, width: width, height: 30), muted)
        }
        for (index, row) in rows.enumerated() {
            let box = CGRect(x: x, y: y + 51 + CGFloat(index) * 30, width: width, height: 30)
            let color = accent(row)
            if row.focused {
                color.withAlphaComponent(row.isWindow ? 0.15 : 0.075).setFill()
                NSBezierPath(roundedRect: box.insetBy(dx: -7, dy: 1), xRadius: 6, yRadius: 6).fill()
            }
            let indent = CGFloat(min(row.depth, 6)) * 14
            if row.depth > 0 {
                NSColor.white.withAlphaComponent(0.4).setStroke()
                let branch = NSBezierPath()
                branch.move(to: CGPoint(x: x + indent - 11, y: box.minY))
                branch.line(to: CGPoint(x: x + indent - 11, y: box.midY))
                branch.line(to: CGPoint(x: x + indent - 4, y: box.midY))
                branch.stroke()
            }
            let idWidth = max(28, CGFloat(row.id.count * 8 + 4))
            text(row.id, CGRect(x: x + indent, y: box.minY, width: idWidth, height: 30), color, bold: true, mono: true)
            let left = x + indent + idWidth + 3
            let detail = row.detail.isEmpty ? row.frame.map { "\(Int($0.width.rounded()))×\(Int($0.height.rounded()))" } ?? "" : row.detail
            text(row.name, CGRect(x: left, y: box.minY, width: box.maxX - left - 93, height: 30),
                 row.frame == nil ? muted : row.focused ? color : .white, bold: row.focused)
            text(detail, CGRect(x: box.maxX - 90, y: box.minY, width: 90, height: 30),
                 row.focused ? color : muted, size: 11, mono: true, align: .right)
        }
    }
}
