import AppKit
import ScreenCaptureKit

/// Window previews via ScreenCaptureKit. Needs the Screen Recording permission;
/// without it everything here is a no-op and the overlay falls back to plain rows.
enum Thumbnails {
    /// Longest edge of a captured preview, in pixels.
    static let maxPixels: CGFloat = 520

    static var permitted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system prompt the first time; later calls are silent.
    static func requestAccess() {
        if !permitted { CGRequestScreenCaptureAccess() }
    }

    @MainActor
    static func forWindows(_ windows: [AWindow]) async -> [Int: NSImage] {
        let pairs = windows.compactMap { window -> (Int, Int)? in
            guard let native = window.nativeId, native > 0 else { return nil }
            return (native, window.id)
        }
        let byNative = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        let images = await capture(ids: Set(byNative.keys))
        var result: [Int: NSImage] = [:]
        for (native, image) in images {
            guard let id = byNative[native] else { continue }
            result[id] = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        return result
    }

    /// Captures native CGWindowIDs, including windows parked on hidden workspaces.
    static func capture(ids: Set<Int>) async -> [Int: CGImage] {
        guard permitted, !ids.isEmpty,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        else { return [:] }
        let windows = content.windows.filter { ids.contains(Int($0.windowID)) }
        return await withTaskGroup(of: (Int, CGImage?).self) { group in
            for window in windows {
                group.addTask {
                    let size = window.frame.size
                    let scale = min(1, maxPixels / max(size.width, size.height, 1))
                    let configuration = SCStreamConfiguration()
                    configuration.width = max(1, Int(size.width * scale))
                    configuration.height = max(1, Int(size.height * scale))
                    configuration.showsCursor = false
                    configuration.ignoreShadowsSingleWindow = true
                    let image = try? await SCScreenshotManager.captureImage(
                        contentFilter: SCContentFilter(desktopIndependentWindow: window),
                        configuration: configuration
                    )
                    return (Int(window.windowID), image)
                }
            }
            var images: [Int: CGImage] = [:]
            for await (id, image) in group {
                if let image { images[id] = image }
            }
            return images
        }
    }
}
