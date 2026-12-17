import AppKit
import Carbon
import Common
import ScreenCaptureKit

/// The logical window can outlive a native tab. Resolve both identities on
/// demand, and again after the asynchronous capture, even if the row ID matches.
struct WindowDeckPeekRequest: Equatable, Sendable {
    let entry: WindowDeckEntry
    let native: CGWindowID?

    static func == (lhs: Self, rhs: Self) -> Bool {
        // A clock or progress counter in a title shouldn't start a capture loop.
        lhs.native == rhs.native && lhs.entry.representsSameTarget(as: rhs.entry)
    }

    @MainActor static func resolve(_ entry: WindowDeckEntry) -> Self {
        guard !entry.isApp, let id = entry.windowID else { return Self(entry: entry, native: nil) }
        let window: Window?
        if entry.desk == DeskActions.state?.active {
            window = MacWindow.allWindowsMap[OpaqueWindowId(id)]
        } else {
            window = DeskActions.inactiveDeskWindows.first { $0.desk == entry.desk && $0.window.windowId.rawId == id }?.window
        }
        guard let mac = window as? MacWindow, mac.lifeStatus.isInhabited, !mac.macApp.nsApp.isTerminated,
              mac.app.pid == entry.pid, (mac.app.rawAppBundleId ?? "") == entry.bundleID,
              mac.nodeWorkspace?.name == entry.workspace else { return Self(entry: entry, native: nil) }
        return Self(entry: entry, native: mac.macApp.nativeWindowId(of: mac.windowId))
    }

    private var source: WindowPreviewSource? {
        guard !entry.isApp, entry.windowID != nil, let native else { return nil }
        return WindowPreviewSource(native: native, pid: entry.pid, bundle: entry.bundleID)
    }

    func matches(id: CGWindowID, pid: pid_t, bundle: String) -> Bool {
        source?.matches(id: id, pid: pid, bundle: bundle) == true
    }

    /// Avoid capturing a full 6K surface for a much smaller overlay.
    static func pixels(for size: CGSize, scale: CGFloat, maxPixels: CGFloat = 2560) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        let ratio = min(maxPixels / max(size.width, size.height), max(1, scale))
        return CGSize(width: max(1, (size.width * ratio).rounded()), height: max(1, (size.height * ratio).rounded()))
    }

    enum Result: Sendable {
        case loading, unavailable, needsAccess, image(CGImage)
    }

    @concurrent nonisolated func capture(maxPixels: CGFloat = 2560) async -> Result {
        guard let source else { return .unavailable }
        return await source.capture(maxPixels: maxPixels)
    }
}

/// One in-memory frame of a specific window. Window Deck and the edges of a
/// scrolling workspace share the same ownership and permission checks.
struct WindowPreviewSource: Equatable, Sendable {
    let native: CGWindowID
    let pid: pid_t
    let bundle: String

    func matches(id: CGWindowID, pid: pid_t, bundle: String) -> Bool {
        id != 0 && id == native && pid > 0 && pid == self.pid && (self.bundle.isEmpty || bundle == self.bundle)
    }

    @concurrent nonisolated func capture(maxPixels: CGFloat) async -> WindowDeckPeekRequest.Result {
        guard native > 0, pid > 0, !Task.isCancelled else { return .unavailable }
        guard CGPreflightScreenCaptureAccess() else { return .needsAccess }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
              !Task.isCancelled,
              let selected = content.windows.first(where: { $0.windowID == native }),
              let app = selected.owningApplication,
              matches(id: selected.windowID, pid: app.processID, bundle: app.bundleIdentifier) else { return .unavailable }
        let filter = SCContentFilter(desktopIndependentWindow: selected)
        guard let size = WindowDeckPeekRequest.pixels(for: selected.frame.size, scale: CGFloat(filter.pointPixelScale),
                                                      maxPixels: maxPixels) else { return .unavailable }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration),
              !Task.isCancelled else { return .unavailable }
        return .image(image)
    }
}

/// A quick ⌃⌥Space must still run the workspace picker. A held Space belongs
/// to the visible deck until key-up, even if a modifier was released first.
enum WindowDeckPeekKey {
    case idle, held, draining

    mutating func press(repeated: Bool, available: Bool) -> Bool {
        if repeated { return self != .idle }
        guard available else { self = .idle; return false }
        self = .held
        return true
    }

    mutating func release() -> Bool {
        defer { self = .idle }
        return self != .idle
    }

