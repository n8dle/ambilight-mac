import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            LightsSettings().tabItem { Label("Lights", systemImage: "lightbulb.led.wide") }
            DeviceSettings().tabItem { Label("Device", systemImage: "cable.connector") }
            ScheduleSettings().tabItem { Label("Schedule", systemImage: "sun.horizon") }
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 480, height: 620)
    }
}

// MARK: - Lights

struct LightsSettings: View {
    @Environment(Preferences.self) private var prefs

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                colorRow(.evening)
                brightnessRow($prefs.eveningBrightness)
            } header: {
                Text("Evening")
            } footer: {
                Text("From sunset, or whenever you switch the lights on.")
            }

            Section {
                Toggle("Switch to night colour", isOn: $prefs.nightEnabled)
                    .settingsRow()
                if prefs.nightEnabled {
                    DatePicker("Starts at", selection: minutesBinding($prefs.nightStartMinutes), displayedComponents: .hourAndMinute)
                        .settingsRow()
                    colorRow(.night)
                    brightnessRow($prefs.nightBrightness)
                }
            } header: {
                Text("Night")
            } footer: {
                Text("Fades from the evening colour at this time and lasts until morning.")
            }

            Section {
                // Rows look presets up by id: a row may still redraw after its preset is deleted,
                // and the delete button must not read the array it is changing.
                ForEach(prefs.presets) { preset in
                    let id = preset.id
                    HStack(spacing: 8) {
                        TextField("Name", text: Binding(
                            get: { prefs.presets.first { $0.id == id }?.name ?? "" },
                            set: { name in updatePreset(id) { $0.name = name } }))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                        ColorPicker("", selection: Binding(
                            get: { Color(rgb: prefs.presets.first { $0.id == id }?.rgb ?? .black) },
                            set: { new in
                                guard let rgb = RGB(new), rgb.maxComponent > 0.01 else { return }
                                updatePreset(id) { $0.color = rgb.normalized.color.hex }
                            }), supportsOpacity: false)
                            .labelsHidden()
                        Button {
                            prefs.presets.removeAll { $0.id == id }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("Delete preset")
                    }
                    .settingsRow()
                }
                Button("Add Preset") {
                    prefs.presets.append(ColorPreset(name: "Preset \(prefs.presets.count + 1)", color: "#FFFFFF", brightness: 0.5))
                }
                .settingsRow()
            } header: {
                Text("Your presets")
            } footer: {
                Text("Shown next to Evening and Night in the menu. A preset you pick stays on until the schedule's next change (sunset, night or sunrise).")
            }

            Section {
                LabeledContent("Brightness \(Int((prefs.fireBrightness * 100).rounded()))%") {
                    Slider(value: $prefs.fireBrightness, in: 0.02...1)
                }
                .settingsRow()
                LabeledContent("Flicker") {
                    Slider(value: $prefs.fireFlicker, in: 0...1)
                }
                .settingsRow()
            } header: {
                Text("Fire mode")
            } footer: {
                Text("Embers and flames that drift around the screen like a fireplace.")
            }

            Section {
                Picker("Style", selection: $prefs.musicStyle) {
                    ForEach(MusicStyle.allCases) { Text($0.name).tag($0) }
                }
                .settingsRow()
                Picker("Spectrum colours", selection: $prefs.musicPalette) {
                    ForEach(MusicPalette.allCases) { Text($0.name).tag($0) }
                }
                .settingsRow()
                if prefs.musicPalette == .custom {
                    musicColorRow("Bass", $prefs.musicBassColor)
                    musicColorRow("Treble", $prefs.musicTrebleColor)
                }
                LabeledContent("Spectrum") {
                    // Bass on the left, treble on the right.
                    Capsule()
                        .fill(LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 0.1).map {
                            Color(rgb: prefs.musicPalette.color(at: $0, bass: prefs.musicBassColor, treble: prefs.musicTrebleColor))
                        }, startPoint: .leading, endPoint: .trailing))
                        .frame(width: 160, height: 10)
                }
                .labeledContentStyle(.centeredRow)
                .settingsRow()
                musicColorRow("Pulse colour", $prefs.musicPulseColor)
                LabeledContent("Sensitivity") {
                    Slider(value: $prefs.musicSensitivity, in: 0...1)
                }
                .settingsRow()
                LabeledContent("Privacy") {
                    Button("Open Settings…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                }
                .labeledContentStyle(.centeredRow)
                .settingsRow()
            } header: {
                Text("Music mode")
            } footer: {
                Text("Listens to the sound your Mac plays (all apps, any output), never the microphone. macOS asks once for “System Audio Recording”; if the lights don't react, allow Ambilight under Privacy & Security → Screen & System Audio Recording.")
            }

            Section {
                Picker("Frame rate", selection: $prefs.screenFPS) {
                    ForEach([20, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                }
                .settingsRow()
                LabeledContent("Speed") {
                    // Slow and smooth on the left, fast on the right (same as the menu).
                    Slider(value: Binding(get: { 1 - prefs.screenSmoothing }, set: { prefs.screenSmoothing = 1 - $0 }), in: 0...1)
                }
                .settingsRow()
                LabeledContent("Boost dim colours \(Int((prefs.screenBoost * 100).rounded()))%") {
                    Slider(value: $prefs.screenBoost, in: 0...2)
                }
                .settingsRow()
            } header: {
                Text("Screen mode")
            } footer: {
                Text("The screen is captured at 160 px wide on the GPU and only when it changes, so the cost stays low. Boost lifts dark scenes, like Prismatik's over-brighten.")
            }
        }
        .formStyle(.grouped)
    }

    private func updatePreset(_ id: UUID, _ change: (inout ColorPreset) -> Void) {
        guard let i = prefs.presets.firstIndex(where: { $0.id == id }) else { return }
        change(&prefs.presets[i])
    }

    private func colorRow(_ scene: LightScene) -> some View {
        LabeledContent("Colour") {
            HStack(spacing: 8) {
                Text(prefs.color(of: scene).hex)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                ColorPicker("", selection: Binding(
                    get: { Color(rgb: prefs.color(of: scene)) },
                    set: { new in
                        guard let rgb = RGB(new), rgb.maxComponent > 0.01 else { return }
                        prefs.setColor(rgb.normalized.color, for: scene)
                    }), supportsOpacity: false)
                    .labelsHidden()
            }
        }
        .labeledContentStyle(.centeredRow)
        .settingsRow()
    }

    private func musicColorRow(_ title: String, _ value: Binding<RGB>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text(value.wrappedValue.hex)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                ColorPicker("", selection: Binding(
                    get: { Color(rgb: value.wrappedValue) },
                    set: { new in
                        guard let rgb = RGB(new), rgb.maxComponent > 0.01 else { return }
                        value.wrappedValue = rgb.normalized.color
                    }), supportsOpacity: false)
                    .labelsHidden()
            }
        }
        .labeledContentStyle(.centeredRow)
        .settingsRow()
    }

    private func brightnessRow(_ value: Binding<Double>) -> some View {
        LabeledContent("Brightness \(Int((value.wrappedValue * 100).rounded()))%") {
            Slider(value: value, in: 0.02...1)
        }
        .settingsRow()
    }

    private func minutesBinding(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minutes.wrappedValue) * 60) },
            set: { date in
                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}

