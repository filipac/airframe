import AppKit
import Common
import Foundation
import os

let signposter = OSSignposter(subsystem: aeroSpaceAppId, category: .pointsOfInterest)

let myPid = NSRunningApplication.current.processIdentifier
let lockScreenAppBundleId = "com.apple.loginwindow"

// Do not run Swift synchronously in a POSIX signal handler.
@MainActor private var terminationSignals: [any DispatchSourceSignal] = []

@MainActor
func interceptTermination(_ number: Int32) {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        MainActor.assumeIsolated {
            terminationHandler?.beforeTermination()
            exit(0)
        }
    }
    source.resume()
    terminationSignals.append(source)
}

@MainActor
func initTerminationHandler() {
    unsafe _terminationHandler = AppServerTerminationHandler()
}

private struct AppServerTerminationHandler: TerminationHandler {
    @MainActor
    func beforeTermination() {
        guard !serverArgs.isReadOnly, TrayMenuModel.shared.isEnabled else { return }
        WindowDeck.shared.dismiss()
        AgentTerminal.shared.shutdown()
        let restoration = WindowRestoration.current
        for window in DeskActions.allWindows {
            guard let frame = restoration.frame(for: window, current: window.macApp.getAxRectForTermination(window.windowId)) else {
                continue
            }
            window.macApp.setAxFrameForTermination(window.windowId, frame.topLeftCorner, frame.size)
        }
    }
}

/// Termination can run after a partial tree update. Restore from the window's
/// own state without walking the parent tree or activating another desk.
struct WindowRestoration {
    private let displays: [Rect]

    @MainActor static var current: Self {
        Self(visibleFrames: globalUnsortedMonitorInfos.map(\.visibleRect))
    }

    init(visibleFrames: [Rect]) {
        displays = visibleFrames.filter(\.usableForRestore)
    }

    @MainActor func frame(for window: Window, current: @autoclosure () -> Rect? = nil) -> Rect? {
        guard let main = displays.first,
              window.isHiddenInCorner || window.needsReveal || window.preCenterFocusFrame != nil || window.preFullscreenFrame != nil,
              DeskActions.canRestore(window) else { return nil }
        let saved = [window.pendingFloatingFrame, window.preCenterFocusFrame, window.preFullscreenFrame, window.preParkFrame,
                     window.lastAppliedLayoutPhysicalRect, window.lastFloatingFrame].compactMap { $0 }.filter(\.usableForRestore)
        for frame in saved {
            if let display = displays.first(where: { $0.contains(frame.center) }) {
                // A floating window may intentionally span two adjacent displays.
                let area = frame.width * frame.height
                if displays.count > 1, area.isFinite, displays.reduce(0, { $0 + $1.overlapArea(frame) }) >= area {
                    return frame
                }
                return display.fitting(frame.size, at: frame.topLeftCorner)
            }
        }

        // Reading AX can block for hundreds of milliseconds. Only read it for
        // missing geometry or when every saved frame refers to a detached display.
        let actual = current()
        var target = main
        if let actual, actual.usableForRestore {
            // A parked frame can overlap the correct display by a single pixel.
            var best: CGFloat = 0
            for display in displays {
                let area = display.overlapArea(actual)
                if area > best {
                    best = area
                    target = display
                }
            }
        }
        let size = [saved.first?.size, window.lastFloatingSize, actual?.size]
            .compactMap { $0 }.first(where: \.usableForRestore)
            ?? CGSize(width: target.width * 0.75, height: target.height * 0.75)
        return target.fitting(size, at: nil)
    }
}

private extension CGSize {
    var usableForRestore: Bool { width.isFinite && height.isFinite && width >= 1 && height >= 1 }
}

private extension Rect {
    var usableForRestore: Bool {
        size.usableForRestore && minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
    }

    func overlapArea(_ other: Rect) -> CGFloat {
        let w = max(0, min(maxX, other.maxX) - max(minX, other.minX))
        let h = max(0, min(maxY, other.maxY) - max(minY, other.minY))
        return w * h
    }

}

extension Rect {
    func fitting(_ requested: CGSize, at origin: Point?) -> Rect {
        let w = min(width, requested.width)
        let h = min(height, requested.height)
        let x = origin?.x ?? (center.x - w / 2)
        let y = origin?.y ?? (center.y - h / 2)
        return Rect(topLeftX: max(minX, min(x, maxX - w)), topLeftY: max(minY, min(y, maxY - h)),
                    width: w, height: h)
    }
}

@MainActor
func terminateApp() -> Never {
    NSApplication.shared.terminate(nil)
    die("Unreachable code")
}

extension String {
    func copyToClipboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(self, forType: .string)
    }
}

func - (a: Point, b: Point) -> Point {
    Point(x: a.x - b.x, y: a.y - b.y)
}

func + (a: Point, b: Point) -> Point {
    Point(x: a.x + b.x, y: a.y + b.y)
}

extension Point {
    func distance(toOuterFrame rect: Rect) -> CGFloat {
        // Subtract 1 from maxX/maxY because the right/bottom bounds are
        // exclusive.
        let dx = max(rect.minX - x, 0, x - (rect.maxX - 1))
        let dy = max(rect.minY - y, 0, y - (rect.maxY - 1))
        return Point(x: dx, y: dy).vectorLength
    }

    func coerce(in rect: Rect) -> Point? {
        guard let xRange = rect.minX.until(incl: rect.maxX - 1) else { return nil }
        guard let yRange = rect.minY.until(incl: rect.maxY - 1) else { return nil }
        return Point(x: x.coerce(in: xRange), y: y.coerce(in: yRange))
    }

    func addingXOffset(_ offset: CGFloat) -> Point { Point(x: x + offset, y: y) }
    func addingYOffset(_ offset: CGFloat) -> Point { Point(x: x, y: y + offset) }
    func addingOffset(_ orientation: Orientation, _ offset: CGFloat) -> Point { orientation == .h ? addingXOffset(offset) : addingYOffset(offset) }

    func getProjection(_ orientation: Orientation) -> Double { orientation == .h ? x : y }

    var vectorLength: CGFloat { sqrt(x * x + y * y) }

    var monitorApproximation: MonitorInfo { globalUnsortedMonitorInfos.minByOrDie { distance(toOuterFrame: $0.rect) } }
}

extension CGFloat {
    func div(_ denominator: Int) -> CGFloat? {
        denominator == 0 ? nil : self / CGFloat(denominator)
    }

    func coerce(in range: ClosedRange<CGFloat>) -> CGFloat {
        switch true {
            case self > range.upperBound: range.upperBound
            case self < range.lowerBound: range.lowerBound
            default: self
        }
    }
}

#if DEBUG
    let isDebug = true
#else
    let isDebug = false
#endif

@inlinable
func checkCancellation(_ cm: CancellationMode = .cancellable) throws(CancellationError) {
    if cm == .cancellable && Task.isCancelled {
        throw CancellationError()
    }
}

public enum CancellationMode: Equatable, Sendable {
    case cancellable
    case nonCancellable
}
