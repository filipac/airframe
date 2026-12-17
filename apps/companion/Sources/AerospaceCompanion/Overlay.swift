import AppKit
import SwiftUI

@MainActor
func renderOverlay(to path: String, size: NSSize, typing: String, snapshot: Snapshot) {
    _ = NSApplication.shared
    let store = Store()
    Store.harvestsTabs = false
    store.prepareForShow(snapshot, config: Config.load().0)
    if store.lemon == nil || typing.hasPrefix("$") { store.lemon = LemonMoney.fetch().summary; store.lemonUpdated = Date() }
    if typing.hasPrefix("#") {
        // "#" = browser mode with made-up tabs, to check the layout without querying a browser.
        store.browserMode = true
        let sites = ["github.com", "linear.app", "news.ycombinator.com", "developer.apple.com", "youtube.com"]
        store.tabs = (0..<23).map { n in
            BrowserTab(bundleId: n < 15 ? "net.imput.helium" : "com.ardia.browser", app: n < 15 ? "Helium" : "Ardia",
                       kind: n < 15 ? .chromium : .ardia, windowId: n < 9 ? "1" : (n < 15 ? "2" : "3"),
                       windowTitle: "", index: n + 1, title: "Example page number \(n + 1) with a longer title",
                       url: "https://\(sites[n % sites.count])/page/\(n)", active: n == 2 || n == 11 || n == 16)
        }
        store.tabQuery = String(typing.dropFirst())
        store.tabIndex = 4
        if let image = store.thumbnails.values.first {
            for tab in store.tabs where tab.active { store.tabPreviews[tab.usageKey] = image }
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
    renderOverlay(to: path, size: size, store: store)
}

@MainActor
func renderOverlay(to path: String, size: NSSize, store: Store) {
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
/// the manager considers focused stays focused while the overlay is up.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    convenience init() {
        self.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // AppKit resets the level to .floating when isFloatingPanel becomes true.
        // Sit above the terminal tabs and rename panel, below menus and Window Deck.
        isFloatingPanel = true
        level = .modalPanel
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
    }
}

@MainActor
final class OverlayController: NSObject, NSWindowDelegate {
    private let store = Store()
    private let panel: OverlayPanel
    private var keyMonitor: Any?
    private var poll: Timer?
    private var opening = false
    private var slide: UUID?
    private var openAsBrowser = false
    private let events = ManagerEvents()
    private var tabTracker: Timer?

    var isVisible: Bool { panel.isVisible }

    init(warmUp: Bool) {
        panel = OverlayPanel()
        super.init()
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: OverlayView(store: store))
        store.close = { [weak self] in self?.hide() }
        store.beginLinkedDeskChange = { [weak self] in
            let id = UUID()
            self?.slide = id
            return { [weak self] in
                guard let self, self.slide == id else { return }
                self.slide = nil
                guard self.panel.isVisible else { return }
                if !self.panel.isKeyWindow { self.panel.makeKeyAndOrderFront(nil) }
                self.store.revealFocused()
            }
        }
        store.reveal = { [weak self] content in
            // The workspace list is the leftmost scroll view. Centre the target in it, then report where it is.
            guard let self, let host = self.panel.contentView else { return nil }
            var scrollViews: [NSScrollView] = []
            @MainActor func collect(_ view: NSView) {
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
        store.didSelect = { [weak self] session in self?.events.follow(session) }
        events.onEvent = { [weak self] session, event in
            guard let self else { return }
            self.store.receive(event, from: session, visible: self.isVisible)
        }
        events.retry = { [weak self] in self?.store.refresh() }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            center.addObserver(self, selector: #selector(managerLifecycle(_:)), name: name, object: nil)
        }
        // Browsers do not report when a tab was last used; watch which tabs are active to learn it.
        tabTracker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.store.trackTabs() }
        }
        if warmUp { store.refresh() }
    }

    @objc private func managerLifecycle(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            let names = [app.localizedName, app.executableURL?.lastPathComponent,
                         app.bundleIdentifier?.split(separator: ".").last.map(String.init)]
            guard names.compactMap({ $0?.lowercased() }).contains(where: {
                ["aerospace", "airframe"].contains($0)
            }) else { return }
        }
        store.refresh()
        // The app may not have bound its socket yet when LaunchServices posts the notification.
        if notification.name == NSWorkspace.didLaunchApplicationNotification {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.store.refresh() }
        }
    }

    func toggle() { isVisible || opening ? hide() : show() }

    func shutdown() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        store.didSelect = nil
        events.stop()
        tabTracker?.invalidate()
        hide()
    }

    /// The dedicated browser shortcut: opens straight into browser mode, switches to it when the
    /// overlay is already up in workspace mode, and closes when browser mode is already showing.
    func toggleBrowser() {
        if opening {
            if openAsBrowser { hide() } else { openAsBrowser = true }
        } else if !isVisible {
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
        openAsBrowser = browser
        store.open(preview: { [weak self] snapshot in
            guard let self, self.opening, !self.openAsBrowser else { return }
            self.present(on: self.screen(for: snapshot))
        }) { [weak self] snapshot in
            guard let self, self.opening else { return }
            self.opening = false
            if self.openAsBrowser { self.store.toggleBrowserMode() }
            let screen = self.screen(for: snapshot)
            if self.isVisible {
                if let screen, self.panel.frame != screen.frame { self.panel.setFrame(screen.frame, display: true) }
                self.store.revealFocused()
            } else {
                self.present(on: screen)
            }
        }
    }

    func hide() {
        slide = nil
        opening = false
        store.cancelOpen()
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
        // Airframe publishes complete invalidations. Only AeroSpace needs a periodic desktop
        // read, since its focus stream cannot report every background window change.
        poll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isVisible else { return }
                if self.store.snap.session?.instance == nil || !self.events.streaming { self.store.refresh() }
                self.store.refreshBadges()
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Mission Control moves keyboard focus while sliding between desktops.
        // An explicit hide still invalidates the pending handoff immediately.
        if slide == nil { hide() }
    }
}
