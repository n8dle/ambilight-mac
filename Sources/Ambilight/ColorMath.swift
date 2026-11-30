import Foundation

/// Colour with components in 0…1.
struct RGB: Equatable {
    var r: Double
    var g: Double
    var b: Double

    static let black = RGB(r: 0, g: 0, b: 0)

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// "#RRGGBB" (the # is optional).
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    var hex: String { String(format: "#%02X%02X%02X", Self.byte(r), Self.byte(g), Self.byte(b)) }

    static func byte(_ v: Double) -> UInt8 { UInt8((min(1, max(0, v)) * 255).rounded()) }

    var maxComponent: Double { max(r, g, b) }

    func scaled(_ k: Double) -> RGB { RGB(r: r * k, g: g * k, b: b * k) }

    func mixed(to o: RGB, _ t: Double) -> RGB {
        RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t)
    }

    func power(_ e: Double) -> RGB {
        RGB(r: pow(max(0, r), e), g: pow(max(0, g), e), b: pow(max(0, b), e))
    }

    func distance(to o: RGB) -> Double { max(abs(r - o.r), abs(g - o.g), abs(b - o.b)) }

    /// Same hue at full intensity, plus the intensity (0…1) that was taken out.
    var normalized: (color: RGB, brightness: Double) {
        let m = maxComponent
        guard m > 0 else { return (RGB(r: 1, g: 1, b: 1), 0) }
        return (scaled(1 / m), m)
    }
}

/// Byte order the LED strip expects.
enum ColorOrder: String, CaseIterable, Identifiable {
    case rgb = "RGB", rbg = "RBG", grb = "GRB", gbr = "GBR", brg = "BRG", bgr = "BGR"
    var id: String { rawValue }

    func append(_ c: RGB, to out: inout [UInt8]) {
        let r = RGB.byte(c.r), g = RGB.byte(c.g), b = RGB.byte(c.b)
        switch self {
        case .rgb: out += [r, g, b]
        case .rbg: out += [r, b, g]
        case .grb: out += [g, r, b]
        case .gbr: out += [g, b, r]
        case .brg: out += [b, r, g]
        case .bgr: out += [b, g, r]
        }
    }
}

/// Warm colours for the "Warmth" slider in the menu: red → orange → amber → warm white.
enum Warmth {
    static let stops: [RGB] = ["#FF2200", "#FF5500", "#FF8A00", "#FFB347", "#FFE2B8"].compactMap(RGB.init(hex:))

    /// Colour at position 0…100.
    static func color(at position: Double) -> RGB {
        let t = min(1, max(0, position / 100)) * Double(stops.count - 1)
        let i = min(stops.count - 2, Int(t))
        return stops[i].mixed(to: stops[i + 1], t - Double(i))
    }

    /// Closest position on the slider for a colour (full-intensity).
    static func position(of color: RGB) -> Double {
        var best = 0.0, bestDistance = Double.infinity
        for p in stride(from: 0.0, through: 100, by: 1) {
            let c = Self.color(at: p)
            let d = pow(c.r - color.r, 2) + pow(c.g - color.g, 2) + pow(c.b - color.b, 2)
            if d < bestDistance { bestDistance = d; best = p }
        }
        return best
    }
}
