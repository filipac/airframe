@testable import AppBundle
import AppKit
import Common
import Testing

@Suite
struct AirframeEffectsTest {
    private let screen = CGRect(x: -3840, y: -120, width: 3840, height: 2160)

    @Test func ordinarySwapsHaveAPathButCrossDisplayMovesNeverFlyAcrossOtherMonitors() throws {
        let animation = FrameTransition(kind: .reflow, settings: .init())
        let old = CGRect(x: -3833, y: 7, width: 1800, height: 1920)
        let next = CGRect(x: -1810, y: 7, width: 1800, height: 1920)
        #expect(!old.intersects(next))
        #expect(animation.origin(previous: old, target: next, display: screen) == old)
        #expect(animation.origin(previous: nil, target: next, display: screen) == nil)
        #expect(animation.origin(previous: next, target: next, display: screen) == nil)
        let horizontal = try #require(animation.origin(previous: old.offsetBy(dx: 3840, dy: 0), target: next, display: screen))
        let vertical = try #require(animation.origin(previous: next.offsetBy(dx: 0, dy: 2160), target: next, display: screen))
        #expect(next.contains(horizontal) && next.contains(vertical))
        #expect(horizontal.width < next.width && horizontal.maxX == next.maxX)
        #expect(vertical.height < next.height && vertical.maxY == next.maxY)
        #expect(animation.origin(previous: next, target: next.offsetBy(dx: 3840, dy: 0), display: screen) == nil)
    }

    @Test func droppingATallWindowStartsAtItsActualReleaseFrame() throws {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let release = CGRect(x: 686, y: 640, width: 932, height: 1014)
        let tile = CGRect(x: 968, y: 548, width: 932, height: 512)
        let animation = FrameTransition(kind: .reflow, settings: .init())
        #expect(!display.contains(CGPoint(x: release.midX, y: release.midY)))
        #expect(animation.origin(previous: release, target: tile, display: display, fromDrag: true) == release)
        let otherWindow = try #require(animation.origin(previous: release, target: tile, display: display))
        #expect(tile.contains(otherWindow))
        let outside = release.offsetBy(dx: 1920, dy: 0)
        let edge = try #require(animation.origin(previous: outside, target: tile, display: display, fromDrag: true))
        #expect(tile.contains(edge))
        let off = FrameTransition(kind: .reflow, settings: EffectsConfig(motion: .none))
        #expect(off.origin(previous: release, target: tile, display: display, fromDrag: true) == nil)
    }

    @Test func disabledMotionSuppressesBothReflowAndIncomingEdges() {
        for kind in [FrameTransition.Kind.reflow, .expand, .restore, .reveal(horizontal: false, forward: true)] {
            for settings in [EffectsConfig(enabled: false), EffectsConfig(motion: .none)] {
                let animation = FrameTransition(kind: kind, settings: settings)
                #expect(animation.origin(previous: screen.insetBy(dx: 100, dy: 50), target: screen, display: screen) == nil)
            }
        }
    }

    @Test func springsAndEasingUseMultipleBoundedStepsWithExactEndpoints() {
        let previous = CGRect(x: 8, y: 33, width: 1892, height: 2070)
        let target = CGRect(x: 8, y: 33, width: 1992, height: 2070)
        for motion in [EffectsConfig.Motion.easeOut, .spring] {
            var settings = EffectsConfig()
            settings.motion = motion
            let animation = FrameTransition(kind: .reflow, settings: settings)
            let frames = (0...12).map { animation.frame(from: previous, to: target, at: Double($0) / 12) }
            #expect(frames.first == previous && frames.last == target)
            #expect(Set(frames.map(\.width)).count >= 8)
            #expect(frames.map(\.width) == frames.map(\.width).sorted())
            #expect(frames.allSatisfy { $0.minX == previous.minX && $0.height == previous.height })
            let interrupted = frames[3]
            let reverse = animation.frame(from: interrupted, to: previous, at: 0.1)
            #expect(reverse.width <= interrupted.width && reverse.width > previous.width)
        }
    }

    @Test func aRevealedGroupStartsInsideItsDisplayEvenIfPreviouslyParked() throws {
        for forward in [true, false] {
            let animation = FrameTransition(kind: .reveal(horizontal: true, forward: forward), settings: .init())
            let initial = try #require(animation.origin(previous: nil, target: screen))
            #expect(screen.contains(initial) && initial.width < screen.width)
            #expect(initial.height == screen.height)
            #expect(animation.frame(from: initial, to: screen, at: 1) == screen)
        }
    }

