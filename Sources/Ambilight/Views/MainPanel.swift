import AppKit
import SwiftUI

/// Control panel shown inside the status-bar menu. Layout follows the system menu-bar menus
/// (Sound, Wi-Fi) and the SoundSticks app: bold title, section headers, no nested cards.
struct MainPanel: View {
    var onSizeChange: (CGSize) -> Void = { _ in }

    @Environment(LightEngine.self) private var engine
    @Environment(Preferences.self) private var prefs
    @Environment(Automation.self) private var automation
    @Environment(\.openSettings) private var openSettings

    private let inset: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            AmbientPreview(colors: engine.preview, zones: engine.zones)
                .frame(height: 150)
                .padding(.horizontal, inset)
            power
                .padding(.top, 14)
            SegmentedControl(labels: LightMode.allCases.map(\.name),
                             selected: LightMode.allCases.firstIndex(of: prefs.mode) ?? 0) {
                prefs.mode = LightMode.allCases[$0]
            }
            .controlSize(.large)  // capsule shape on macOS 26
            .padding(.horizontal, inset)
            .padding(.top, 12)
            Group {
                switch prefs.mode {
                case .color: colorControls
                case .fire: fireControls
                case .music: musicControls
                case .screen: screenControls
                }
            }
            .padding(.horizontal, inset)
            .padding(.top, 14)
        }
        .padding(.top, 6)
        .padding(.bottom, 12)  // space before the Settings… item (no separator)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { geo in
            Color.clear.onChange(of: geo.size, initial: true) { _, size in onSizeChange(size) }
        })
        // Controls use the system secondary label colour instead of the accent blue.
        .tint(Color(nsColor: .secondaryLabelColor))
        // The "Settings…" menu item is AppKit; it needs SwiftUI's action to open the Settings scene.
        .onAppear { AppController.shared.openSettingsAction = openSettings }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Ambilight").font(.headline)
                Spacer()
                Circle().fill(engine.deviceStatus.color).frame(width: 6, height: 6)
                Text(engine.deviceStatus.text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let detail = engine.deviceStatus.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, inset)
        .padding(.bottom, 10)
    }

    // MARK: Power

    private var power: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Lights").font(.body.weight(.semibold))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { engine.isOn }, set: {
                prefs.lastOn = $0
                engine.setOn($0, reason: "menu")
            }))
            .toggleStyle(.switch)
            .labelsHidden()
        }
        .padding(.horizontal, inset)
    }

    private var subtitle: String {
        if engine.isTesting { return "Testing LEDs…" }
        if engine.isOn, engine.holds.contains(.lock) { return "Off while the screen is locked" }
        if engine.isOn, engine.holds.contains(.displaySleep) { return "Off while the display sleeps" }
        let next = automation.nextEventDescription
        return next.isEmpty ? (engine.isOn ? "On" : "Off") : next
    }

    // MARK: Colour mode

    private var colorControls: some View {
        let scene = engine.scene
        let color = prefs.color(of: scene)
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(prefs.scenes) { s in sceneTile(s, selected: s == scene) }
            }
            .padding(.horizontal, -3)  // tiles carry a 3 pt ring margin; keep their edges on the panel inset

            if scene.isScheduled {
                // Evening and Night: warm colours only, fine-grained.
                colorRow("Warmth", color) { prefs.setColor($0, for: scene) }
                GradientSlider(value: Warmth.position(of: color),
                               track: LinearGradient(colors: Warmth.stops.map(Color.init(rgb:)), startPoint: .leading, endPoint: .trailing)) {
                    prefs.setColor(Warmth.color(at: $0), for: scene)
                }
            } else {
                // Own presets: any hue, keeping the preset's saturation.
                let hsb = Self.hsb(color)
                colorRow("Color", color) { prefs.setColor($0, for: scene) }
                GradientSlider(value: hsb.hue * 100, track: Self.rainbow) {
                    prefs.setColor(Self.rgb(hue: $0 / 100, saturation: max(hsb.saturation, 0.05)), for: scene)
                }
            }

            let brightness = Binding(get: { prefs.brightness(of: scene) }, set: { prefs.setBrightness($0, for: scene) })
            percentRow("Brightness", brightness, in: Self.brightnessRange)
            brightnessSlider(brightness)
        }
    }

    /// Scene tile: the scene's colour as a soft gradient, its name and (Evening/Night) when it starts.
    /// The scene in use gets an outer ring with a small gap, in the system label colour.
    private func sceneTile(_ s: LightScene, selected: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let c = prefs.color(of: s)
        // Light, vivid tiles (brightness only shades them a little) so the label stays readable.
        let base = c.scaled(0.82 + 0.18 * prefs.brightness(of: s))
        let top = base.mixed(to: RGB(r: 1, g: 1, b: 1), 0.38)
        let bottom = base.mixed(to: RGB(r: 1, g: 1, b: 1), 0.12)
        let label = Self.labelColor(on: top.mixed(to: bottom, 0.5))
        let name = prefs.name(of: s)
        return Button { engine.select(scene: s) } label: {
            ZStack {
                LinearGradient(colors: [Color(rgb: top), Color(rgb: bottom)], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 0) {
                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    if let start = sceneStart(s) {
                        Text(start).font(.caption2.weight(.medium)).opacity(0.8)
                    }
                }
                .padding(.horizontal, 4)
                .foregroundStyle(label)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.black.opacity(0.12)))  // same faint edge as the slider tracks
            .frame(height: 40)
            .padding(3)
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(selected ? Color.primary : .clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
        .opacity(s == .night && !prefs.nightEnabled ? 0.5 : 1)
        .accessibilityLabel("\(name) preset")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sceneStart(_ s: LightScene) -> String? {
        switch s {
        case .evening:
            return prefs.sunScheduleEnabled ? "from sunset" : "manual"
        case .night:
            guard prefs.nightEnabled else { return "off" }
            let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(prefs.nightStartMinutes) * 60)
            return "from \(date.formatted(date: .omitted, time: .shortened))"
        case .custom:
            return nil
        }
    }

    /// Black or white, whichever contrasts more with the tile (WCAG relative luminance).
    private static func labelColor(on c: RGB) -> Color {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
        let onBlack = (l + 0.05) / 0.05, onWhite = 1.05 / (l + 0.05)
        return onBlack >= onWhite ? Color.black.opacity(0.88) : .white
    }

    private static let rainbow = LinearGradient(
        colors: stride(from: 0.0, through: 1.0, by: 1.0 / 6).map { Color(hue: $0, saturation: 1, brightness: 1) },
        startPoint: .leading, endPoint: .trailing)

    private static func hsb(_ c: RGB) -> (hue: Double, saturation: Double) {
        let ns = NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
        return (Double(ns.hueComponent), Double(ns.saturationComponent))
    }

    private static func rgb(hue: Double, saturation: Double) -> RGB {
        let ns = NSColor(hue: min(hue, 0.999), saturation: saturation, brightness: 1, alpha: 1).usingColorSpace(.sRGB)!
        return RGB(r: Double(ns.redComponent), g: Double(ns.greenComponent), b: Double(ns.blueComponent))
    }

    // MARK: Fire mode

    @ViewBuilder
    private var fireControls: some View {
        @Bindable var prefs = prefs
        VStack(alignment: .leading, spacing: 10) {
            percentRow("Brightness", $prefs.fireBrightness, in: Self.brightnessRange)
            brightnessSlider($prefs.fireBrightness)

            percentRow("Flicker", $prefs.fireFlicker)
            Slider(value: $prefs.fireFlicker, in: 0...1)
        }
    }

    // MARK: Music mode

    @ViewBuilder
    private var musicControls: some View {
        @Bindable var prefs = prefs
        VStack(alignment: .leading, spacing: 10) {
            if let issue = engine.audioIssue {
                Text(issue).font(.subheadline).foregroundStyle(.red)
            }
            SegmentedControl(labels: MusicStyle.allCases.map(\.name),
                             selected: MusicStyle.allCases.firstIndex(of: prefs.musicStyle) ?? 0) {
                prefs.musicStyle = MusicStyle.allCases[$0]
            }
            .controlSize(.large)  // same capsule shape as the mode switch above

            if prefs.musicStyle == .pulse {
                // Pulse has its own colour, separate from the Color presets.
                let hsb = Self.hsb(prefs.musicPulseColor)
                colorRow("Color", prefs.musicPulseColor) { prefs.musicPulseColor = $0 }
                GradientSlider(value: hsb.hue * 100, track: Self.rainbow) {
                    prefs.musicPulseColor = Self.rgb(hue: $0 / 100, saturation: max(hsb.saturation, 0.05))
                }
            }

            percentRow("Brightness", $prefs.musicBrightness, in: Self.brightnessRange)
            brightnessSlider($prefs.musicBrightness)

            percentRow("Sensitivity", $prefs.musicSensitivity)
            Slider(value: $prefs.musicSensitivity, in: 0...1)
        }
    }

    // MARK: Screen mode

    @ViewBuilder
    private var screenControls: some View {
        @Bindable var prefs = prefs
        VStack(alignment: .leading, spacing: 10) {
            switch engine.captureIssue {
            case .permission:
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "rectangle.dashed.badge.record").foregroundStyle(.secondary)
                    Text("Allow Screen Recording to follow the screen.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Allow…") { engine.requestScreenPermission() }
                }
            case .failed(let message):
                Text(message).font(.subheadline).foregroundStyle(.red)
            case nil:
                EmptyView()
            }

            percentRow("Brightness", $prefs.screenBrightness, in: Self.brightnessRange)
            brightnessSlider($prefs.screenBrightness)

            // Slower (smoother) on the left, faster on the right.
            let speed = Binding(get: { 1 - prefs.screenSmoothing }, set: { prefs.screenSmoothing = 1 - $0 })
            percentRow("Speed", speed)
            Slider(value: speed, in: 0...1)
        }
    }

    // MARK: Helpers

    private static let brightnessRange = 0.02...1.0

    /// Title on the left, the value on the right; click the value to type or paste a new one.
    private func valueRow(_ title: String, text: String, commit: @escaping (String) -> Bool) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout)
            Spacer()
            EditableValue(text: text, commit: commit)
        }
        .padding(.bottom, -5)
    }

    /// Value shown in percent without the sign (“55”); typed as “55”, “55%” or “55,5”.
    private func percentRow(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double> = 0...1) -> some View {
        valueRow(title, text: "\(Int((value.wrappedValue * 100).rounded()))") { input in
            let s = input.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: ".")
                .trimmingCharacters(in: .whitespaces)
            guard let p = Double(s), p.isFinite else { return false }
            value.wrappedValue = min(range.upperBound, max(range.lowerBound, p / 100))
            return true
        }
    }

    /// Colour shown as a hex code without “#” (“FF9A04”); typed as “FF9A04”, “#ff9a04” or “F90”.
    private func colorRow(_ title: String, _ color: RGB, set: @escaping (RGB) -> Void) -> some View {
        valueRow(title, text: String(color.hex.dropFirst())) { input in
            var s = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
            if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
            guard s.count == 6, let c = RGB(hex: "#" + s), c.maxComponent > 0.01 else { return false }
            set(c.normalized.color)  // intensity is the Brightness setting
            return true
        }
    }

    private func brightnessSlider(_ value: Binding<Double>) -> some View {
        Slider(value: value, in: Self.brightnessRange)
    }
}