    mutating func close() {
        if self == .held { self = .draining }
    }
}

@MainActor
final class WindowDeckPeek {
    private static weak var current: WindowDeckPeek?
    private var selectedPanel: (() -> WindowDeckPanel?)?
    private var tap: CFMachPort?
    private var key = WindowDeckPeekKey.idle
    private var drainTimeout: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var request: WindowDeckPeekRequest?
    private var overlay: WindowDeckPeekPanel?
    private weak var presenting: WindowDeckPanel?
    var isHeld: Bool { key == .held }

    func install(_ panel: @escaping () -> WindowDeckPanel?) {
        removeTap()
        clear()
        selectedPanel = panel
        // Space is a registered global shortcut on both default chords. A
        // local keyDown alone would let Finder or the workspace picker open.
        let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
        guard let port = unsafe CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, _ in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    MainActor.assumeIsolated {
                        if let tap = WindowDeckPeek.current?.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                    }
                }
                guard type == .keyDown || type == .keyUp,
                      event.getIntegerValueField(.keyboardEventKeycode) == kVK_Space else {
                    return unsafe Unmanaged.passUnretained(event)
                }
                let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                let handled = MainActor.assumeIsolated {
                    guard let peek = WindowDeckPeek.current else { return false }
                    return type == .keyDown ? peek.press(repeated: repeated) : peek.release()
                }
                return handled ? nil : unsafe Unmanaged.passUnretained(event)
            }, userInfo: nil
        ), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        Self.current = self
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func press(repeated: Bool = false) -> Bool {
        let handled = key.press(repeated: repeated, available: selectedPanel?() != nil)
        if !repeated, handled {
            // Keep view construction and target resolution out of the system tap.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refresh()
                // If only the Carbon binding fired, AppKit may not get key-up.
                while self.isHeld, self.tap == nil {
                    try? await Task.sleep(for: .milliseconds(50))
                    if self.tap == nil, !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Space)) {
                        _ = self.release()
                    }
                }
            }
        }
        if selectedPanel == nil, !handled { removeTap() }
        return handled
    }

    func release() -> Bool {
        let handled = key.release()
        clear()
        if selectedPanel == nil { removeTap() }
        return handled
    }

    func uninstall() {
        selectedPanel = nil
        key.close()
        clear()
        guard key == .draining, tap != nil else { removeTap(); return }
        // Do not leak autorepeat or the final key-up to the previous app.
        // Bound the drain if macOS loses key-up during sleep or a Space change.
        drainTimeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.removeTap()
        }
    }

    private func removeTap() {
        drainTimeout?.cancel()
        drainTimeout = nil
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        if Self.current === self { Self.current = nil }
        key = .idle
    }

    private func clear() {
        loading?.cancel()
        loading = nil
        request = nil
        presenting = nil
        overlay?.orderOut(nil)
        overlay?.contentView = nil
        overlay = nil
    }

    func refresh() {
        guard isHeld else { return }
        guard let panel = selectedPanel?(), let next = panel.peekRequest else { clear(); return }
        guard presenting !== panel || request != next else { return }
        loading?.cancel()
        presenting = panel
        request = next
        let surface = overlay ?? WindowDeckPeekPanel()
        overlay = surface
        guard next.native != nil else {
            surface.show(next.entry, within: panel.visibleFrame, result: .unavailable)
            return
        }
        // Never show a previous window while another selection is loading.
        surface.orderOut(nil)
        surface.contentView = nil
        loading = Task { @MainActor [weak self, weak panel] in
            // Fast captures should appear directly without flashing a spinner.
            let progress = Task { @MainActor [weak self, weak panel] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let self, self.isHeld, let panel, self.request == next, self.selectedPanel?() === panel else { return }
                self.overlay?.show(next.entry, within: panel.visibleFrame, result: .loading)
            }
            defer { progress.cancel() }
            // Coalesce rapid arrow-key repeat before touching ScreenCaptureKit.
            do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
            let result = await withTaskCancellationHandler {
                await next.capture()
            } onCancel: {
                // ScreenCaptureKit can finish after cancellation, including
                // a quick A → B → A. Its old spinner must disappear at once.
                progress.cancel()
            }
            guard !Task.isCancelled, let self, self.isHeld, let panel, self.presenting === panel,
                  self.request == next, self.selectedPanel?() === panel else { return }
            guard panel.peekRequest == next else { self.refresh(); return }
            self.overlay?.show(next.entry, within: panel.visibleFrame, result: result)
        }
    }
}
