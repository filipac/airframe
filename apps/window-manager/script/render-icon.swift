// Render the three facets of the Airframe mark at each native icon size.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func render(_ pixels: Int, to destination: URL) {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    let tile = CGRect(x: 96, y: 96, width: 832, height: 832)
    let path = CGPath(roundedRect: tile, cornerWidth: 188, cornerHeight: 188, transform: nil)

    func fill(_ shape: CGPath, _ color: CGColor) {
        context.addPath(shape)
        context.setFillColor(color)
        context.fillPath()
    }

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 20 * scale,
                      color: CGColor(gray: 0, alpha: 0.25))
    fill(path, CGColor(gray: 1, alpha: 1))
    context.restoreGState()
    context.addPath(path)
    context.clip()
    let gradient = CGGradient(
        colorSpace: space,
        colorComponents: [0.51, 0.46, 1, 1, 0.30, 0.21, 0.82, 1, 0.16, 0.11, 0.57, 1],
        locations: [0, 0.57, 1], count: 3
    )!
    context.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 928), end: CGPoint(x: 700, y: 96),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.addPath(path)
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.2))
    context.setLineWidth(10)
    context.strokePath()

    func facet(_ points: [(CGFloat, CGFloat)], color: CGColor) {
        let triangle = CGMutablePath()
        triangle.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        triangle.closeSubpath()
        fill(triangle, color)
    }

    context.setShadow(offset: CGSize(width: 0, height: -8 * scale), blur: 13 * scale,
                      color: CGColor(gray: 0, alpha: 0.17))
    let white = CGColor(gray: 1, alpha: 1)
    facet([(216, 276), (482, 770), (546, 770), (534, 632), (354, 276)], color: white)
    facet([(582, 614), (812, 276), (657, 276), (518, 488)], color: white)
    facet([(407, 276), (497, 446), (607, 276)], color: CGColor(red: 0.74, green: 0.72, blue: 1, alpha: 1))

    let file = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(file), "Cannot write \(destination.path)")
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        render(size * scale, to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
