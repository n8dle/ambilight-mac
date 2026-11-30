import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// Average screen colour per LED zone, via ScreenCaptureKit.
///
/// The display is captured downscaled on the GPU to a tiny frame (160 px wide), so a frame is ~60 KB
/// and averaging the zones costs microseconds. ScreenCaptureKit only delivers frames when something on
/// screen changes, so a still screen costs nothing.
final class ScreenSampler: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Average colours (0…1, sRGB) in zone order, delivered on the main queue.
    var onColors: (([RGB]) -> Void)?
    /// The stream stopped by itself (display disconnected, permission revoked…), on the main queue.
    var onStop: ((String) -> Void)?

    private let queue = DispatchQueue(label: "ambilight.capture", qos: .userInteractive)
    private var stream: SCStream?
    private var zones: [CGRect] = []
    private var pixelRects: [(x0: Int, x1: Int, y0: Int, y1: Int)] = []
    private var pixelSize = (w: 0, h: 0)

    static let captureWidth = 160

    func start(zones: [CGRect], fps: Int) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw NSError(domain: "Ambilight", code: 1, userInfo: [NSLocalizedDescriptionKey: "No display to capture"])
        }
        let config = SCStreamConfiguration()
        config.width = Self.captureWidth
        config.height = max(1, Int((Double(Self.captureWidth) * Double(display.height) / Double(display.width)).rounded()))
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(5, min(60, fps))))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 3
        config.showsCursor = false
        config.capturesAudio = false

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        queue.sync {
            self.zones = zones
            self.pixelSize = (0, 0)
        }
        try await s.startCapture()
        stream = s
        Log.info("Capture: started \(config.width)×\(config.height) @ \(fps) fps, display \(display.displayID)")
    }

    func stop() async {
        guard let s = stream else { return }
        stream = nil
        try? await s.stopCapture()
        Log.info("Capture: stopped")
    }

    func update(zones: [CGRect]) {
        queue.async {
            self.zones = zones
            self.pixelSize = (0, 0)
        }
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete,
              let buffer = sampleBuffer.imageBuffer else { return }

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        if pixelSize != (w, h) { computeRects(w: w, h: h) }

        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var colors: [RGB] = []
        colors.reserveCapacity(pixelRects.count)
        for r in pixelRects {
            var sr = 0, sg = 0, sb = 0
            for y in r.y0..<r.y1 {
                var p = pixels + y * rowBytes + r.x0 * 4
                for _ in r.x0..<r.x1 {
                    sb += Int(p[0]); sg += Int(p[1]); sr += Int(p[2])
                    p += 4
                }
            }
            let n = Double(max(1, (r.x1 - r.x0) * (r.y1 - r.y0))) * 255
            colors.append(RGB(r: Double(sr) / n, g: Double(sg) / n, b: Double(sb) / n))
        }
        DispatchQueue.main.async { self.onColors?(colors) }
    }

    private func computeRects(w: Int, h: Int) {
        pixelSize = (w, h)
        pixelRects = zones.map { z in
            let x0 = max(0, min(w - 1, Int((z.minX * Double(w)).rounded(.down))))
            let y0 = max(0, min(h - 1, Int((z.minY * Double(h)).rounded(.down))))
            let x1 = max(x0 + 1, min(w, Int((z.maxX * Double(w)).rounded(.up))))
            let y1 = max(y0 + 1, min(h, Int((z.maxY * Double(h)).rounded(.up))))
            return (x0, x1, y0, y1)
        }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.info("Capture: stopped with error \(error.localizedDescription)")
        DispatchQueue.main.async {
            guard self.stream === stream else { return }
            self.stream = nil
            self.onStop?(error.localizedDescription)
        }
    }
}
