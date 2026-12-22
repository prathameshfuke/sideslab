// Draws the app icon and the disk image background, so no image files live in the repo.
// Usage: artwork <output folder>
import AppKit
import SwiftUI

@main
struct Artwork {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        let iconset = out.appendingPathComponent("SideSlab.iconset")
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try png(CGSize(width: size, height: size), scale: scale, to: iconset.appendingPathComponent(name)) { icon($0, size: CGFloat(size)) }
            }
        }
        try png(CGSize(width: 512, height: 512), scale: 2, to: out.appendingPathComponent("logo.png")) { icon($0, size: 512) }
        for scale in [1, 2] {
            let name = scale == 1 ? "background.png" : "background@2x.png"
            try png(CGSize(width: 600, height: 400), scale: scale, to: out.appendingPathComponent(name), draw: background)
        }
    }

    /// An S cut from a slab by two of the app's own notches, one from each side.
    static func icon(_ c: CGContext, size: CGFloat) {
        c.scaleBy(x: size / 1024, y: size / 1024)
        let tile = Path(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerRadius: 186, style: .continuous)
        c.addPath(tile.cgPath)
        c.setFillColor(.black)
        c.fillPath()

        let slab = CGRect(x: 292, y: 252, width: 440, height: 520)
        c.saveGState()
        c.addPath(Path(roundedRect: slab, cornerRadius: 118, style: .continuous).cgPath)
        c.setFillColor(.white)
        c.fillPath()
        c.setFillColor(.black)
        let bar: CGFloat = 104, gap = (slab.height - 3 * bar) / 2
        for (side, y) in [(Side.right, slab.minY + bar), (.left, slab.minY + 2 * bar + gap)] {
            let row = CGRect(x: slab.minX - 1, y: y, width: slab.width + 2, height: gap)
            c.addPath(notch(side, in: row).cgPath)
            c.fillPath()
        }
        c.restoreGState()
    }

    /// The notch from the app at a size where its flared corners still read.
    static func notch(_ side: Side, in row: CGRect) -> Path {
        let unit: CGFloat = 2.4
        let small = CGRect(x: 0, y: 0, width: row.width / unit, height: 400)
        let shape = NotchShape(side: side, progress: 1, spread: 1, length: row.height / unit, depth: 318 / unit)
        return shape.path(in: small).applying(
            CGAffineTransform(translationX: row.minX, y: row.midY - 200 * unit).scaledBy(x: unit, y: unit))
    }

    static func background(_ c: CGContext) {
        c.setFillColor(CGColor(gray: 0.96, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        text("Drag SideSlab to Applications", size: 20, weight: .semibold, y: 48)
        text("Then open it from Applications.", size: 13, weight: .regular, y: 78)
        c.setStrokeColor(CGColor(gray: 0.55, alpha: 1))
        c.setLineWidth(5)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.addLines(between: [CGPoint(x: 268, y: 215), CGPoint(x: 330, y: 215)])
        c.strokePath()
        c.addLines(between: [CGPoint(x: 314, y: 199), CGPoint(x: 330, y: 215), CGPoint(x: 314, y: 231)])
        c.strokePath()
    }

    static func text(_ string: String, size: CGFloat, weight: NSFont.Weight, y: CGFloat) {
        let line = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: 0.1, alpha: 1),
        ])
        line.draw(at: CGPoint(x: 300 - line.size().width / 2, y: y))
    }

    static func png(_ size: CGSize, scale: Int, to url: URL, draw: (CGContext) -> Void) throws {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let base = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        base.translateBy(x: 0, y: CGFloat(rep.pixelsHigh))
        base.scaleBy(x: CGFloat(scale), y: CGFloat(-scale))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: base, flipped: true)
        draw(base)
        rep.size = size
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
