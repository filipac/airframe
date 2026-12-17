import AppKit
import Carbon.HIToolbox
import WorkspaceSwitcherCore

// MARK: - Drawing Constants

let PANEL_W: CGFloat = 600
let PANEL_RADIUS: CGFloat = 12
let SEARCH_H: CGFloat = 50
let ROW_H: CGFloat = 56
let MAX_VISIBLE = 8
let PAD: CGFloat = 6
let CONTENT_INSET: CGFloat = 8

let BG = NSColor(white: 0.12, alpha: 1.0)
let SEL_BG = NSColor(red: 0.32, green: 0.26, blue: 0.78, alpha: 1.0)
let TEXT_PRIMARY = NSColor.white
let TEXT_SECONDARY = NSColor(white: 0.65, alpha: 1.0)
let TEXT_DIM = NSColor(white: 0.62, alpha: 1.0)
let BADGE_FOCUSED = NSColor(red: 0.06, green: 0.41, blue: 0.30, alpha: 1.0)
let BADGE_VISIBLE = NSColor(red: 0.12, green: 0.32, blue: 0.67, alpha: 1.0)
let SEPARATOR = NSColor(white: 0.2, alpha: 1.0)

// MARK: - Row View

@MainActor
class RowView: NSView {
    var activate: (() -> Void)?
    let wsLabel = NSTextField(labelWithString: "")
    let badge = NSTextField(labelWithString: "")
    let appLabel = NSTextField(labelWithString: "")
    let titleLabel = NSTextField(labelWithString: "")

    init(frame: NSRect, labelWidth: CGFloat) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        setAccessibilityElement(true)
        setAccessibilityRole(.button)

        wsLabel.font = .monospacedDigitSystemFont(ofSize: 20, weight: .bold)
        wsLabel.alignment = .center
        wsLabel.lineBreakMode = .byTruncatingMiddle
        wsLabel.maximumNumberOfLines = 1
        wsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        wsLabel.translatesAutoresizingMaskIntoConstraints = false
        wsLabel.setContentHuggingPriority(.required, for: .horizontal)

        badge.font = .systemFont(ofSize: 8, weight: .bold)
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 3
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.setContentHuggingPriority(.required, for: .horizontal)

        appLabel.font = .systemFont(ofSize: 13, weight: .medium)
        appLabel.translatesAutoresizingMaskIntoConstraints = false
        appLabel.lineBreakMode = .byTruncatingTail
        appLabel.maximumNumberOfLines = 1
        appLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 11)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(appLabel)
        textStack.addArrangedSubview(titleLabel)

        let leftStack = NSStackView()
        leftStack.orientation = .vertical
        leftStack.alignment = .centerX
        leftStack.spacing = 2
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftStack.addArrangedSubview(wsLabel)
        leftStack.addArrangedSubview(badge)

        addSubview(leftStack)
        addSubview(textStack)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: CONTENT_INSET),
            leftStack.widthAnchor.constraint(equalToConstant: labelWidth),
            wsLabel.widthAnchor.constraint(lessThanOrEqualToConstant: labelWidth),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            textStack.leadingAnchor.constraint(equalTo: leftStack.trailingAnchor, constant: CONTENT_INSET),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityPerformPress() -> Bool {
        guard let activate else { return false }
        activate()
        return true
    }

    func configure(_ ws: WorkspaceInfo, selected: Bool) {
        layer?.backgroundColor = selected ? SEL_BG.cgColor : NSColor.clear.cgColor

        wsLabel.stringValue = ws.name
        wsLabel.textColor = selected || ws.hasWindows ? TEXT_PRIMARY : TEXT_DIM

        if ws.isFocused {
            badge.stringValue = " FOCUSED "
            badge.textColor = .white
            badge.layer?.backgroundColor = BADGE_FOCUSED.cgColor
            badge.isHidden = false
        } else if ws.isVisible {
            badge.stringValue = " VISIBLE "
            badge.textColor = .white
            badge.layer?.backgroundColor = BADGE_VISIBLE.cgColor
            badge.isHidden = false
        } else {
            badge.isHidden = true
        }

        if ws.hasWindows {
            let zoom = ws.zoomedGroup.map { "Zoomed \($0)  ·  " } ?? ""
            appLabel.stringValue = zoom + ws.appSummary
            appLabel.textColor = TEXT_PRIMARY

            let joined = ws.titleSummary
            titleLabel.stringValue = joined
            titleLabel.textColor = selected ? NSColor(white: 0.82, alpha: 1) : TEXT_SECONDARY
            titleLabel.isHidden = joined.isEmpty
        } else {
            appLabel.stringValue = "Empty"
            appLabel.textColor = selected ? NSColor(white: 0.8, alpha: 1) : TEXT_DIM
            titleLabel.stringValue = ""
            titleLabel.isHidden = true
        }
        setAccessibilityLabel("Workspace \(ws.name), \(appLabel.stringValue)")
        setAccessibilityValue(selected ? "Selected" : "")
    }
}

