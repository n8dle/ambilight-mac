import CoreGraphics
import Foundation
import Observation

enum LightMode: String, CaseIterable, Identifiable {
    case color, fire, music, screen
    var id: String { rawValue }
    var name: String {
        switch self {
        case .color: "Color"
        case .fire: "Fire"
        case .music: "Music"
        case .screen: "Screen"
        }
    }
}

/// What colour mode shows: one of the two scheduled presets, or one of the user's own.
enum LightScene: Hashable, Identifiable {
    case evening, night
    case custom(UUID)

    var id: String {
        switch self {
        case .evening: "evening"
        case .night: "night"
        case .custom(let id): id.uuidString
        }
    }

    /// Evening and Night are chosen by the schedule; custom presets only by hand.
    var isScheduled: Bool { self == .evening || self == .night }
}

/// A user's own colour preset.
struct ColorPreset: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// "#RRGGBB" at full intensity.
    var color: String
    var brightness: Double

    var rgb: RGB { RGB(hex: color) ?? RGB(r: 1, g: 1, b: 1) }

    static let starters: [ColorPreset] = [
        ColorPreset(name: "Warm white", color: "#FFD9A8", brightness: 0.55),
        ColorPreset(name: "Red", color: "#FF1E00", brightness: 0.5),
        ColorPreset(name: "Blue", color: "#2A5CFF", brightness: 0.5),
    ]
}

/// App settings persisted in UserDefaults.
@Observable
@MainActor
final class Preferences {
    @ObservationIgnored private let d = UserDefaults.standard

    // Device
    var portPath: String { didSet { d.set(portPath, forKey: "portPath"); deviceChanged() } }
    var portVendorID: Int { didSet { d.set(portVendorID, forKey: "portVendorID"); deviceChanged() } }
    var portProductID: Int { didSet { d.set(portProductID, forKey: "portProductID"); deviceChanged() } }
    var baudRate: Int { didSet { d.set(baudRate, forKey: "baudRate"); deviceChanged() } }
    var colorOrder: ColorOrder { didSet { d.set(colorOrder.rawValue, forKey: "colorOrder"); deviceChanged() } }
    var gamma: Double { didSet { d.set(gamma, forKey: "gamma"); outputChanged() } }

    // Zones
    var layout: ZoneLayout { didSet { save(layout, "layout"); zonesChanged() } }
    /// Zones imported from Prismatik; nil = generated from `layout`.
    var customZones: [CGRect]? { didSet { save(customZones, "customZones"); zonesChanged() } }

    // Scenes (colour at full intensity + brightness 0…1)
    var eveningColor: RGB { didSet { d.set(eveningColor.hex, forKey: "eveningColor"); outputChanged() } }
    var eveningBrightness: Double { didSet { d.set(eveningBrightness, forKey: "eveningBrightness"); outputChanged() } }
    var nightColor: RGB { didSet { d.set(nightColor.hex, forKey: "nightColor"); outputChanged() } }
    var nightBrightness: Double { didSet { d.set(nightBrightness, forKey: "nightBrightness"); outputChanged() } }
    var presets: [ColorPreset] { didSet { save(presets, "presets"); outputChanged() } }
    var nightEnabled: Bool { didSet { d.set(nightEnabled, forKey: "nightEnabled"); scheduleChanged() } }
    /// Minutes after midnight.
    var nightStartMinutes: Int { didSet { d.set(nightStartMinutes, forKey: "nightStart"); scheduleChanged() } }

    // Mode
    var mode: LightMode { didSet { d.set(mode.rawValue, forKey: "mode"); outputChanged() } }
    var screenBrightness: Double { didSet { d.set(screenBrightness, forKey: "screenBrightness"); outputChanged() } }
    /// 0 = instant … 1 = very smooth.
    var screenSmoothing: Double { didSet { d.set(screenSmoothing, forKey: "screenSmoothing") } }
    /// Extra gain for dim screen colours (Prismatik "over-brighten").
    var screenBoost: Double { didSet { d.set(screenBoost, forKey: "screenBoost") } }
    var screenFPS: Int { didSet { d.set(screenFPS, forKey: "screenFPS"); outputChanged() } }

