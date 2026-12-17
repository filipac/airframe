import SwiftUI

@MainActor
final class WindowDeckPanel: NSPanel {
    let model: WindowDeckModel
    let visibleFrame: CGRect
    private(set) var columns = 1

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, isRail: Bool, trigger: WindowDeckConfig.Trigger,
         quit: WindowDeckQuit?, entries: [WindowDeckEntry], selection: String?) {
        visibleFrame = screen.visibleFrame
        model = WindowDeckModel(
            isRail: isRail, displayName: screen.localizedName, trigger: trigger,
            quit: quit, entries: entries, selection: selection,
        )
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = true
        acceptsMouseMovedEvents = true
        level = .popUpMenu
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        layoutDeck()
    }

    func update(entries: [WindowDeckEntry], selection: String?) {
        let resized = model.entries.count != entries.count
        if model.entries != entries { model.entries = entries }
        if model.selection != selection { model.selection = selection }
        if resized { layoutDeck() }
    }

    var peekRequest: WindowDeckPeekRequest? {
        guard let id = model.selection, let entry = model.entries.first(where: { $0.id == id }) else { return nil }
        return .resolve(entry)
    }

    private func layoutDeck() {
        let count = model.entries.count
        let size = WindowDeckView.preferredSize(rail: model.isRail, entries: count, available: visibleFrame.size,
                                                showsQuit: model.quit != nil)
        columns = WindowDeckView.columnCount(rail: model.isRail, entries: count, available: visibleFrame.size)
        let rect = Self.placement(size: size, within: visibleFrame, rail: model.isRail)
        guard rect != frame || contentView == nil else { return }
        setFrame(rect, display: false)
        contentView = NSHostingView(rootView: WindowDeckView(model: model).frame(width: rect.width, height: rect.height))
    }

    nonisolated static func placement(size: CGSize, within screen: CGRect, rail: Bool) -> CGRect {
        let width = min(size.width, screen.width)
        let height = min(size.height, screen.height)
        let x = rail ? max(screen.minX, screen.maxX - width - 18) : screen.midX - width / 2
        return CGRect(x: x.rounded(), y: (screen.midY - height / 2).rounded(), width: width, height: height)
    }
}