// MARK: - Device

struct DeviceSettings: View {
    @Environment(Preferences.self) private var prefs
    @Environment(LightEngine.self) private var engine
    @State private var ports: [SerialPortInfo] = []
    @State private var importNote: String?

    private static let rainbow: [RGB] = (0..<64).map { i in
        let h = Double(i % 12) / 12
        let c = NSColor(hue: h, saturation: 0.85, brightness: 1, alpha: 1)
        return RGB(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
    }

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle().fill(engine.deviceStatus.color).frame(width: 6, height: 6)
                        Text(statusText).foregroundStyle(.secondary)
                    }
                }
                .settingsRow()
                if let detail = engine.deviceStatus.detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                LabeledContent("Port") {
                    HStack {
                        Picker("", selection: $prefs.portPath) {
                            Text("Automatic").tag("")
                            ForEach(ports) { Text("\($0.name) — \(($0.path as NSString).lastPathComponent)").tag($0.path) }
                            if !prefs.portPath.isEmpty, !ports.contains(where: { $0.path == prefs.portPath }) {
                                Text("\((prefs.portPath as NSString).lastPathComponent) (not connected)").tag(prefs.portPath)
                            }
                        }
                        .labelsHidden()
                        Button {
                            ports = SerialPorts.list()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("Refresh ports")
                    }
                }
                .labeledContentStyle(.centeredRow)
                .settingsRow()
                Picker("Speed", selection: $prefs.baudRate) {
                    ForEach([57_600, 115_200, 230_400, 460_800], id: \.self) { Text("\($0) baud").tag($0) }
                }
                .settingsRow()
                Picker("Colour order", selection: $prefs.colorOrder) {
                    ForEach(ColorOrder.allCases) { Text($0.rawValue).tag($0) }
                }
                .settingsRow()
                LabeledContent(String(format: "Gamma %.1f", prefs.gamma)) {
                    Slider(value: $prefs.gamma, in: 1...3, step: 0.1)
                }
                .settingsRow()
            } header: {
                Text("Adalight controller")
            } footer: {
                Text("If the board moves to another USB port it is found again by its USB ID.")
            }

            Section {
                AmbientPreview(colors: Self.rainbow, zones: engine.zones, numbered: true)
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                if prefs.customZones != nil {
                    LabeledContent("Zones") {
                        HStack {
                            Text("\(engine.zones.count) from Prismatik").foregroundStyle(.secondary)
                            Button("Use Generated") { prefs.customZones = nil }
                        }
                    }
                    .labeledContentStyle(.centeredRow)
                    .settingsRow()
                } else {
                    countRow("Top", $prefs.layout.top)
                    countRow("Left", $prefs.layout.left)
                    countRow("Right", $prefs.layout.right)
                    countRow("Bottom left", $prefs.layout.bottomLeft)
                    countRow("Bottom right", $prefs.layout.bottomRight)
                    LabeledContent("Stand gap \(Int((prefs.layout.bottomGap * 100).rounded()))%") {
                        Slider(value: $prefs.layout.bottomGap, in: 0...0.6)
                    }
                    .settingsRow()
                    LabeledContent("Zone depth \(Int((prefs.layout.depth * 100).rounded()))%") {
                        Slider(value: $prefs.layout.depth, in: 0.04...0.3)
                    }
                    .settingsRow()
                }
                LabeledContent("LEDs") {
                    HStack {
                        Text("\(engine.zones.count)").foregroundStyle(.secondary)
                        Button(engine.isTesting ? "Testing…" : "Test Order") { engine.runTest() }
                            .disabled(engine.isTesting)
                    }
                }
                .labeledContentStyle(.centeredRow)
                .settingsRow()
            } header: {
                Text("LED layout")
            } footer: {
                Text("The strip starts at the bottom centre and runs clockwise as seen from the front. “Test Order” lights the LEDs one by one.")
            }

            if PrismatikSettings.isInstalled {
                Section {
                    LabeledContent("Prismatik") {
                        Button("Import Settings") {
                            if let p = PrismatikSettings.load() { importNote = prefs.apply(p) }
                        }
                    }
                    .labeledContentStyle(.centeredRow)
                    .settingsRow()
                    if let importNote { Text(importNote).foregroundStyle(.secondary) }
                } footer: {
                    Text("Port, gamma, evening/night mood-lamp colours and zones from ~/.Prismatik.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { ports = SerialPorts.list() }
    }

    private var statusText: String {
        if case .connected(let name) = engine.deviceStatus { return "Connected · \(name)" }
        return engine.deviceStatus.text
    }

    private func countRow(_ title: String, _ value: Binding<Int>) -> some View {
        Stepper("\(title): \(value.wrappedValue)", value: value, in: 0...150)
            .settingsRow()
    }
}

// MARK: - Schedule

struct ScheduleSettings: View {
    @Environment(Preferences.self) private var prefs
    @Environment(Automation.self) private var automation
    @State private var latText = ""
    @State private var lonText = ""
    @State private var locating = false
    @State private var locationError: String?

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Toggle("Lights only after dark", isOn: $prefs.sunScheduleEnabled)
                    .settingsRow()
                if prefs.sunScheduleEnabled {
                    LabeledContent("Location") {
                        HStack {
                            Text(locationSummary).foregroundStyle(.secondary)
                            Button(locating ? "Locating…" : "Use My Location", action: locate).disabled(locating)
                        }
                    }
                    .labeledContentStyle(.centeredRow)
                    .settingsRow()
                    TextField("Latitude", text: $latText)
                        .multilineTextAlignment(.trailing)
                        .onSubmit(saveManual)
                        .settingsRow()
                    TextField("Longitude", text: $lonText)
                        .multilineTextAlignment(.trailing)
                        .onSubmit(saveManual)
                        .settingsRow()
                    if let locationError { Text(locationError).foregroundStyle(.red) }
                    Picker("Turn on", selection: $prefs.sunsetOffsetMinutes) {
                        offsetOptions(event: "sunset", current: prefs.sunsetOffsetMinutes)
                    }
                    .settingsRow()
                    Picker("Turn off", selection: $prefs.sunriseOffsetMinutes) {
                        offsetOptions(event: "sunrise", current: prefs.sunriseOffsetMinutes)
                    }
                    .settingsRow()
                    if let rise = automation.todaySunrise, let set = automation.todaySunset {
                        LabeledContent("Today", value: "Sunrise \(rise.formatted(date: .omitted, time: .shortened)) · Sunset \(set.formatted(date: .omitted, time: .shortened))")
                            .settingsRow()
                    }
                    LabeledContent("Next", value: automation.nextEventDescription)
                        .settingsRow()
                }
            } header: {
                Text("Daylight")
            } footer: {
                Text("Lights stay off during the day and come on after sunset. Sun times are calculated on this Mac; your location is looked up only when you press “Use My Location”.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            latText = prefs.latitude.map { String($0) } ?? ""
            lonText = prefs.longitude.map { String($0) } ?? ""
        }
    }

    private var locationSummary: String {
        guard let lat = prefs.latitude, let lon = prefs.longitude else { return "Not set" }
        return String(format: "%.2f, %.2f", lat, lon)
    }

    /// At the event, or 15–60 minutes before/after it; keeps an older custom value selectable.
    @ViewBuilder
    private func offsetOptions(event: String, current: Int) -> some View {
        let values = Set(stride(from: -60, through: 60, by: 15)).union([current]).sorted()
        ForEach(values, id: \.self) { minutes in
            Text(minutes == 0 ? "At \(event)" : "\(abs(minutes)) min \(minutes < 0 ? "before" : "after") \(event)").tag(minutes)
        }
    }

    private func saveManual() {
        guard let lat = Double(latText.replacingOccurrences(of: ",", with: ".")), (-90...90).contains(lat),
              let lon = Double(lonText.replacingOccurrences(of: ",", with: ".")), (-180...180).contains(lon) else {
            locationError = "Enter latitude (−90…90) and longitude (−180…180)."
            return
        }
        locationError = nil
        prefs.latitude = lat
        prefs.longitude = lon
    }

    private func locate() {
        locating = true
        locationError = nil
        AppController.shared.location.requestOnce { result in
            locating = false
            switch result {
            case .success(let c):
                prefs.latitude = c.latitude
                prefs.longitude = c.longitude
                latText = String(c.latitude)
                lonText = String(c.longitude)
            case .failure(let error):
                locationError = error.localizedDescription
            }
        }
    }
}

