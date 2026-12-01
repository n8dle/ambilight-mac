import Accelerate
import CoreAudio
import Foundation

enum MusicStyle: String, CaseIterable, Identifiable {
    /// Each LED is a frequency band: bass at the bottom centre, treble at the top (like Prismatik).
    case spectrum
    /// The whole strip breathes with the bass and flashes on beats, in the preset's colour.
    case pulse
    var id: String { rawValue }
    var name: String { self == .spectrum ? "Spectrum" : "Pulse" }
}

enum MusicPalette: String, CaseIterable, Identifiable {
    case warm, rainbow, custom
    var id: String { rawValue }
    var name: String {
        switch self {
        case .warm: "Warm"
        case .rainbow: "Rainbow"
        case .custom: "Custom"
        }
    }

    /// Colour of a spectrum band at `position` (0 = bass … 1 = treble), at full intensity.
    func color(at position: Double, bass: RGB, treble: RGB) -> RGB {
        switch self {
        case .warm: return Warmth.color(at: position * 75)
        case .rainbow: return Self.hueWheel(position * 0.78)
        case .custom:
            // Mixed then brought back to full intensity, so the middle doesn't turn murky.
            return bass.normalized.color.mixed(to: treble.normalized.color, position).normalized.color
        }
    }

    private static func hueWheel(_ hue: Double) -> RGB {
        let h = hue * 6, x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        switch Int(h) {
        case 0: return RGB(r: 1, g: x, b: 0)
        case 1: return RGB(r: x, g: 1, b: 0)
        case 2: return RGB(r: 0, g: 1, b: x)
        case 3: return RGB(r: 0, g: x, b: 1)
        case 4: return RGB(r: x, g: 0, b: 1)
        default: return RGB(r: 1, g: 0, b: x)
        }
    }
}

/// Listens to what the Mac plays and turns it into LED colours (sRGB 0…1, one per zone).
///
/// FFT of 2048 samples (Hann window, vDSP) every 1024 samples (~47 per second at 48 kHz). Each band
/// is normalized against its own recent peak — like Prismatik's visualizer — so quiet and loud
/// tracks both fill the range.
final class MusicSource: @unchecked Sendable {
    struct Config {
        var style = MusicStyle.spectrum
        var palette = MusicPalette.warm
        /// 0…1
        var sensitivity = 0.5
        /// Pulse colour (and its faint glow kept during silence).
        var pulseColor = RGB(r: 1, g: 0.6, b: 0)
        /// Custom spectrum palette ends.
        var bassColor = RGB(r: 1, g: 0.13, b: 0)
        var trebleColor = RGB(r: 0.16, g: 0.36, b: 1)
        /// Position of every zone along the frame, 0 = bottom centre … 1 = top centre.
        var positions: [Double] = []
    }

    /// Delivered on the main queue.
    var onColors: (([RGB]) -> Void)?

    private let queue = DispatchQueue(label: "ambilight.audio", qos: .userInitiated)
    private var tap: AnyObject?
    private var outputListener: Any?
    private var config = Config()

    private static let n = 2048
    private static let hop = 1024
    private let log2n = vDSP_Length(11)
    private let fft: FFTSetup
    private var window = [Float](repeating: 0, count: n)
    private var ring = [Float](repeating: 0, count: n)
    private var ringPos = 0
    private var sinceLast = 0
    private var frame = [Float](repeating: 0, count: n)
    private var real = [Float](repeating: 0, count: n / 2)
    private var imag = [Float](repeating: 0, count: n / 2)
    private var magnitudes = [Float](repeating: 0, count: n / 2)

    private var levels: [Double] = []
    private var peaks: [Double] = []
    private var globalPeak = 0.0
    private var bassPeak = 0.0
    private var bassAverage = 0.0
    private var pulse = 0.0
    private var flash = 0.0
    private var sinceBeat = 1.0
    private var analyses = 0