    @Test func correctOnlySmallRefusedReductionsAtTheEndOfAResize() {
        let target = CGSize(width: 3792, height: 701)
        #expect(FrameRequest.settlingSize(actual: .init(width: 3792, height: 721), target: target) ==
                CGSize(width: 3792, height: 677))
        for actual in [target, .init(width: 3792, height: 700), .init(width: 3792, height: 701.5),
                       .init(width: 3792, height: 850), .init(width: 3900, height: 701)] {
            #expect(FrameRequest.settlingSize(actual: actual, target: target) == nil)
        }
    }

    @Test func smallTabPopOutOverrunsNeedClearanceEvenWhenTheCornerIsInside() {
        let target = CGSize(width: 1272, height: 2118)
        // x=2561 on a 3840-point display. A 13-point overrun crossed the edge,
        // but even one extra point could stick with the entire frame on screen.
        for delta in [1, 5, 7, 13, 16, 23, 32] as [CGFloat] {
            let actual = CGSize(width: target.width + delta, height: target.height)
            #expect(FrameRequest.settlingSize(actual: actual, target: target) ==
                    CGSize(width: 1248, height: target.height))
        }
        #expect(FrameRequest.settlingSize(actual: .init(width: 1278, height: 2126), target: target) ==
                CGSize(width: 1248, height: 2094))
        #expect(FrameRequest.settlingSize(actual: .init(width: 1250, height: 2126), target: target) ==
                CGSize(width: 1272, height: 2094))
        #expect(FrameRequest.settlingSize(actual: .init(width: 32, height: 32), target: .init(width: 30, height: 30)) == nil)
    }

    @Test func settleRightEdgeOverrunsAndAvoidDisplayQueriesOnMatchingFrames() {
        let target = CGSize(width: 1914, height: 2118)
        let actual = CGSize(width: 1936, height: 2118)
        let origin = Point(x: 1919, y: 37)
        let screen = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        #expect(FrameRequest.settlingOrigin(at: origin, actual: actual, target: target, displayAt: { _ in screen }) ==
                Point(x: 1902, y: 37))
        for x in [0, 100, 1934] as [CGFloat] {
            #expect(FrameRequest.settlingOrigin(at: Point(x: x, y: 37), actual: actual, target: target,
                                                displayAt: { _ in screen }) == nil)
        }
        for size in [target, .init(width: 1914.5, height: target.height), .init(width: 1900, height: 2100)] {
            let result = FrameRequest.settlingOrigin(at: origin, actual: size, target: target) { _ in
                Issue.record("Unnecessary display query")
                return nil
            }
            #expect(result == nil)
        }
    }

    @Test func releasedWindowRecoversAtTheBottomAndRightSeamsOfA4KDisplay() {
        let display = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        // The lower monitor ends at x=2938 and the Retina monitor at y=1701.
        // In each case AX accepted the target origin but kept the wrong size.
        let cases: [(CGRect, CGSize, CGPoint)] = [
            (CGRect(x: 7, y: 1100, width: 3826, height: 1055), CGSize(width: 2931, height: 1194), CGPoint(x: 7, y: 964)),
            (CGRect(x: 1924, y: 37, width: 1909, height: 2118), CGSize(width: 1988, height: 1664), CGPoint(x: 1850, y: 37)),
            (CGRect(x: 1924, y: 1100, width: 1909, height: 1055), CGSize(width: 1418, height: 1125), CGPoint(x: 1924, y: 1033)),
            (CGRect(x: 1924, y: 1100, width: 1909, height: 1055), CGSize(width: 2040, height: 1360), CGPoint(x: 1798, y: 798)),
        ]
        for (frame, actual, safe) in cases {
            for offset in [CGPoint.zero, CGPoint(x: -3840, y: -1080)] {
                let area = display.offsetBy(dx: offset.x, dy: offset.y)
                let tile = frame.offsetBy(dx: offset.x, dy: offset.y)
                let inside = FrameRequest.settlingOrigin(at: tile.origin.asMyPoint, actual: actual, target: tile.size) {
                    #expect(area.contains($0))
                    return area
                }
                #expect(inside == Point(x: safe.x + offset.x, y: safe.y + offset.y))
                if let inside { #expect(area.contains(CGRect(origin: inside.asCGPoint, size: actual))) }
            }
        }
    }

    @Test func noTemporaryMoveForAnExactOrConstrainedInteriorDrop() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let size = CGSize(width: 800, height: 500)
        for actual in [size, CGSize(width: 800.5, height: 500.5), CGSize(width: 680, height: 411)] {
            let inside = FrameRequest.settlingOrigin(at: Point(x: 1120, y: 580), actual: actual, target: size) { _ in
                Issue.record("Matching or undersized windows need no display lookup")
                return nil
            }
            #expect(inside == nil)
        }
        let large = CGSize(width: 920, height: 650)
        for origin in [Point(x: 0, y: 28), Point(x: 1121, y: 580)] {
            #expect(FrameRequest.settlingOrigin(at: origin, actual: large, target: size, displayAt: { _ in display }) == nil)
        }
        #expect(FrameRequest.settlingOrigin(at: Point(x: 1120, y: 580), actual: large, target: size, displayAt: { _ in nil }) == nil)
    }

    @Test func restoringASpaceComparesActualGeometryEvenAfterClearingTheFrameCache() {
        let target = Rect(topLeftX: -3812, topLeftY: 23, width: 1892, height: 1900)
        let request = FrameRequest(native: 7, topLeft: target.topLeftCorner, size: target.size)
        #expect(request.policy(previous: nil, verifyCurrent: true) == .verify)
        #expect(request.matches(target))
        #expect(request.matches(.init(topLeftX: -3812.5, topLeftY: 23.5, width: 1892, height: 1900)))
        #expect(!request.matches(.init(topLeftX: -3812, topLeftY: 23, width: 1840, height: 1900)))
        #expect(request.policy(previous: request, verifyCurrent: true) == .verify)
        #expect(request.policy(previous: nil, verifyCurrent: false) == .write)
        #expect(request.policy(previous: request, verifyCurrent: false) == .skip)
        var stale = request
        stale.invalidated = true
        #expect(request.policy(previous: stale, verifyCurrent: false) == .verify)
    }

    @Test func fractionalEdgesPreserveTheGapAfterAccessibilityRounding() {
        let left = Rect(topLeftX: 8, topLeftY: 23, width: 1892.5, height: 1890).alignedForAccessibility
        let right = Rect(topLeftX: 1907.5, topLeftY: 23, width: 1892.5, height: 1890).alignedForAccessibility
        #expect(left.width == 1893 && right.width == 1892)
        #expect(right.minX - left.maxX == 7)
        let request = FrameRequest(native: 4, topLeft: left.topLeftCorner, size: left.size)
        #expect(request.matches(left) && !request.matches(right))
        #expect(!request.sameTarget(.init(native: 5, topLeft: left.topLeftCorner, size: left.size)))
        #expect(request.matches(.init(topLeftX: 8.5, topLeftY: 23, width: 1892.5, height: 1890)))
    }

    @Test func centerFocusAdaptsToThePanelAndKeepsAsymmetricInsets() {
        let settings = CenterFocusConfig()
        let visible = Rect(topLeftX: -3811, topLeftY: -120, width: 3792, height: 2114)
        let actual = settings.frame(available: visible, displayWidth: 3840, builtIn: false)
        #expect(actual.width == 2275 && actual.height == 1268)
        #expect(abs(actual.center.x - visible.center.x) <= 0.5)
        #expect(abs(actual.center.y - visible.center.y) <= 0.5)
        let retina = settings.frame(available: visible, displayWidth: 3840, builtIn: true)
        #expect(retina.width == 3412 && retina.height == 1902)
        let laptop = Rect(topLeftX: 11, topLeftY: 8, width: 1900, height: 1000)
        #expect(settings.frame(available: laptop, displayWidth: 1920, builtIn: false).width == 1710)
        #expect(settings.frame(available: laptop, displayWidth: 1921, builtIn: false).width == 1140)
    }

    @Test func addingTabBarCanRecoverARefusedHeightAtBottomOfDisplay() {
        let target = CGSize(width: 1893, height: 2080)
        let actual = CGSize(width: target.width, height: 2114)
        for screen in [CGRect(x: 0, y: 0, width: 3840, height: 2160),
                       CGRect(x: -3840, y: -640, width: 3840, height: 2160)] {
            let origin = Point(x: screen.minX + 8, y: screen.minY + 72)
            let inside = FrameRequest.settlingOrigin(at: origin, actual: actual, target: target) { _ in screen }
            #expect(inside == Point(x: origin.x, y: origin.y - 28))
            let interior = Point(x: origin.x, y: screen.minY + 38)
            #expect(FrameRequest.settlingOrigin(at: interior, actual: actual, target: target, displayAt: { _ in screen }) == nil)
        }
    }

    @Test func groupZoomAndRestoreRecoverWhenTheLowerTileCatchesOnAnotherDisplay() throws {
        // Recorded AppKit frames with a screen below the 4K monitor ending
        // at x=2938. The window can latch there in either direction.
        let display = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        let zoom = CGRect(x: 7, y: 1100, width: 3826, height: 1055)
        let split = CGRect(x: 1924, y: 1100, width: 1909, height: 1055)
        let tab = CGRect(x: 1924, y: 71, width: 1909, height: 2084)
        for (frame, actual) in [
            (zoom, CGSize(width: 2931, height: 1084)),
            (split, CGSize(width: 2931, height: 1084)),
            (split, CGSize(width: 1899, height: 1084)),
            (tab, CGSize(width: 1935, height: 2078)),
            (split, CGSize(width: 2000, height: 1055)),
            (split, CGSize(width: 1936, height: 1020)),
        ] {
            let inside = try #require(FrameRequest.settlingOrigin(at: frame.origin.asMyPoint, actual: actual,
                                                                  target: frame.size) { _ in display })
            let before = CGRect(origin: inside.asCGPoint, size: actual)
            let after = CGRect(origin: inside.asCGPoint, size: frame.size)
            #expect(display.contains(before) && display.contains(after))
            #expect(before.maxX < display.maxX && before.maxY < display.maxY)
            #expect(FrameRequest.settlingOrigin(at: inside, actual: actual, target: frame.size, displayAt: { _ in display }) == nil)
        }
    }
}
