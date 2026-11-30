import Foundation

/// Fireplace: every LED flickers on its own between ember red and flame amber, neighbours pull each
/// other along like a real fire, and now and then a flame flares up and dies down.
///
/// Produces sRGB colours (0…1); brightness and gamma are applied by the engine.
struct FireEffect {
    private var value: [Double] = []
    private var target: [Double] = []
    private var rate: [Double] = []
    private var timeLeft: [Double] = []
    private var flares: [Flare] = []

    private struct Flare {
        var center: Double
        var width: Double
        var strength: Double
        var age = 0.0
        var length: Double
    }

    /// Ember → glow → flame → tip.
    private static let palette: [RGB] = ["#2A0300", "#8A1400", "#E63A00", "#FF7A0A", "#FFB040"].compactMap(RGB.init(hex:))

    /// - Parameters:
    ///   - dt: seconds since the last frame.
    ///   - flicker: 0 = calm embers … 1 = lively fire.
    mutating func frame(count: Int, dt: Double, flicker: Double) -> [RGB] {
        guard count > 0 else { return [] }
        if value.count != count {
            value = (0..<count).map { _ in Double.random(in: 0.5...0.7) }
            target = value
            rate = Array(repeating: 6, count: count)
            timeLeft = Array(repeating: 0, count: count)
            flares = []
        }
        let amp = 0.12 + 0.33 * flicker
        let base = 0.58

        // Each LED wanders towards a new random heat every 80–400 ms (faster when livelier).
        for i in 0..<count {
            timeLeft[i] -= dt
            if timeLeft[i] <= 0 {
                let duration = Double.random(in: 0.08...0.4) * (1.3 - 0.6 * flicker)
                timeLeft[i] = duration
                target[i] = base + Double.random(in: -amp...amp)
                rate[i] = 1 / duration
            }
            value[i] += (target[i] - value[i]) * min(1, dt * rate[i] * 2.2)
        }

        // Occasional flare spanning a few LEDs.
        if Double.random(in: 0...1) < dt * (0.25 + 1.1 * flicker) {
            flares.append(Flare(center: Double.random(in: 0..<Double(count)), width: Double.random(in: 1.0...2.6),
                                strength: Double.random(in: 0.15...0.35) * (0.5 + flicker), length: Double.random(in: 0.35...1.1)))
        }
        for i in flares.indices { flares[i].age += dt }
        flares.removeAll { $0.age >= $0.length }

        var out: [RGB] = []
        out.reserveCapacity(count)
        let n = Double(count)
        for i in 0..<count {
            // Neighbours on the ring blend in.
            var heat = 0.5 * value[i] + 0.25 * value[(i + count - 1) % count] + 0.25 * value[(i + 1) % count]
            for f in flares {
                var d = abs(Double(i) - f.center)
                d = min(d, n - d)
                let envelope = sin(Double.pi * f.age / f.length)
                heat += f.strength * envelope * exp(-(d * d) / (2 * f.width * f.width))
            }
            heat = min(1, max(0, heat))
            out.append(Self.color(heat: heat).scaled(0.35 + 0.65 * heat))
        }
        return out
    }

    private static func color(heat: Double) -> RGB {
        let t = heat * Double(palette.count - 1)
        let i = min(palette.count - 2, Int(t))
        return palette[i].mixed(to: palette[i + 1], t - Double(i))
    }
}
