import AppKit

struct WindowDeckThumbnail {
    let entry: WindowDeckEntry
    let image: CGImage
}

/// One dwell per presentation, shared by every display. The owner calls enter
/// only after a real pointer movement. Opening or scrolling under a stationary
/// pointer, moving with the keyboard and refreshing badges never start a capture.
@MainActor
final class WindowDeckHover {
    private weak var model: WindowDeckModel?
    private var request: WindowDeckPeekRequest?
    private var task: Task<Void, Never>?
    private let resolve: @MainActor (WindowDeckEntry) -> WindowDeckPeekRequest
    private let capture: @MainActor (WindowDeckPeekRequest) async -> CGImage?

    init(resolve: @escaping @MainActor (WindowDeckEntry) -> WindowDeckPeekRequest = WindowDeckPeekRequest.resolve,
         capture: @escaping @MainActor (WindowDeckPeekRequest) async -> CGImage? = { request in
             if case .image(let image) = await request.capture(maxPixels: 384) { return image }
             return nil
         }) {
        self.resolve = resolve
        self.capture = capture
    }

    @discardableResult
    func enter(_ id: String, on model: WindowDeckModel, delayMS: Int,
               eligible: @escaping @MainActor () -> Bool) -> Task<Void, Never>? {
        guard delayMS > 0, model.selection == id, model.quit?.blocksSwitching != true,
              let entry = model.entries.first(where: { $0.id == id }),
              !entry.isApp, entry.windowID != nil else { cancel(); return nil }
        // Continuous pointer motion inside this row must not reset the clock
        // or retry a denied capture on every event.
        if self.model === model, request?.entry.representsSameTarget(as: entry) == true { return nil }
        cancel()
        let next = resolve(entry)
        guard next.native != nil else { return nil }
        self.model = model
        request = next
        task = Task { @MainActor [weak self, weak model] in
            do { try await Task.sleep(for: .milliseconds(delayMS)) } catch { return }
            guard !Task.isCancelled, let self, self.isCurrent, eligible() else { return }
            let image = await self.capture(next)
            // ScreenCaptureKit may complete a cancelled A → B → A request.
            guard !Task.isCancelled, let image, let model, self.model === model,
                  self.request == next, self.isCurrent, eligible() else { return }
            model.hover = WindowDeckThumbnail(entry: entry, image: image)
        }
        return task
    }

    private var isCurrent: Bool {
        guard let model, let request, model.selection == request.entry.id, model.quit?.blocksSwitching != true,
              let entry = model.entries.first(where: { $0.id == request.entry.id }) else { return false }
        return request == resolve(entry)
    }

    func validate() {
        if request != nil, !isCurrent { cancel() }
    }

    func leave(_ id: String, on model: WindowDeckModel) {
        if self.model === model, request?.entry.id == id { cancel() }
    }

    func cancel() {
        task?.cancel()
        task = nil
        request = nil
        if model?.hover != nil { model?.hover = nil }
        model = nil
    }
}

/// Keep each grid slot fixed. The preview borrows from the facing edge of
/// each immediate neighbor in its own column. Its original hit area stays
/// inside the enlarged card and the scroll view's content size never changes.
struct WindowDeckHoverCell: Equatable {
    let height: CGFloat
    let offset: CGFloat

    init(index: Int, hovered: Int?, count: Int, columns: Int, row: CGFloat, rail: Bool, viewport: CGRect? = nil) {
        let share: CGFloat = rail ? 10 : 12
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        if let hovered {
            if index == hovered {
                if count == 1 { top = 6; bottom = 6 }
                if index >= columns { top = share }
                if index + columns < count { bottom = share }
                // Coordinates are relative to the unchanged slot. A scrolled
                // middle row can be flush against either viewport edge.
                if count > 1, let viewport {
                    top = min(top, max(0, -viewport.minY))
                    bottom = min(bottom, max(0, viewport.maxY - row))
                }
            } else if index == hovered - columns {
                bottom = -share
            } else if index == hovered + columns {
                top = -share
            }
        }
        height = row + top + bottom
        offset = (bottom - top) / 2
    }
}
