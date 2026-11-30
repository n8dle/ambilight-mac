import SwiftUI

/// Small picture of the monitor with the LED glow around it, drawn straight on the panel background.
struct AmbientPreview: View {
    let colors: [RGB]
    let zones: [CGRect]
    /// Show LED numbers (layout settings).
    var numbered = false

    /// How far the glow reaches past the screen edge (offset + half thickness + blur),
    /// kept free around the monitor so the glow is never cut off.
    private static let reach: CGFloat = 36

    var body: some View {
        Canvas { ctx, size in
            let r = Self.reach
            let mh = max(20, min(size.height - 2 * r, (size.width - 2 * r) * 9 / 16))
            let mw = mh * 16 / 9
            let screen = CGRect(x: (size.width - mw) / 2, y: (size.height - mh) / 2 - 4, width: mw, height: mh)

            // Glow.
            ctx.drawLayer { g in
                g.addFilter(.blur(radius: 9))
                for (i, z) in zones.enumerated() where i < colors.count {
                    let c = colors[i]
                    let m = c.maxComponent
                    guard m > 0.01 else { continue }
                    // Brightness as opacity (not a darker colour), so a dim light reads as a faint glow
                    // on both light and dark menus instead of a brown smudge.
                    let opacity = min(1, 1.6 * pow(m, 0.8))
                    g.fill(Path(ellipseIn: Self.glowRect(z, screen)), with: .color(Color(rgb: c.scaled(1 / m)).opacity(opacity)))
                }
            }

            // Stand.
            let neck = CGRect(x: screen.midX - 5, y: screen.maxY, width: 10, height: (size.height - screen.maxY) * 0.55)
            ctx.fill(Path(neck), with: .color(Color(white: 0.16)))
            let foot = CGRect(x: screen.midX - 18, y: neck.maxY - 1, width: 36, height: 3)
            ctx.fill(Path(roundedRect: foot, cornerRadius: 1.5), with: .color(Color(white: 0.2)))

            // Monitor.
            let body = Path(roundedRect: screen, cornerRadius: 4, style: .continuous)
            ctx.fill(body, with: .color(Color(white: 0.035)))
            ctx.stroke(body, with: .color(.white.opacity(0.13)), lineWidth: 1)

            // LEDs on the back edge.
            for (i, z) in zones.enumerated() {
                let p = Self.edgePoint(z, screen)
                let c = i < colors.count ? colors[i] : .black
                let lit = c.maxComponent > 0.01
                let dot = CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3)
                ctx.fill(Path(ellipseIn: dot), with: .color(lit ? Color(rgb: c.scaled(1 / c.maxComponent)) : Color(white: 0.3)))
                if numbered {
                    let side = Self.side(z)
                    let offset: CGPoint = switch side {
                    case .left: CGPoint(x: -9, y: 0)
                    case .right: CGPoint(x: 9, y: 0)
                    case .top: CGPoint(x: 0, y: -8)
                    case .bottom: CGPoint(x: 0, y: 8)
                    }
                    ctx.draw(Text("\(i + 1)").font(.system(size: 8, weight: .medium)).foregroundStyle(.white.opacity(0.75)),
                             at: CGPoint(x: p.x + offset.x, y: p.y + offset.y))
                }
            }
        }
        .accessibilityLabel("LED preview")
    }

    private enum Side { case left, right, top, bottom }

    private static func side(_ z: CGRect) -> Side {
        let d = [(z.midX, Side.left), (1 - z.midX, .right), (z.midY, .top), (1 - z.midY, .bottom)]
        return d.min { $0.0 < $1.0 }!.1
    }

    private static func edgePoint(_ z: CGRect, _ s: CGRect) -> CGPoint {
        let x = s.minX + z.midX * s.width, y = s.minY + z.midY * s.height
        switch side(z) {
        case .left: return CGPoint(x: s.minX, y: y)
        case .right: return CGPoint(x: s.maxX, y: y)
        case .top: return CGPoint(x: x, y: s.minY)
        case .bottom: return CGPoint(x: x, y: s.maxY)
        }
    }

    private static func glowRect(_ z: CGRect, _ s: CGRect) -> CGRect {
        let p = edgePoint(z, s)
        let out: CGFloat = 9, thick: CGFloat = 20
        switch side(z) {
        case .left, .right:
            let len = max(10, z.height * s.height * 1.4)
            let cx = side(z) == .left ? p.x - out : p.x + out
            return CGRect(x: cx - thick / 2, y: p.y - len / 2, width: thick, height: len)
        case .top, .bottom:
            let len = max(10, z.width * s.width * 1.4)
            let cy = side(z) == .top ? p.y - out : p.y + out
            return CGRect(x: p.x - len / 2, y: cy - thick / 2, width: len, height: thick)
        }
    }
}
