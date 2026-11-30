import CoreGraphics
import Foundation

/// Reads the settings of an existing Prismatik install (~/.Prismatik) so the app works the same
/// way out of the box: serial port, LED count, colour order, gamma, mood-lamp colours and zones.
struct PrismatikSettings {
    var port: String?
    var baudRate: Int?
    var colorOrder: ColorOrder?
    var ledCount: Int?
    var gamma: Double?
    var evening: (color: RGB, brightness: Double)?
    var night: (color: RGB, brightness: Double)?
    var zones: [CGRect]?
    /// Prismatik "over-brighten" as an extra gain (Prismatik scales by 1 + 5·value/100).
    var boost: Double?

    static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Prismatik")

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("main.conf").path)
    }

    static func load() -> PrismatikSettings? {
        guard let main = INI(url: directory.appendingPathComponent("main.conf")) else { return nil }
        var s = PrismatikSettings()
        let device = main["General", "ConnectedDevice"] ?? "Adalight"
        let section = device == "Ardulight" ? "Ardulight" : "Adalight"
        s.port = main[section, "SerialPort"].map { $0.replacingOccurrences(of: "/dev/tty.", with: "/dev/cu.") }
        s.baudRate = main[section, "BaudRate"].flatMap(Int.init)
        s.colorOrder = main[section, "ColorSequence"].flatMap(ColorOrder.init(rawValue:))
        s.ledCount = main[section, "NumberOfLeds"].flatMap(Int.init)

        // Profiles named "Evening" / "Night" if they exist, otherwise the last used profile.
        let profiles = directory.appendingPathComponent("Profiles")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: profiles.path)) ?? [])
            .filter { $0.hasSuffix(".ini") }.map { String($0.dropLast(4)) }
        func find(_ name: String) -> String? { names.first { $0.caseInsensitiveCompare(name) == .orderedSame } }
        let eveningName = find("Evening") ?? main["General", "ProfileLast"].flatMap(find) ?? names.first
        let nightName = find("Night")

        if let eveningName, let p = INI(url: profiles.appendingPathComponent("\(eveningName).ini")) {
            s.gamma = p["Device", "Gamma"].flatMap(Double.init)
            s.evening = moodColor(p)
            s.boost = p["Grab", "OverBrighten"].flatMap(Double.init).map { 5 * $0 / 100 }
            s.zones = zones(p, count: s.ledCount ?? 0)
        }
        if let nightName, let p = INI(url: profiles.appendingPathComponent("\(nightName).ini")) {
            s.night = moodColor(p)
        }
        return s
    }

    private static func moodColor(_ p: INI) -> (RGB, Double)? {
        guard let c = p["MoodLamp", "Color"].flatMap(RGB.init(hex:)) else { return nil }
        let deviceBrightness = (p["Device", "Brightness"].flatMap(Double.init) ?? 100) / 100
        let n = c.normalized
        return (n.color, n.brightness * deviceBrightness)
    }

    /// LED_1…LED_n grab areas, in global screen points; normalized against the main display.
    private static func zones(_ p: INI, count: Int) -> [CGRect]? {
        guard count > 0 else { return nil }
        let screen = CGDisplayBounds(CGMainDisplayID())
        guard screen.width > 0, screen.height > 0 else { return nil }
        var out: [CGRect] = []
        for i in 1...count {
            guard let pos = numbers(p["LED_\(i)", "Position"]), pos.count == 2,
                  let size = numbers(p["LED_\(i)", "Size"]), size.count == 2 else { return nil }
            let r = CGRect(x: (pos[0] - screen.minX) / screen.width, y: (pos[1] - screen.minY) / screen.height,
                           width: size[0] / screen.width, height: size[1] / screen.height)
            out.append(r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1)))
        }
        return out
    }

    /// "@Point(588 940)" → [588, 940]
    private static func numbers(_ s: String?) -> [Double]? {
        guard let s, let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")") else { return nil }
        return s[s.index(after: open)..<close].split(separator: " ").compactMap { Double($0) }
    }
}

/// Minimal Qt-style INI reader.
private struct INI {
    private var values: [String: String] = [:]

    init?(url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var section = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast())
            } else if let eq = line.firstIndex(of: "=") {
                var value = String(line[line.index(after: eq)...])
                if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 { value = String(value.dropFirst().dropLast()) }
                values["\(section)/\(line[..<eq])"] = value
            }
        }
    }

    subscript(section: String, key: String) -> String? { values["\(section)/\(key)"] }
}
