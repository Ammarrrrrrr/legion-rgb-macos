// Draws the 1024 px app icon: a dark tile with a keyboard lit in four zones.
// Usage: make-icon OUTPUT.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

// Tile on the macOS icon grid (824 px with a ~185 px corner).
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let background = CGGradient(colorsSpace: space, colors: [rgb(0.13, 0.14, 0.18), rgb(0.04, 0.045, 0.06)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
ctx.restoreGState()

// Zone colors, left to right.
let zones: [(Double, Double, Double)] = [(1.0, 0.12, 0.30), (1.0, 0.45, 0.05), (0.05, 0.70, 1.0), (0.60, 0.20, 1.0)]

func zoneColor(at x: Double) -> CGColor {
    // x in 0...1 across the keyboard; blend between neighbouring zone colors.
    let position = min(max(x, 0), 0.999) * 3
    let i = Int(position), t = position - Double(i)
    let a = zones[i], b = zones[min(i + 1, 3)]
    return rgb(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
}

// Five rows of keys; the last row has a space bar.
let left = 196.0, right = 828.0, top = 690.0, keyHeight = 70.0, gap = 18.0
let rows: [[Double]] = [
    Array(repeating: 1, count: 10),
    [1.5] + Array(repeating: 1, count: 8) + [1.5],
    [1.8] + Array(repeating: 1, count: 7) + [2.2],
    [2.4] + Array(repeating: 1, count: 6) + [2.6],
    [1.3, 1.3, 5.6, 1.3, 1.3],
]
for (r, widths) in rows.enumerated() {
    let total = widths.reduce(0, +)
    let unit = (right - left - gap * Double(widths.count - 1)) / total
    var x = left
    let y = top - Double(r) * (keyHeight + gap)
    for w in widths {
        let rect = CGRect(x: x, y: y, width: unit * w, height: keyHeight)
        let color = zoneColor(at: (rect.midX - left) / (right - left))
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 34, color: color)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil))
        ctx.setFillColor(color)
        ctx.fillPath()
        ctx.restoreGState()
        x += unit * w + gap
    }
}

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
CGImageDestinationFinalize(destination)
