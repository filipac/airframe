import AppKit
import SwiftUI

@MainActor
func renderOverlay(to path: String, size: NSSize, typing: String) {
    _ = NSApplication.shared
    let store = Store()
    Store.harvestsTabs = false
    store.prepareForShow(Aero.fetch())
    if store.lemon == nil || typing.hasPrefix("$") { store.lemon = LemonMoney.fetch().summary; store.lemonUpdated = Date() }
    if typing.hasPrefix("#") {
        // "#" = browser mode with made-up tabs, to check the layout without querying a browser.
        store.browserMode = true
        let sites = ["github.com", "linear.app", "news.ycombinator.com", "developer.apple.com", "youtube.com"]
        store.tabs = (0..<23).map { n in
            BrowserTab(bundleId: n < 15 ? "net.imput.helium" : "com.apple.Safari", app: n < 15 ? "Helium" : "Safari",
                       kind: n < 15 ? .chromium : .safari, windowId: n < 9 ? "1" : (n < 15 ? "2" : "3"),
                       windowTitle: "", index: n + 1, title: "Example page number \(n + 1) with a longer title",
                       url: "https://\(sites[n % sites.count])/page/\(n)", active: n == 2 || n == 11 || n == 16)
        }
        store.tabQuery = String(typing.dropFirst())
        store.tabIndex = 4
        if let image = store.thumbnails.values.first {
            for tab in store.tabs where tab.active { store.tabPreviews[tab.url] = image }
        }
    }
    if typing.hasPrefix("@") {
        // "@" = layout check with stand-in previews (rendering offscreen needs no screen access).
        store.previewsEnabled = true
        for (index, window) in store.snap.windows.enumerated() {
            let size = index % 3 == 0 ? NSSize(width: 300, height: 400) : NSSize(width: 480, height: 300)
            store.thumbnails[window.id] = NSImage(size: size, flipped: false) { rect in
                NSGradient(starting: NSColor(calibratedHue: CGFloat(index % 9) / 9, saturation: 0.45, brightness: 0.75, alpha: 1),
                           ending: NSColor(white: 0.92, alpha: 1))?.draw(in: rect, angle: -60)
                return true
            }
        }
    }
    // `typing` simulates keys in the overlay: first char picks the command, the rest is typed text.
    if let first = typing.first {
        if let command = store.commandGroups.flatMap(\.commands).first(where: { $0.key == Key(String(first)) }),
           case .pending(let kind) = command.action {
            store.begin(kind)
            store.pending?.buffer = String(typing.dropFirst())
        }
    }
    let host = NSHostingView(rootView: OverlayView(store: store).background(Color(white: 0.45)))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(1.2))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

/// Borderless panel that takes keyboard input without activating the app, so the window
/// AeroSpace considers focused stays focused while the overlay is up.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayController: NSObject, NSWindowDelegate {
    private let store = Store()
    private let panel: OverlayPanel
    private var keyMonitor: Any?
    private var poll: Timer?
    private var opening = false
    private var history: FocusHistory?
    private var tabTracker: Timer?

    var isVisible: Bool { panel.isVisible }

    override init() {
        panel = OverlayPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: OverlayView(store: store))
        store.close = { [weak self] in self?.hide() }
        store.reveal = { [weak self] content in
            // The workspace list is the leftmost scroll view. Centre the target in it, then report where it is.
            guard let self, let host = self.panel.contentView else { return nil }
            var scrollViews: [NSScrollView] = []
            func collect(_ view: NSView) {
                if let scroll = view as? NSScrollView { scrollViews.append(scroll) }
                view.subviews.forEach(collect)
            }
            collect(host)
            guard let scroll = scrollViews.min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }),
                  let document = scroll.documentView else { return nil }
            let clip = scroll.contentView
            let inWindow = scroll.convert(scroll.bounds, to: nil)
            let viewport = CGRect(x: inWindow.minX, y: host.bounds.height - inWindow.maxY,
                                  width: inWindow.width, height: inWindow.height)
            var offset = clip.bounds.origin.y
            let visible = CGRect(x: 0, y: offset, width: viewport.width, height: viewport.height)
            if !visible.insetBy(dx: 0, dy: 8).contains(CGRect(x: 0, y: content.minY, width: 1, height: content.height)) {
                let limit = max(0, document.frame.height - viewport.height)
                offset = min(limit, max(0, content.midY - viewport.height / 2))
                clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: offset))
                scroll.reflectScrolledClipView(clip)
            }
            return CGRect(x: viewport.minX + content.minX, y: viewport.minY + content.minY - offset,
                          width: content.width, height: content.height)
        }
        store.warp = { [weak self] rect in
            guard let self, self.panel.isVisible, let primary = NSScreen.screens.first else { return }
            // Overlay coordinates start at the panel's top-left; Quartz ones at the primary display's top-left.
            let frame = self.panel.frame
            let point = CGPoint(x: frame.minX + rect.midX, y: primary.frame.maxY - frame.maxY + rect.midY)
            CGWarpMouseCursorPosition(point)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        history = FocusHistory { [weak self] id in
            Task { @MainActor in self?.store.noteFocus(id) }
        }
        // Browsers do not report when a tab was last used; watch which tabs are active to learn it.
        tabTracker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.store.trackTabs() }
        }
        // Warm the state so the first open is not empty.
        store.refresh()
    }

    func toggle() { isVisible ? hide() : show() }

    /// Stops helper processes before the daemon exits.
    func shutdown() { history?.stop() }

    /// The dedicated browser shortcut: opens straight into browser mode, switches to it when the
    /// overlay is already up in workspace mode, and closes when browser mode is already showing.
    func toggleBrowser() {
        if !isVisible {
            show(browser: true)
        } else if store.browserMode {
            hide()
        } else {
            store.toggleBrowserMode()
        }
    }

    func show(browser: Bool = false) {
        guard !isVisible, !opening else { return }
        opening = true
        // Read fresh state first (~20ms): it also tells us which monitor is focused.
        DispatchQueue.global(qos: .userInteractive).async {
            let snapshot = Aero.fetch()
            DispatchQueue.main.async {
                self.opening = false
                self.store.prepareForShow(snapshot)
                if browser { self.store.toggleBrowserMode() }
                self.present(on: self.screen(for: snapshot))
            }
        }
    }

    func hide() {
        guard isVisible else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        poll?.invalidate()
        poll = nil
        panel.orderOut(nil)
    }

    private func screen(for snapshot: Snapshot) -> NSScreen? {
        let screens = NSScreen.screens
        if let monitor = snapshot.monitors.first(where: { $0.id == snapshot.focusedMonitorId }),
           screens.indices.contains(monitor.screenIndex - 1) {
            return screens[monitor.screenIndex - 1]
        }
        let mouse = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }

    private func present(on screen: NSScreen?) {
        guard let screen else { return }
        panel.setFrame(screen.frame, display: true)
        panel.makeKeyAndOrderFront(nil)
        store.revealFocused()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.store.handleKey(event)
            return nil
        }
        // Windows open and close behind the overlay; keep the picture honest.
        poll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.store.refresh()
                self?.store.refreshBadges()
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}