    // Fireplace
    var fireBrightness: Double { didSet { d.set(fireBrightness, forKey: "fireBrightness") } }
    /// 0 = calm embers … 1 = lively fire.
    var fireFlicker: Double { didSet { d.set(fireFlicker, forKey: "fireFlicker") } }

    // Music
    var musicStyle: MusicStyle { didSet { d.set(musicStyle.rawValue, forKey: "musicStyle"); outputChanged() } }
    var musicPalette: MusicPalette { didSet { d.set(musicPalette.rawValue, forKey: "musicPalette"); outputChanged() } }
    var musicSensitivity: Double { didSet { d.set(musicSensitivity, forKey: "musicSensitivity"); outputChanged() } }
    /// Pulse style colour (its own, not tied to the Color presets).
    var musicPulseColor: RGB { didSet { d.set(musicPulseColor.hex, forKey: "musicPulseColor"); outputChanged() } }
    /// Custom spectrum palette: bass (bottom centre) → treble (top centre).
    var musicBassColor: RGB { didSet { d.set(musicBassColor.hex, forKey: "musicBassColor"); outputChanged() } }
    var musicTrebleColor: RGB { didSet { d.set(musicTrebleColor.hex, forKey: "musicTrebleColor"); outputChanged() } }
    var musicBrightness: Double { didSet { d.set(musicBrightness, forKey: "musicBrightness") } }

    // Sun schedule
    var sunScheduleEnabled: Bool { didSet { d.set(sunScheduleEnabled, forKey: "sunScheduleEnabled"); scheduleChanged() } }
    var latitude: Double? { didSet { d.set(latitude, forKey: "latitude"); scheduleChanged() } }
    var longitude: Double? { didSet { d.set(longitude, forKey: "longitude"); scheduleChanged() } }
    var sunsetOffsetMinutes: Int { didSet { d.set(sunsetOffsetMinutes, forKey: "sunsetOffset"); scheduleChanged() } }
    var sunriseOffsetMinutes: Int { didSet { d.set(sunriseOffsetMinutes, forKey: "sunriseOffset"); scheduleChanged() } }

    // Behaviour
    var offOnSleep: Bool { didSet { d.set(offOnSleep, forKey: "offOnSleep") } }
    var offOnLock: Bool { didSet { d.set(offOnLock, forKey: "offOnLock"); holdsChanged() } }
    var offOnDisplaySleep: Bool { didSet { d.set(offOnDisplaySleep, forKey: "offOnDisplaySleep"); holdsChanged() } }
    /// Last manual on/off, restored at launch when the sun schedule is off.
    /// After waking, keep the strip dark until the password is entered (login stays snappy).
    var waitForUnlock: Bool { didSet { d.set(waitForUnlock, forKey: "waitForUnlock") } }
    var lastOn: Bool { didSet { d.set(lastOn, forKey: "lastOn") } }
    var didImportPrismatik: Bool { didSet { d.set(didImportPrismatik, forKey: "didImportPrismatik") } }

    @ObservationIgnored var onDeviceChange: (() -> Void)?
    @ObservationIgnored var onOutputChange: (() -> Void)?
    @ObservationIgnored var onZonesChange: (() -> Void)?
    @ObservationIgnored var onScheduleChange: (() -> Void)?
    @ObservationIgnored var onHoldsChange: (() -> Void)?

