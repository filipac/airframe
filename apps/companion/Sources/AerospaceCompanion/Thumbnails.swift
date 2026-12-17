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

    /// Captures the given windows (AeroSpace window ids are CGWindowIDs), including ones on hidden workspaces.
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
