@testable import AppBundle
import AppKit
import Testing

struct AgentTerminalBorderTest {
    private let screen = CGRect(x: -1920, y: -300, width: 1920, height: 1080)

    @Test func followsEveryZoomFrameIncludingDisplaysAboveThePrimary() throws {
        let target = AgentTerminalGeometry().target(on: screen, settings: .init())
        for step in 0...12 {
            let frame = AgentTerminalGeometry.zoom(target, progress: Double(step) / 12)
            let layout = try #require(AgentTerminalBorderLayout(around: frame, in: screen, primaryHeight: 2160, padding: 48))
            #expect(layout.panel.insetBy(dx: 48, dy: 48) == CGRect(x: frame.minX, y: 2160 - frame.maxY,
                                                                   width: frame.width, height: frame.height))
            #expect(layout.layer.origin == .zero)
            #expect(layout.layer.size == layout.panel.size)
        }
    }

    @Test func clipsAtPhysicalEdgesWithoutStretchingOrMovingTheBorder() throws {
        for rect in [screen, CGRect(x: -1915, y: -288, width: 860, height: 730),
                     CGRect(x: -780, y: 200, width: 780, height: 580)] {
            let layout = try #require(AgentTerminalBorderLayout(around: rect, in: screen, primaryHeight: 2160, padding: 48))
            let display = CGRect(x: screen.minX, y: 2160 - screen.maxY, width: screen.width, height: screen.height)
            #expect(display.contains(layout.panel))
            let inner = layout.layer.offsetBy(dx: layout.panel.minX, dy: layout.panel.minY).insetBy(dx: 48, dy: 48)
            #expect(inner == CGRect(x: rect.minX, y: 2160 - rect.maxY, width: rect.width, height: rect.height))
        }
        let other = CGRect(x: 0, y: 30, width: 880, height: 720)
        #expect(AgentTerminalBorderLayout(around: other, in: screen, primaryHeight: 2160, padding: 48) == nil)
        #expect(AgentTerminalBorderLayout(around: screen, in: screen, primaryHeight: 2160, padding: 0) == nil)
    }

    @Test(arguments: [1, 2])
    func templateHasClearInteriorSolidOutlineAndSoftShadow(scale: Int) throws {
        let style = AgentTerminalBorderStyle(settings: .init(), tint: .cyan, scale: CGFloat(scale))
        let image = try #require(style.image())
        let pixels = NSBitmapImageRep(cgImage: image)
        let y = image.height / 2
        let edge = Int(style.padding) * scale
        #expect(image.width == Int(style.side) * scale)
        #expect(style.center.midX == 0.5 && style.center.midY == 0.5)
        for x in edge..<(image.width - edge) {
            #expect(pixels.colorAt(x: x, y: y)?.alphaComponent == 0)
        }
        for x in (edge - 4 * scale)..<edge {
            let color = try #require(pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
            #expect(color.alphaComponent == 1 && color.greenComponent > 0.9 && color.redComponent < 0.1)
        }
        let near = try #require(pixels.colorAt(x: edge - 6 * scale, y: y)?.alphaComponent)
        let far = try #require(pixels.colorAt(x: edge - 24 * scale, y: y)?.alphaComponent)
        #expect(near > far && near <= 0.45 && far >= 0)
    }

    @Test func stretchingToDisplaySizeLeavesTheCenterAndBorderAtTheirOriginalThickness() throws {
        let style = AgentTerminalBorderStyle(settings: .init(), tint: .cyan, scale: 2)
        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: 1060, height: 648)
        style.apply(to: layer)
        let rep = try #require(unsafe NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1060, pixelsHigh: 648,
                                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        layer.render(in: ctx.cgContext)
        #expect(rep.colorAt(x: 530, y: 324)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 49, y: 110)?.alphaComponent == 0)
        #expect(rep.colorAt(x: 46, y: 324)?.alphaComponent == 1)
        #expect(rep.colorAt(x: 1014, y: 324)?.alphaComponent == 1)
        #expect(rep.colorAt(x: 530, y: 46)?.alphaComponent == 1)
        #expect(rep.colorAt(x: 530, y: 602)?.alphaComponent == 1)
    }

    @Test func eitherEffectWorksIndependentlyAndBothOffSkipDrawing() throws {
        let border = AgentTerminalBorderStyle(settings: .init(shadowOpacity: 0), tint: .cyan, scale: 2)
        #expect(border.padding == 4)
        let pixels = try NSBitmapImageRep(cgImage: #require(border.image()))
        #expect(pixels.colorAt(x: 3, y: pixels.pixelsHigh / 2)?.alphaComponent == 1)
        #expect(pixels.colorAt(x: 9, y: pixels.pixelsHigh / 2)?.alphaComponent == 0)
        let shadow = AgentTerminalBorderStyle(settings: .init(borderWidth: 0), tint: .cyan, scale: 2)
        let shaded = try NSBitmapImageRep(cgImage: #require(shadow.image()))
        let pixel = try #require(shaded.colorAt(x: Int(shadow.padding * 2) - 2, y: shaded.pixelsHigh / 2))
        #expect(pixel.alphaComponent > 0 && pixel.alphaComponent < 0.5)
        let off = AgentTerminalBorderStyle(settings: .init(borderWidth: 0, shadowOpacity: 0), tint: .cyan, scale: 2)
        #expect(!off.enabled && off.image() == nil)
    }
}
