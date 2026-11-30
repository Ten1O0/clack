import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func color(_ rgb: UInt32) -> CGColor {
    CGColor(
        red: CGFloat(rgb >> 16 & 255) / 255,
        green: CGFloat(rgb >> 8 & 255) / 255,
        blue: CGFloat(rgb & 255) / 255,
        alpha: 1
    )
}

func path(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func makeIcon(size: Int) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)

    func fill(_ shape: CGPath, _ rgb: UInt32) {
        context.setFillColor(color(rgb))
        context.addPath(shape)
        context.fillPath()
    }

    func gradient(_ shape: CGPath, _ top: UInt32, _ bottom: UInt32, from: CGFloat, to: CGFloat) {
        context.saveGState()
        context.addPath(shape)
        context.clip()
        let colors = [color(top), color(bottom)] as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: from), end: CGPoint(x: 512, y: to), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    gradient(path(100, 100, 824, 824, 190), 0x264E4E, 0x142C32, from: 924, to: 100)
    fill(path(265, 224, 494, 510, 107), 0x102628)
    gradient(path(280, 256, 464, 478, 96), 0x68B3A3, 0x327F74, from: 734, to: 256)
    gradient(path(307, 349, 410, 405, 86), 0xCBF3DE, 0x93D4BC, from: 754, to: 349)
    fill(path(406, 595, 212, 36, 18), 0x366C66)
    fill(path(494, 467, 36, 141, 18), 0x366C66)

    return context.makeImage()!
}

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let url = destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, makeIcon(size: size * scale), nil)
        precondition(CGImageDestinationFinalize(output), "No se pudo guardar el icono.")
    }
}
