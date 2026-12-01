// Draws the app icon in the SoundSticks style: a white line drawing of the monitor on a black macOS
// squircle, with the same LED glow as the menu preview (the user's 25 zones, warm evening colour).
// Usage: swift scripts/make-icon.swift out.png
import AppKit
import CoreImage

let out = CommandLine.arguments[1]
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext
// Top-left origin, like the preview.
cg.translateBy(x: 0, y: CGFloat(size))
cg.scaleBy(x: 1, y: -1)

let white = CGColor(gray: 1, alpha: 1)
let warm = CGColor(srgbRed: 1, green: 0.6, blue: 0.02, alpha: 1)  // Evening #FF9A04
let line: CGFloat = 10

// macOS icon grid: 824 pt body with 100 pt margin, soft drop shadow (same as SoundSticks).
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
cg.saveGState()
cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: CGColor(gray: 0, alpha: 0.35))
cg.setFillColor(CGColor(gray: 0, alpha: 1))
cg.addPath(squircle)
cg.fillPath()
cg.restoreGState()
cg.addPath(squircle)
cg.clip()

// Monitor: 16:9 screen, neck and foot below; the whole drawing centred in the body.
let mw: CGFloat = 560, mh = mw * 9 / 16
let neckH: CGFloat = 92, footH: CGFloat = 26
let top = (CGFloat(size) - (mh + neckH + footH)) / 2
let screen = CGRect(x: (CGFloat(size) - mw) / 2, y: top, width: mw, height: mh)

// LED zones (normalized, origin top-left), clockwise from bottom centre — the user's Prismatik layout.
let zones: [CGRect] = [
    [0.30625, 0.87037, 0.10208, 0.12963], [0.20417, 0.87037, 0.10208, 0.12963], [0.10208, 0.87037, 0.10208, 0.12963],
    [0, 0.87037, 0.10208, 0.12963], [0, 0.71019, 0.11146, 0.16019], [0, 0.55093, 0.11094, 0.16111],
    [0, 0.32685, 0.11094, 0.22407], [0, 0.12870, 0.11146, 0.19815], [0, 0, 0.11094, 0.12963],
    [0.11094, 0, 0.11094, 0.12963], [0.22188, 0, 0.11094, 0.12963], [0.33281, 0, 0.11146, 0.12963],
    [0.44427, 0, 0.11146, 0.12963], [0.55573, 0, 0.11146, 0.12963], [0.66719, 0, 0.11094, 0.12963],
    [0.77813, 0, 0.11094, 0.12963], [0.88906, 0, 0.11094, 0.12963], [0.88906, 0.12870, 0.11094, 0.20185],
    [0.88906, 0.32870, 0.11094, 0.22500], [0.88906, 0.55370, 0.11094, 0.16111], [0.88906, 0.71111, 0.11094, 0.16019],
    [0.89792, 0.87037, 0.10208, 0.12963], [0.79583, 0.87037, 0.10208, 0.12963], [0.69375, 0.87037, 0.10208, 0.12963],
    [0.59167, 0.87037, 0.10208, 0.12963],
].map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }

enum Side { case left, right, top, bottom }
func side(_ z: CGRect) -> Side {
    [(z.midX, Side.left), (1 - z.midX, .right), (z.midY, .top), (1 - z.midY, .bottom)].min { $0.0 < $1.0 }!.1
}
func edgePoint(_ z: CGRect) -> CGPoint {
    let x = screen.minX + z.midX * screen.width, y = screen.minY + z.midY * screen.height
    switch side(z) {
    case .left: return CGPoint(x: screen.minX, y: y)
    case .right: return CGPoint(x: screen.maxX, y: y)
    case .top: return CGPoint(x: x, y: screen.minY)
    case .bottom: return CGPoint(x: x, y: screen.maxY)
    }
}

// Glow: the preview's per-LED ellipses, scaled from its 139 pt screen to this one.
let k = mw / 139
let glow = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
    let g = NSGraphicsContext.current!.cgContext
    g.setFillColor(warm)
    for z in zones {
        let p = edgePoint(z)
        let out = 9 * k, thick = 20 * k
        let r: CGRect
        switch side(z) {
        case .left, .right:
            let len = max(10 * k, z.height * screen.height * 1.4)
            let cx = side(z) == .left ? p.x - out : p.x + out
            r = CGRect(x: cx - thick / 2, y: p.y - len / 2, width: thick, height: len)
        case .top, .bottom:
            let len = max(10 * k, z.width * screen.width * 1.4)
            let cy = side(z) == .top ? p.y - out : p.y + out
            r = CGRect(x: p.x - len / 2, y: cy - thick / 2, width: len, height: thick)
        }
        g.fillEllipse(in: r)
    }
    return true
}
let ci = CIImage(cgImage: glow.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
let blurred = ci.clampedToExtent().applyingGaussianBlur(sigma: 9 * k).cropped(to: ci.extent)
let glowImage = CIContext().createCGImage(blurred, from: ci.extent)!
cg.saveGState()
// The image is drawn in the flipped space; undo the flip for it.
cg.translateBy(x: 0, y: CGFloat(size))
cg.scaleBy(x: 1, y: -1)
cg.draw(glowImage, in: CGRect(x: 0, y: 0, width: size, height: size))
cg.restoreGState()

// Line drawing: screen, neck, foot.
cg.setStrokeColor(white)
cg.setLineWidth(line)
cg.setLineJoin(.round)
cg.setLineCap(.round)
let neck = CGRect(x: screen.midX - 26, y: screen.maxY, width: 52, height: neckH)
cg.setFillColor(CGColor(gray: 0, alpha: 1))
cg.fill(neck)
cg.move(to: CGPoint(x: neck.minX, y: neck.minY + line / 2))
cg.addLine(to: CGPoint(x: neck.minX, y: neck.maxY))
cg.move(to: CGPoint(x: neck.maxX, y: neck.minY + line / 2))
cg.addLine(to: CGPoint(x: neck.maxX, y: neck.maxY))
cg.strokePath()
let foot = CGPath(roundedRect: CGRect(x: screen.midX - 130, y: neck.maxY, width: 260, height: footH),
                  cornerWidth: footH / 2, cornerHeight: footH / 2, transform: nil)
cg.addPath(foot)
cg.drawPath(using: .fillStroke)

let screenPath = CGPath(roundedRect: screen, cornerWidth: 26, cornerHeight: 26, transform: nil)
cg.addPath(screenPath)
cg.drawPath(using: .fillStroke)

// LEDs on the edge, lit in the glow colour.
cg.setFillColor(CGColor(srgbRed: 1, green: 0.85, blue: 0.6, alpha: 1))
for z in zones {
    let p = edgePoint(z)
    cg.fillEllipse(in: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
}

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