// MARK: - Panel

@MainActor
class SwitcherPanel: NSPanel {
    init(rect: NSRect) {
        super.init(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
        isMovableByWindowBackground = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Controller

@MainActor
class Controller: NSObject, NSTextFieldDelegate {
    private var session: WorkspaceSession?
    private(set) var isSwitching = false

    var panel: SwitcherPanel!
    var container: NSView!
    var searchField: NSTextField!
    var scrollView: NSScrollView!
    var listView: NSView!
    var scrollH: NSLayoutConstraint!

    var all: [WorkspaceInfo] = []
    // Measure once, before filtering, so the search field and row text never shift as you type.
    private lazy var labelWidth: CGFloat = {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 20, weight: .bold)
        let longest = all.map { ($0.name as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(120, max(50, longest.rounded(.up) + 10))
    }()
    var filtered: [WorkspaceInfo] = []
    var selectedIndex = 0
    var rows: [RowView] = []

    var listHeight: CGFloat {
        CGFloat(max(1, min(filtered.count, MAX_VISIBLE))) * ROW_H
    }

    var panelHeight: CGFloat {
        SEARCH_H + 1 + PAD + listHeight + PAD + 20
    }

    var defaultFiltered: [WorkspaceInfo] {
        WorkspaceFilter.defaultFilter(all)
    }

    func show(_ session: WorkspaceSession) {
        self.session = session
        all = session.workspaces
        filtered = defaultFiltered
        selectedIndex = 0
        if let fi = filtered.firstIndex(where: { $0.isFocused }) { selectedIndex = fi }

        buildPanel()
        rebuildRows()
        position()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        panel.makeFirstResponder(searchField)
    }

    func buildPanel() {
        panel = SwitcherPanel(rect: NSRect(x: 0, y: 0, width: PANEL_W, height: panelHeight))

        container = NSView(frame: panel.contentView!.bounds)
        container.wantsLayer = true
        container.layer?.backgroundColor = BG.cgColor
        container.layer?.cornerRadius = PANEL_RADIUS
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor(white: 0.25, alpha: 0.6).cgColor
        container.autoresizingMask = [.width, .height]
        panel.contentView?.addSubview(container)

        let contentLeft: CGFloat = PAD + CONTENT_INSET + labelWidth + CONTENT_INSET

        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.contentTintColor = TEXT_DIM
        container.addSubview(icon)

        searchField = NSTextField(frame: .zero)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.focusRingType = .none
        searchField.font = .systemFont(ofSize: 18, weight: .light)
        searchField.textColor = TEXT_PRIMARY
        searchField.backgroundColor = .clear
        searchField.placeholderAttributedString = NSAttributedString(
            string: "Find a workspace, app, or window…",
            attributes: [.foregroundColor: TEXT_DIM, .font: NSFont.systemFont(ofSize: 18, weight: .light)]
        )
        searchField.setAccessibilityLabel("Find a workspace, app, or window")
        searchField.delegate = self
        searchField.cell?.sendsActionOnEndEditing = false
        container.addSubview(searchField)

        let sep = NSView()
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.wantsLayer = true
        sep.layer?.backgroundColor = SEPARATOR.cgColor
        container.addSubview(sep)

        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        container.addSubview(scrollView)

        listView = NSView()
        listView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = listView

        let hint = NSTextField(labelWithString: "")
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.alignment = .center
        let dim: [NSAttributedString.Key: Any] = [.foregroundColor: TEXT_DIM, .font: NSFont.systemFont(ofSize: 11)]
        let key: [NSAttributedString.Key: Any] = [.foregroundColor: TEXT_PRIMARY, .font: NSFont.systemFont(ofSize: 11, weight: .medium)]
        let h = NSMutableAttributedString()
        h.append(NSAttributedString(string: "\u{2191}\u{2193} ", attributes: key))
        h.append(NSAttributedString(string: "navigate   ", attributes: dim))
        h.append(NSAttributedString(string: "\u{23ce} ", attributes: key))
        h.append(NSAttributedString(string: "switch   ", attributes: dim))
        h.append(NSAttributedString(string: "esc ", attributes: key))
        h.append(NSAttributedString(string: "close", attributes: dim))
        hint.attributedStringValue = h
        container.addSubview(hint)

        scrollH = scrollView.heightAnchor.constraint(equalToConstant: listHeight)

        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: contentLeft),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            searchField.centerYAnchor.constraint(equalTo: container.topAnchor, constant: SEARCH_H / 2),

            icon.centerXAnchor.constraint(equalTo: container.leadingAnchor, constant: PAD + CONTENT_INSET + labelWidth / 2),
            icon.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),

            sep.topAnchor.constraint(equalTo: container.topAnchor, constant: SEARCH_H),
            sep.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            sep.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            sep.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: sep.bottomAnchor, constant: PAD),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: PAD),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -PAD),
            scrollH,