    init() {
        fft = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(Self.n), Int32(vDSP_HANN_NORM))
    }

    deinit { vDSP_destroy_fftsetup(fft) }

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    func update(_ c: Config) {
        queue.async { self.config = c }
    }

    /// Start and stop are called on the main thread: Core Audio waits for the IO block to finish when
    /// stopping, so the tap must never be stopped from its own queue.
    func start() throws {
        guard #available(macOS 14.2, *) else { throw MusicError.unsupported }
        let t = SystemAudioTap(queue: queue)
        t.onSamples = { [weak self] data, frames, channels, rate in
            self?.consume(data, frames: frames, channels: channels, sampleRate: rate)
        }
        try t.start()
        tap = t
        // Follow the output when it changes (speakers ↔ headphones).
        if outputListener == nil {
            outputListener = SystemAudioTap.observeDefaultOutput(queue: .main) { [weak self] in
                guard let self, let t = self.tap as? SystemAudioTap else { return }
                Log.info("Audio: default output changed, restarting tap")
                t.stop()
                try? t.start()
            }
        }
    }

    func stop() {
        if #available(macOS 14.2, *) {
            if let block = outputListener as? AudioObjectPropertyListenerBlock {
                SystemAudioTap.removeObserver(block, queue: .main)
            }
            (tap as? SystemAudioTap)?.stop()
        }
        outputListener = nil
        tap = nil
        queue.async {
            self.levels = []
            self.peaks = []
            self.globalPeak = 0
            self.bassPeak = 0
        }
    }

    // MARK: - Audio queue

    private func consume(_ data: UnsafePointer<Float>, frames: Int, channels: Int, sampleRate: Double) {
        let scale = 1 / Float(channels)
        for f in 0..<frames {
            var s: Float = 0
            for c in 0..<channels { s += data[f * channels + c] }
            ring[ringPos] = s * scale
            ringPos = (ringPos + 1) % Self.n
            sinceLast += 1
            if sinceLast >= Self.hop {
                sinceLast = 0
                analyze(sampleRate: sampleRate)
            }
        }
    }

    private func analyze(sampleRate: Double) {
        let n = Self.n
        // Oldest sample first, windowed.
        for i in 0..<n { frame[i] = ring[(ringPos + i) % n] * window[i] }
        real.withUnsafeMutableBufferPointer { re in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                frame.withUnsafeBufferPointer { f in
                    f.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(fft, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(n / 2))
            }
        }
        var scale = 1 / Float(n)
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(n / 2))

        // Signal check for the log, every ~5 s.
        analyses += 1
        if analyses % 230 == 0 {
            var peak: Float = 0
            vDSP_maxv(magnitudes, 1, &peak, vDSP_Length(n / 2))
            Log.info(String(format: "Music: spectrum peak %.5f, reference %.5f", peak, globalPeak))
        }

        let c = config
        let binHz = sampleRate / Double(n)
        let hopSeconds = Double(Self.hop) / sampleRate
        let colors = c.style == .spectrum
            ? spectrum(c, binHz: binHz, hopSeconds: hopSeconds)
            : pulse(c, binHz: binHz, hopSeconds: hopSeconds)
        DispatchQueue.main.async { self.onColors?(colors) }
    }

    /// Strongest magnitude between two frequencies (√ to lift quiet bands, like Prismatik).
    private func band(_ lo: Double, _ hi: Double, binHz: Double) -> Double {
        let a = max(1, Int(lo / binHz)), b = min(magnitudes.count - 1, max(a, Int(hi / binHz)))
        var m: Float = 0
        for i in a...b where magnitudes[i] > m { m = magnitudes[i] }
        return Double(m).squareRoot()
    }

    private var gain: Double { 0.55 + 1.3 * config.sensitivity }

    private func spectrum(_ c: Config, binHz: Double, hopSeconds: Double) -> [RGB] {
        let count = c.positions.count
        if levels.count != count {
            levels = Array(repeating: 0, count: count)
            peaks = Array(repeating: 0, count: count)
        }
        let fMin = 45.0, fMax = 11_000.0
        let span = log2(fMax / fMin)
        let halfWidth = span / Double(max(4, count / 2)) / 2  // octaves on each side of a zone's centre
        let peakDecay = pow(0.5, hopSeconds / 4)  // a band's reference level halves in 4 s
        let release = exp(-hopSeconds / 0.22)

        var raw = [Double](repeating: 0, count: count)
        var loudest = 0.0
        for i in 0..<count {
            let f = fMin * pow(2, c.positions[i] * span)
            raw[i] = band(f * pow(2, -halfWidth), f * pow(2, halfWidth), binHz: binHz)
            loudest = max(loudest, raw[i])
        }
        globalPeak = max(loudest, globalPeak * peakDecay)
        let silent = globalPeak < 0.0005

        var out: [RGB] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            peaks[i] = max(raw[i], peaks[i] * peakDecay)
            // Normalize against the band's own peak, but not below a share of the overall peak,
            // so a nearly silent treble band doesn't flicker at full brightness.
            let reference = max(peaks[i], globalPeak * 0.3, 0.0005)
            let level = silent ? 0 : min(1, pow(raw[i] / reference, 1.4) * gain)
            levels[i] = max(level, levels[i] * release)
            let hue = c.palette.color(at: c.positions[i], bass: c.bassColor, treble: c.trebleColor)
            out.append(Self.withFloor(hue.scaled(levels[i]), hue))
        }
        return out
    }

    private func pulse(_ c: Config, binHz: Double, hopSeconds: Double) -> [RGB] {
        let bass = band(40, 160, binHz: binHz)
        bassPeak = max(bass, bassPeak * pow(0.5, hopSeconds / 4))
        let norm = bassPeak < 0.0005 ? 0 : min(1, bass / bassPeak * gain)
        // Beat: bass jumps well above its running average.
        sinceBeat += hopSeconds
        if norm > 0.35, norm > bassAverage * 1.35, sinceBeat > 0.2 {
            flash = 1
            sinceBeat = 0
        }
        bassAverage += (norm - bassAverage) * min(1, hopSeconds / 0.4)
        flash *= exp(-hopSeconds / 0.14)
        pulse = max(norm, pulse * exp(-hopSeconds / 0.2))
        let level = min(1, 0.15 + 0.6 * pulse + 0.4 * flash)
        let color = c.pulseColor.normalized.color
        let lit = color.scaled(bassPeak < 0.0005 ? 0 : level)
        // Bottom (bass) leads; the top follows a little softer.
        return c.positions.map { p in Self.withFloor(lit.scaled(1 - 0.25 * p), color) }
    }

    /// Keeps a faint glow (10% of `base`) so the strip never goes fully dark between songs.
    private static func withFloor(_ c: RGB, _ base: RGB) -> RGB {
        let f = base.scaled(0.1)
        return RGB(r: max(c.r, f.r), g: max(c.g, f.g), b: max(c.b, f.b))
    }

    /// 0 at the bottom centre of the frame, 1 at the top centre, going round either side.
    static func positions(of zones: [CGRect], aspect: Double) -> [Double] {
        let a = max(0.5, aspect)
        return zones.map { z in
            let x = z.midX, y = z.midY
            let d = [(x, 0), (1 - x, 1), (y, 2), (1 - y, 3)].min { $0.0 < $1.0 }!.1
            let along: Double = switch d {
            case 3: abs(x - 0.5) * a                      // bottom
            case 0, 1: 0.5 * a + (1 - y)                   // sides
            default: 0.5 * a + 1 + (0.5 - abs(x - 0.5)) * a // top
            }
            return min(1, max(0, along / (a + 1)))
        }
    }
}

enum MusicError: LocalizedError {
    case unsupported
    var errorDescription: String? { "Music mode needs macOS 14.2 or newer" }
}
