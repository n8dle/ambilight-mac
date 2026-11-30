// Draws the app icon: a monitor with a warm glow behind it on a black macOS squircle, 1024×1024 PNG.
// Usage: swift scripts/make-icon.swift out.png
import AppKit

let out = CommandLine.arguments[1]
let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext

// macOS icon grid: 824 pt body with 100 pt margin, soft drop shadow.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bg = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor(white: 0, alpha: 0.35)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 24
shadow.set()
NSColor(white: 0.04, alpha: 1).setFill()
bg.fill()
NSGraphicsContext.restoreGraphicsState()

bg.addClip()
let screen = NSRect(x: 252, y: 400, width: 520, height: 312)

// Glow: blurred warm rounded rect behind the screen.
let glowImage = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    let g = NSGradient(colors: [NSColor(srgbRed: 1, green: 0.62, blue: 0.12, alpha: 1),
                                NSColor(srgbRed: 1, green: 0.38, blue: 0.0, alpha: 0.85),
                                NSColor(srgbRed: 0.9, green: 0.2, blue: 0.0, alpha: 0)],
                         atLocations: [0, 0.45, 1], colorSpace: .sRGB)!
    g.draw(in: NSBezierPath(roundedRect: screen.insetBy(dx: -170, dy: -150), xRadius: 260, yRadius: 260),
           relativeCenterPosition: NSPoint(x: 0, y: 0.05))
    return true
}
let ci = CIImage(cgImage: glowImage.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
let blurred = ci.clampedToExtent().applyingGaussianBlur(sigma: 40).cropped(to: ci.extent)
let ciContext = CIContext()
cg.draw(ciContext.createCGImage(blurred, from: ci.extent)!, in: CGRect(x: 0, y: 0, width: size, height: size))

// Stand.
NSColor(white: 0.13, alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 487, y: 300, width: 50, height: 110)).fill()
NSBezierPath(roundedRect: NSRect(x: 397, y: 288, width: 230, height: 24), xRadius: 12, yRadius: 12).fill()

// Screen.
let s = NSBezierPath(roundedRect: screen, xRadius: 26, yRadius: 26)
NSColor(white: 0.03, alpha: 1).setFill()
s.fill()
NSColor(white: 1, alpha: 0.16).setStroke()
s.lineWidth = 6
s.stroke()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