            hint.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 2),
            hint.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            hint.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),

            listView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            listView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
        ])

        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] ev in
            guard let s = self else { return ev }
            if !s.panel.contentView!.frame.contains(ev.locationInWindow) { s.dismiss(); return nil }
            let pt = s.listView.convert(ev.locationInWindow, from: nil)
            for (i, r) in s.rows.enumerated() {
                if r.frame.contains(pt) { s.selectedIndex = i; s.selectCurrent(); return nil }
            }
            return ev
        }

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let s = self else { return ev }
            return s.handleKey(ev) ? nil : ev
        }
    }

    func rebuildRows() {
        for r in listView.subviews { r.removeFromSuperview() }
        rows.removeAll()

        let total = CGFloat(max(1, filtered.count)) * ROW_H
        listView.frame = NSRect(x: 0, y: 0, width: scrollView.frame.width, height: total)
        if filtered.isEmpty {
            let empty = NSTextField(labelWithString: "No matching workspaces")
            empty.textColor = TEXT_SECONDARY
            empty.alignment = .center
            empty.autoresizingMask = [.width]
            empty.frame = NSRect(x: 0, y: 18, width: listView.frame.width, height: 20)
            listView.addSubview(empty)
        }

        for (i, ws) in filtered.enumerated() {
            let y = total - CGFloat(i + 1) * ROW_H
            let r = RowView(frame: NSRect(x: 0, y: y, width: scrollView.frame.width, height: ROW_H), labelWidth: labelWidth)
            r.autoresizingMask = [.width]
            r.configure(ws, selected: i == selectedIndex)
            r.activate = { [weak self] in
                self?.selectedIndex = i
                self?.selectCurrent()
            }
            listView.addSubview(r)
            rows.append(r)
        }

        let h = panelHeight
        var f = panel.frame
        f.origin.y += f.height - h
        f.size.height = h
        panel.setFrame(f, display: true, animate: false)
        scrollH.constant = listHeight
        ensureVisible()
    }

    func highlight(_ next: Int) {
        guard rows.indices.contains(next), rows.indices.contains(selectedIndex) else { return }
        rows[selectedIndex].configure(filtered[selectedIndex], selected: false)
        selectedIndex = next
        rows[next].configure(filtered[next], selected: true)
        ensureVisible()
    }

    func ensureVisible() {
        guard selectedIndex >= 0, selectedIndex < rows.count else { return }
        scrollView.contentView.scrollToVisible(rows[selectedIndex].frame)
    }

    func position() {
        guard let scr = NSScreen.main else { return }
        let h = panelHeight
        let sf = scr.visibleFrame
        let x = sf.midX - PANEL_W / 2
        let y = sf.midY + sf.height * 0.12 - h / 2
        panel.setFrame(NSRect(x: x, y: y, width: PANEL_W, height: h), display: true)
    }

    // MARK: - Navigation helpers

    func moveUp() { highlight(selectedIndex - 1) }
    func moveDown() { highlight(selectedIndex + 1) }

    func selectCurrent() {
        guard !isSwitching, let session, filtered.indices.contains(selectedIndex) else { return }
        isSwitching = true
        let name = filtered[selectedIndex].name
        panel.orderOut(nil)
        Task.detached(priority: .userInitiated) {
            do {
                try session.activate(name)
                exit(0)
            } catch {
                fail(error)
            }
        }
    }

    func dismiss() {
        panel.orderOut(nil); panel.close()
        exit(0)
    }

    // MARK: - Filter

    func filter(_ q: String) {
        if q.isEmpty {
            filtered = defaultFiltered
        } else {
            filtered = WorkspaceFilter.search(all, query: q)
        }
        selectedIndex = 0
        rebuildRows()
    }

    // MARK: - Key handling

    func handleKey(_ ev: NSEvent) -> Bool {
        switch Int(ev.keyCode) {
        case kVK_Escape: dismiss(); return true
        case kVK_Return: selectCurrent(); return true
        case kVK_DownArrow: moveDown(); return true
        case kVK_UpArrow: moveUp(); return true
        case kVK_Tab:
            if ev.modifierFlags.contains(.shift) { moveUp() } else { moveDown() }
            return true
        default: return false
        }
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) { filter(searchField.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) { selectCurrent(); return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { dismiss(); return true }
        if commandSelector == #selector(NSResponder.moveUp(_:)) { moveUp(); return true }
        if commandSelector == #selector(NSResponder.moveDown(_:)) { moveDown(); return true }
        if commandSelector == #selector(NSResponder.insertTab(_:)) { moveDown(); return true }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) { moveUp(); return true }
        return false
    }
}

// MARK: - Entry

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    let ctrl = Controller()
    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Task {
            do {
                let session = try await Task.detached(priority: .userInitiated) { try WorkspaceSession.load() }.value
                ctrl.show(session)
            } catch {
                fail(error)
            }
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        if !ctrl.isSwitching { exit(0) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

nonisolated private func fail(_ error: Error) -> Never {
    FileHandle.standardError.write(Data("Workspace switcher: \(error.localizedDescription)\n".utf8))
    exit(1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
