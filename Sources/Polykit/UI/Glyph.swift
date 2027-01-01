import AppKit

/// The Polykit mark: a multi-tool opened around one pivot. The same geometry as Brand/logo/shapes.py.
enum Glyph {
    private static let pivot = CGPoint(x: 52, y: 52)

    /// Draws in a 256 × 256 space placed in `rect`. `small` uses three thicker blades, which stay apart at 32 px and below.
    /// The pivot is a real hole unless `pivotColor` fills it.
    static func draw(in rect: CGRect, color: NSColor, pivotColor: NSColor? = nil, small: Bool = false) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 256, y: rect.height / 256)
        func circle(_ r: CGFloat) -> CGRect { CGRect(x: pivot.x - r, y: pivot.y - r, width: r * 2, height: r * 2) }
        let hole = circle(small ? 16 : 13)
        ctx.saveGState()
        ctx.addRect(CGRect(x: -64, y: -64, width: 384, height: 384))
        ctx.addEllipse(in: hole)
        ctx.clip(using: .evenOdd)
        ctx.setFillColor(color.cgColor)
        for blade in blades(small) { ctx.addPath(blade); ctx.fillPath() }
        ctx.fillEllipse(in: circle(small ? 38 : 32))
        ctx.restoreGState()
        if let pivotColor {
            ctx.setFillColor(pivotColor.cgColor)
            ctx.fillEllipse(in: hole)
        }
        ctx.restoreGState()
    }

    private static func blades(_ small: Bool) -> [CGPath] {
        let w: CGFloat = small ? 46 : 38, h = w / 2, l: CGFloat = 188
        func blade(_ degrees: CGFloat, _ tip: [(CGFloat, CGFloat)], _ radius: CGFloat) -> CGPath {
            let path = CGMutablePath()
            let turn = CGAffineTransform(translationX: pivot.x, y: pivot.y).rotated(by: degrees * .pi / 180)
            let points = tip.map { CGPoint(x: $0.0, y: $0.1).applying(turn) }
            let end = CGPoint(x: 24, y: -h).applying(turn)
            path.move(to: CGPoint(x: 24, y: h).applying(turn))
            for (i, p) in points.enumerated() {
                path.addArc(tangent1End: p, tangent2End: i + 1 < points.count ? points[i + 1] : end, radius: radius)
            }
            path.addLine(to: end)
            path.closeSubpath()
            return path
        }
        let round = [(l, h), (l, -h)], slant = [(l, h), (l - w, -h)]
        if small {
            return [blade(90, round, h - 0.01), blade(45, [(l - h * 1.1, h), (l + 4, 0), (l - h * 1.1, -h)], 5), blade(0, slant, 6)]
        }
        return [blade(90, round, h - 0.01), blade(60, [(l - h * 1.2, h), (l + 2, 0), (l - h * 1.2, -h)], 4),
                blade(30, round, 5), blade(0, slant, 5)]
    }

    static func menuBarImage() -> NSImage {
        let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { r in
            draw(in: r, color: .black, small: true)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The app icon artwork on Apple's 1024 grid.
    static func drawAppIcon(in rect: CGRect, dark: Bool = false) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let red = NSColor(srgbRed: 0xE3 / 255, green: 0x32 / 255, blue: 0x20 / 255, alpha: 1)
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 1024, y: rect.height / 1024)
        (dark ? NSColor(srgbRed: 0x1E / 255, green: 0x14 / 255, blue: 0x13 / 255, alpha: 1) : red).setFill()
        NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186).fill()
        if dark {
            // A faint edge, so the plate stays visible on dark windows.
            NSColor(white: 1, alpha: 0.16).setStroke()
            let edge = NSBezierPath(roundedRect: CGRect(x: 105, y: 105, width: 814, height: 814), xRadius: 181, yRadius: 181)
            edge.lineWidth = 10
            edge.stroke()
        }
        let small = rect.width <= 32, side = 256 * 540 / 224.0
        // Centers the drawn shape, not its square: the blades sit right of and above the pivot.
        draw(in: CGRect(x: 512 - side * 136 / 256, y: 512 - side * 130 / 256, width: side, height: side),
             color: .white, pivotColor: dark && !small ? red : nil, small: small)
        ctx.restoreGState()
    }
}