    init() {
        d.register(defaults: [
            "portPath": "",
            "baudRate": 115_200,
            "colorOrder": "RGB",
            "gamma": 2.0,
            // Prismatik mood lamp #7E4C02 / #3A1F00, split into hue and intensity.
            "eveningColor": "#FF9A04",
            "eveningBrightness": 0.494,
            "nightColor": "#FF8800",
            "nightBrightness": 0.227,
            "nightEnabled": true,
            "nightStart": 23 * 60,
            "mode": "color",
            "screenBrightness": 1.0,
            "screenSmoothing": 0.35,
            "screenBoost": 0.5,
            "screenFPS": 30,
            "fireBrightness": 0.7,
            "fireFlicker": 0.5,
            "musicStyle": "spectrum",
            "musicPalette": "warm",
            "musicSensitivity": 0.5,
            "musicPulseColor": "#FF9A04",
            "musicBassColor": "#FF2200",
            "musicTrebleColor": "#2A5CFF",
            "musicBrightness": 1.0,
            "sunScheduleEnabled": true,
            "sunsetOffset": 0,
            "sunriseOffset": 0,
            "offOnSleep": true,
            "offOnLock": false,
            "offOnDisplaySleep": true,
            "waitForUnlock": true,
            "lastOn": true,
        ])
        portPath = d.string(forKey: "portPath") ?? ""
        portVendorID = d.integer(forKey: "portVendorID")
        portProductID = d.integer(forKey: "portProductID")
        baudRate = d.integer(forKey: "baudRate")
        colorOrder = ColorOrder(rawValue: d.string(forKey: "colorOrder") ?? "") ?? .rgb
        gamma = d.double(forKey: "gamma")
        layout = Self.load(ZoneLayout.self, "layout", d) ?? ZoneLayout()
        customZones = Self.load([CGRect].self, "customZones", d)
        eveningColor = RGB(hex: d.string(forKey: "eveningColor") ?? "") ?? RGB(r: 1, g: 0.6, b: 0)
        eveningBrightness = d.double(forKey: "eveningBrightness")
        nightColor = RGB(hex: d.string(forKey: "nightColor") ?? "") ?? RGB(r: 1, g: 0.5, b: 0)
        nightBrightness = d.double(forKey: "nightBrightness")
        presets = Self.load([ColorPreset].self, "presets", d) ?? ColorPreset.starters
        nightEnabled = d.bool(forKey: "nightEnabled")
        nightStartMinutes = d.integer(forKey: "nightStart")
        mode = LightMode(rawValue: d.string(forKey: "mode") ?? "") ?? .color
        screenBrightness = d.double(forKey: "screenBrightness")
        screenSmoothing = d.double(forKey: "screenSmoothing")
        screenBoost = d.double(forKey: "screenBoost")
        screenFPS = d.integer(forKey: "screenFPS")
        fireBrightness = d.double(forKey: "fireBrightness")
        fireFlicker = d.double(forKey: "fireFlicker")
        musicStyle = MusicStyle(rawValue: d.string(forKey: "musicStyle") ?? "") ?? .spectrum
        musicPalette = MusicPalette(rawValue: d.string(forKey: "musicPalette") ?? "") ?? .warm
        musicSensitivity = d.double(forKey: "musicSensitivity")
        musicPulseColor = RGB(hex: d.string(forKey: "musicPulseColor") ?? "") ?? RGB(r: 1, g: 0.6, b: 0)
        musicBassColor = RGB(hex: d.string(forKey: "musicBassColor") ?? "") ?? RGB(r: 1, g: 0.13, b: 0)
        musicTrebleColor = RGB(hex: d.string(forKey: "musicTrebleColor") ?? "") ?? RGB(r: 0.16, g: 0.36, b: 1)
        musicBrightness = d.double(forKey: "musicBrightness")
        sunScheduleEnabled = d.bool(forKey: "sunScheduleEnabled")
        latitude = d.object(forKey: "latitude") as? Double
        longitude = d.object(forKey: "longitude") as? Double
        sunsetOffsetMinutes = d.integer(forKey: "sunsetOffset")
        sunriseOffsetMinutes = d.integer(forKey: "sunriseOffset")
        offOnSleep = d.bool(forKey: "offOnSleep")
        offOnLock = d.bool(forKey: "offOnLock")
        offOnDisplaySleep = d.bool(forKey: "offOnDisplaySleep")
        waitForUnlock = d.bool(forKey: "waitForUnlock")
        lastOn = d.bool(forKey: "lastOn")
        didImportPrismatik = d.bool(forKey: "didImportPrismatik")
    }

