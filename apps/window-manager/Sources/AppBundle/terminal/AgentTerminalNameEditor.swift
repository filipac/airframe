import AppKit

/// Only this short-lived editor takes keyboard focus. The strip stays a
/// non-key panel so ordinary terminal input always goes straight to Ghostty.
@MainActor
final class AgentTerminalNameEditor: NSPanel, NSTextFieldDelegate {
    private let field = NSTextField()
    private var completion: ((String?) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(anchor: NSWindow, current: String?, placeholder: String) {
        let visible = anchor.screen?.visibleFrame ?? anchor.frame
        let width = min(visible.width, max(340, anchor.frame.width))
        let x = min(max((anchor.frame.midX - width / 2).rounded(), visible.minX), visible.maxX - width)
        let rect = NSRect(x: x, y: anchor.frame.minY, width: width, height: anchor.frame.height)
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = true
        level = .init(rawValue: anchor.level.rawValue + 1)
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        animationBehavior = .none
        collectionBehavior = anchor.collectionBehavior
        setAccessibilityLabel("Rename terminal tab")

        let body = NSVisualEffectView(frame: NSRect(origin: .zero, size: rect.size))
        body.state = .active
        body.material = .popover
        body.wantsLayer = true
        body.layer?.cornerRadius = 13
        body.layer?.masksToBounds = true
        contentView = body
        field.placeholderString = placeholder
        field.stringValue = current ?? placeholder
        field.setAccessibilityLabel("Tab name")
        field.toolTip = "Clear the field to restore the numbered name"
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingTail
        field.font = .systemFont(ofSize: 13, weight: .medium)
        field.delegate = self
        field.target = self
        field.action = #selector(save)
        field.focusRingType = .none
        field.bezelStyle = .roundedBezel
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let saveButton = NSButton(title: "Save", target: self, action: #selector(save))
        saveButton.keyEquivalent = "\r"
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancelButton.keyEquivalent = "\u{1B}"
        let row = NSStackView(views: [field, cancelButton, saveButton])
        row.spacing = 4
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -7),
            row.centerYAnchor.constraint(equalTo: body.centerYAnchor),
        ])
    }

    func begin(_ completion: @escaping (String?) -> Void) {
        self.completion = completion
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
        field.selectText(nil)
    }

    func dismiss() {
        completion = nil
        orderOut(nil)
    }

    @objc private func save() { finish(field.stringValue) }
    @objc private func cancel() { finish(nil) }

    override func cancelOperation(_ sender: Any?) { cancel() }

    override func resignKey() {
        super.resignKey()
        if completion != nil { cancel() }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { cancel(); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) { save(); return true }
        return false
    }

    private func finish(_ name: String?) {
        guard let completion else { return }
        dismiss()
        completion(name)
    }
}
