import CoreGraphics
import Foundation

/// Where each LED takes its colour from on the screen, in strip order.
///
/// The strip starts at the bottom centre and runs clockwise as seen from the front:
/// bottom-left (towards the left corner) → left side (upwards) → top (left to right)
/// → right side (downwards) → bottom-right (towards the centre). The gap between the two
/// bottom runs is where the monitor stand is. This matches the usual Prismatik/Adalight layout.
struct ZoneLayout: Codable, Equatable {
    var top = 9
    var left = 4
    var right = 4
    var bottomLeft = 4
    var bottomRight = 4
    /// Bottom gap (monitor stand) as a fraction of the screen width.
    var bottomGap = 0.18
    /// Zone depth: fraction of the screen width for the sides, of the height for top and bottom.
    var depth = 0.12

    var count: Int { top + left + right + bottomLeft + bottomRight }

    /// Normalized rects (0…1, origin top-left).
    func zones() -> [CGRect] {
        let d = min(0.5, max(0.02, depth))
        let half = (1 - min(0.9, max(0, bottomGap))) / 2
        var out: [CGRect] = []

        // Bottom-left: from the gap towards the left corner.
        let blw = half / Double(max(bottomLeft, 1))
        for i in 0..<bottomLeft {
            out.append(CGRect(x: half - Double(i + 1) * blw, y: 1 - d, width: blw, height: d))
        }
        // Left side: bottom to top, between the top and bottom rows.
        let sideH = (1 - 2 * d) / Double(max(left, 1))
        for i in 0..<left {
            out.append(CGRect(x: 0, y: 1 - d - Double(i + 1) * sideH, width: d, height: sideH))
        }
        // Top: left to right, full width (includes the corners).
        let tw = 1 / Double(max(top, 1))
        for i in 0..<top {
            out.append(CGRect(x: Double(i) * tw, y: 0, width: tw, height: d))
        }
        // Right side: top to bottom.
        let rightH = (1 - 2 * d) / Double(max(right, 1))
        for i in 0..<right {
            out.append(CGRect(x: 1 - d, y: d + Double(i) * rightH, width: d, height: rightH))
        }
        // Bottom-right: from the right corner towards the gap.
        let brw = half / Double(max(bottomRight, 1))
        for i in 0..<bottomRight {
            out.append(CGRect(x: 1 - Double(i + 1) * brw, y: 1 - d, width: brw, height: d))
        }
        return out
    }
}