    var zones: [CGRect] { customZones ?? layout.zones() }

    /// Tiles in the menu: Evening, Night, then the user's presets.
    var scenes: [LightScene] { [.evening, .night] + presets.map { .custom($0.id) } }

    func exists(_ scene: LightScene) -> Bool {
        guard case .custom(let id) = scene else { return true }
        return presets.contains { $0.id == id }
    }

    private func presetIndex(_ scene: LightScene) -> Int? {
        guard case .custom(let id) = scene else { return nil }
        return presets.firstIndex { $0.id == id }
    }

    func name(of scene: LightScene) -> String {
        switch scene {
        case .evening: "Evening"
        case .night: "Night"
        case .custom: presetIndex(scene).map { presets[$0].name } ?? "Preset"
        }
    }

    func color(of scene: LightScene) -> RGB {
        switch scene {
        case .evening: eveningColor
        case .night: nightColor
        case .custom: presetIndex(scene).map { presets[$0].rgb } ?? eveningColor
        }
    }

    func brightness(of scene: LightScene) -> Double {
        switch scene {
        case .evening: eveningBrightness
        case .night: nightBrightness
        case .custom: presetIndex(scene).map { presets[$0].brightness } ?? eveningBrightness
        }
    }

    func setColor(_ c: RGB, for scene: LightScene) {
        switch scene {
        case .evening: eveningColor = c
        case .night: nightColor = c
        case .custom: if let i = presetIndex(scene) { presets[i].color = c.hex }
        }
    }

    func setBrightness(_ b: Double, for scene: LightScene) {
        switch scene {
        case .evening: eveningBrightness = b
        case .night: nightBrightness = b
        case .custom: if let i = presetIndex(scene) { presets[i].brightness = b }
        }
    }

    /// Applies what Prismatik was set to. Returns a short summary for the UI.
    @discardableResult
    func apply(_ p: PrismatikSettings) -> String {
        var parts: [String] = []
        if let port = p.port { portPath = port; parts.append("port") }
        if let baud = p.baudRate { baudRate = baud }
        if let order = p.colorOrder { colorOrder = order }
        if let g = p.gamma { gamma = (g * 100).rounded() / 100; parts.append("gamma") }
        if let e = p.evening { eveningColor = e.color; eveningBrightness = e.brightness; parts.append("evening colour") }
        if let n = p.night { nightColor = n.color; nightBrightness = n.brightness; parts.append("night colour") }
        if let b = p.boost { screenBoost = min(2, b) }
        if let z = p.zones, !z.isEmpty { customZones = z; parts.append("\(z.count) zones") }
        didImportPrismatik = true
        return parts.isEmpty ? "Nothing to import" : "Imported " + parts.joined(separator: ", ")
    }

    /// Reuses the location saved by the SoundSticks app, if any, so the sun schedule works at once.
    func importLocationFromSoundSticks() {
        guard latitude == nil, let other = UserDefaults(suiteName: "local.soundsticks.controller"),
              let lat = other.object(forKey: "latitude") as? Double,
              let lon = other.object(forKey: "longitude") as? Double else { return }
        latitude = lat
        longitude = lon
        Log.info("Location taken from SoundSticks")
    }

    private func save<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) { d.set(data, forKey: key) } else { d.removeObject(forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ d: UserDefaults) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func deviceChanged() { onDeviceChange?() }
    private func outputChanged() { onOutputChange?() }
    private func zonesChanged() { onZonesChange?() }
    private func scheduleChanged() { onScheduleChange?() }
    private func holdsChanged() { onHoldsChange?() }
}
