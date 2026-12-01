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
                valueRow("Warmth", value: nil)
                GradientSlider(value: Warmth.position(of: color),
                               track: LinearGradient(colors: Warmth.stops.map(Color.init(rgb:)), startPoint: .leading, endPoint: .trailing)) {
                    prefs.setColor(Warmth.color(at: $0), for: scene)
                }
            } else {
                // Own presets: any hue, keeping the preset's saturation.
                let hsb = Self.hsb(color)
                valueRow("Color", value: nil)
                GradientSlider(value: hsb.hue * 100, track: Self.rainbow) {
                    prefs.setColor(Self.rgb(hue: $0 / 100, saturation: max(hsb.saturation, 0.05)), for: scene)
                }
            }

            valueRow("Brightness", value: "\(Int((prefs.brightness(of: scene) * 100).rounded()))%")
            brightnessSlider(Binding(get: { prefs.brightness(of: scene) },
                                     set: { prefs.setBrightness($0, for: scene) }))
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
            valueRow("Brightness", value: "\(Int((prefs.fireBrightness * 100).rounded()))%")
            brightnessSlider($prefs.fireBrightness)

            valueRow("Flicker", value: nil)
            iconSlider($prefs.fireFlicker, in: 0...1, from: "flame", to: "flame.fill")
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
                valueRow("Color", value: nil)
                GradientSlider(value: hsb.hue * 100, track: Self.rainbow) {
                    prefs.musicPulseColor = Self.rgb(hue: $0 / 100, saturation: max(hsb.saturation, 0.05))
                }
            }

            valueRow("Brightness", value: "\(Int((prefs.musicBrightness * 100).rounded()))%")
            brightnessSlider($prefs.musicBrightness)

            valueRow("Sensitivity", value: nil)
            iconSlider($prefs.musicSensitivity, in: 0...1, from: "speaker.wave.1.fill", to: "speaker.wave.3.fill")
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

            valueRow("Brightness", value: "\(Int((prefs.screenBrightness * 100).rounded()))%")
            brightnessSlider($prefs.screenBrightness)

            valueRow("Speed", value: nil)
            // Slower (smoother) on the left, faster on the right.
            iconSlider(Binding(get: { 1 - prefs.screenSmoothing }, set: { prefs.screenSmoothing = 1 - $0 }),
                       in: 0...1, from: "tortoise", to: "hare")
        }
    }

    // MARK: Helpers

    private func valueRow(_ title: String, value: String?) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.callout)
            Spacer()
            if let value {
                Text(value)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, -5)
    }

    private func brightnessSlider(_ value: Binding<Double>) -> some View {
        iconSlider(value, in: 0.02...1, from: "sun.min.fill", to: "sun.max.fill")
    }

    /// Native slider between two icons. The icons sit in fixed-width slots so every slider in the
    /// panel has the same track width and the icons line up in columns.
    private func iconSlider(_ value: Binding<Double>, in range: ClosedRange<Double>, from: String, to: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: from).foregroundStyle(.secondary).frame(width: 22)
            Slider(value: value, in: range)
            Image(systemName: to).foregroundStyle(.secondary).frame(width: 22)
        }
        .font(.system(size: 13))
    }
}