// MARK: - General

struct GeneralSettings: View {
    @Environment(Preferences.self) private var prefs
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }

    var body: some View {
        @Bindable var prefs = prefs
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                    .settingsRow()
                if let loginError { Text(loginError).foregroundStyle(.red) }
            } footer: {
                Text("Lights come on when the Mac starts (after dark) and switch off when it shuts down.")
            }

            Section {
                Toggle("Mac goes to sleep", isOn: $prefs.offOnSleep)
                    .settingsRow()
                Toggle("Screen is locked", isOn: $prefs.offOnLock)
                    .settingsRow()
                Toggle("Display turns off", isOn: $prefs.offOnDisplaySleep)
                    .settingsRow()
                Toggle("Wait for login after wake", isOn: $prefs.waitForUnlock)
                    .settingsRow()
            } header: {
                Text("Switch off when")
            } footer: {
                Text("Before sleep the port is released, and it is opened fresh on wake, so the strip comes back without restarting anything. With “Wait for login”, nothing happens at the lock screen: the strip comes on once you've entered your password.")
            }

            Section {
                LabeledContent("Log file") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Log.fileURL]) }
                }
                .labeledContentStyle(.centeredRow)
                .settingsRow()
                LabeledContent("Version", value: version)
                    .settingsRow()
                LabeledContent("Protocol") {
                    Link("Adalight (Prismatik)", destination: URL(string: "https://github.com/psieg/Lightpack")!)
                }
                .settingsRow()
            } header: {
                Text("About")
            }
        }
        .formStyle(.grouped)
    }
}
