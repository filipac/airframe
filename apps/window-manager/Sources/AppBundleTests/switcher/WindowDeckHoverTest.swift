@testable import AppBundle
import AppKit
import Testing

@MainActor
struct WindowDeckHoverTest {
    /// All tests use a 2×2 synthetic image. No AX lookup or capture permission checks.
    @MainActor private final class Probe {
        var native: CGWindowID? = 40
        var captured: [String] = []
        var eligible = true
        var allowed = true
        var duringCapture: (() -> Void)?
        let image = unsafe CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        lazy var hover = WindowDeckHover(
            resolve: { [unowned self] entry in .init(entry: entry, native: self.native) },
            capture: { [unowned self] request in
                self.captured.append(request.entry.id)
                self.duringCapture?()
                return self.allowed ? self.image : nil
            }
        )

        @discardableResult
        func start(_ model: WindowDeckModel, ms: Int = 1) -> Task<Void, Never>? {
            hover.enter(model.selection ?? "", on: model, delayMS: ms) { [unowned self] in self.eligible }
        }
    }

    private func entry(_ id: String, app: Bool = false, desk: String = "Home") -> WindowDeckEntry {
        .init(id: id, title: "Test", applicationName: "Example", bundleID: "test.example", pid: 97,
              workspace: "Z", group: nil, displayName: "Display", isApp: app, isFocused: id == "A",
              isParked: false, windowID: app ? nil : (id == "A" ? 11 : 22), desk: desk, windowless: app)
    }

    private func panel() -> WindowDeckModel {
        WindowDeckModel(isRail: false, displayName: "Display", entries: [entry("A"), entry("B"), entry("C", app: true)], selection: "A")
    }

    @Test func noCaptureForDisabledShortOrAppOnlyHovers() async {
        let p = Probe(), model = panel()
        #expect(p.start(model, ms: 0) == nil)
        let dwell = p.start(model, ms: 450)
        p.hover.leave("A", on: model)
        await dwell?.value
        model.selection = "C"
        #expect(p.start(model) == nil)
        model.selection = "A"
        p.native = nil
        #expect(p.start(model) == nil)
        #expect(p.captured.isEmpty && model.hover == nil)
    }

    @Test func oneCaptureForContinuousMovementAndClickRemainsAvailable() async {
        let p = Probe(), model = panel()
        var activated: String?
        model.onActivate = { activated = $0 }
        let dwell = p.start(model)
        for _ in 0..<18 { #expect(p.start(model) == nil) }
        await dwell?.value
        #expect(model.hover?.entry.id == "A" && model.hover?.image === p.image)
        #expect(p.start(model) == nil)
        #expect(p.captured == ["A"])
        #expect(activated == nil && model.selection == "A")
        model.activate(id: "A")
        #expect(activated == "A")
        p.hover.leave("A", on: model)
        #expect(model.hover == nil)
    }

    @Test func keyboardScrollOrFullSizePeekCanCancelWithoutChangingSelection() async {
        let p = Probe(), model = panel()
        let dwell = p.start(model)
        p.eligible = false
        await dwell?.value
        #expect(p.captured.isEmpty && model.hover == nil)
        p.hover.cancel()
        p.eligible = true
        p.duringCapture = { [weak p] in p?.hover.cancel() }
        await p.start(model)?.value
        #expect(p.captured == ["A"] && model.hover == nil && model.selection == "A")
    }

    @Test func movingAcrossDisplaysIgnoresDelayedLeaveFromPreviousPanel() async {
        let p = Probe(), first = panel(), second = panel()
        let earlier = p.start(first, ms: 450)
        let current = p.start(second)
        p.hover.leave("A", on: first)
        await earlier?.value
        await current?.value
        #expect(p.captured == ["A"] && first.hover == nil && second.hover?.entry.id == "A")
        first.selection = "B"
        await p.start(first)?.value
        #expect(first.hover?.entry.id == "B" && second.hover == nil)
    }

    @Test func recycledIDsAndSelectionsCannotReceiveStaleFrames() async {
        let p = Probe(), model = panel()
        p.duringCapture = { [weak p] in p?.native = 81 }
        await p.start(model)?.value
        #expect(model.hover == nil)
        p.hover.validate()
        p.duringCapture = { model.selection = "B" }
        await p.start(model)?.value
        #expect(model.hover == nil)
        p.duringCapture = nil
        await p.start(model)?.value
        #expect(model.hover?.entry.id == "B")
        model.entries = [entry("B", desk: "Work")]
        p.hover.validate()
        #expect(model.hover == nil)
    }

    @Test func deniedCaptureDoesNotFlashCardsOrRetryOnPointerJitter() async {
        let p = Probe(), model = panel()
        p.allowed = false
        await p.start(model)?.value
        #expect(model.hover == nil && model.selection == "A")
        #expect(p.start(model) == nil)
        #expect(p.captured == ["A"])
    }

    @Test func previewUsesASmallAspectFitFrame() {
        #expect(WindowDeckPeekRequest.pixels(for: CGSize(width: 3840, height: 2160), scale: 2, maxPixels: 384) ==
                CGSize(width: 384, height: 216))
        #expect(WindowDeckPeekRequest.pixels(for: CGSize(width: 1440, height: 2560), scale: 2, maxPixels: 384) ==
                CGSize(width: 216, height: 384))
    }

    @Test func scrolledRowsUseOnlyTheSpaceAvailableInsideTheViewport() {
        let top = WindowDeckHoverCell(index: 5, hovered: 5, count: 15, columns: 1, row: 66, rail: false,
                                      viewport: CGRect(x: 0, y: 0, width: 540, height: 300))
        let bottom = WindowDeckHoverCell(index: 5, hovered: 5, count: 15, columns: 1, row: 66, rail: false,
                                         viewport: CGRect(x: 0, y: -234, width: 540, height: 300))
        #expect(top.height == 78 && top.offset == 6)
        #expect(bottom.height == 78 && bottom.offset == -6)
    }

    @Test func expandedCardsKeepThePointerInsideAndLeaveOtherColumnsFixed() {
        for (columns, count, rail) in [(1, 1, false), (1, 4, true), (2, 7, false), (2, 12, false)] {
            let row: CGFloat = rail ? 58 : 66
            for hovered in 0..<count {
                var totals = Array(repeating: CGFloat(0), count: columns)
                for index in 0..<count {
                    let cell = WindowDeckHoverCell(index: index, hovered: hovered, count: count,
                                                   columns: columns, row: row, rail: rail)
                    totals[index % columns] += cell.height - row
                    if index == hovered {
                        #expect(cell.height > row)
                        #expect(cell.offset - cell.height / 2 <= -row / 2)
                        #expect(cell.offset + cell.height / 2 >= row / 2)
                    } else if abs(index - hovered) == columns {
                        #expect(cell.height >= (rail ? 48 : 54))
                    } else {
                        #expect(cell.height == row && cell.offset == 0)
                    }
                }
                if count > 1 { #expect(totals.allSatisfy { $0 == 0 }) }
            }
        }
    }
}
