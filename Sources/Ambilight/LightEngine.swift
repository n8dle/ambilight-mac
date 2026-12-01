import AppKit
import Observation
import QuartzCore

/// Decides what the strip shows and drives it: on/off, a preset colour, fire, music or the screen, fades.
///
/// Work happens only while something changes: a short 30 Hz timer runs during fades, smoothing and the
/// fire animation and stops as soon as the output settles. A steady colour costs one tiny serial write
/// per second. Screen capture and the audio tap run only while their mode is on.
@Observable
@MainActor
final class LightEngine {
    /// Reasons the lights are forced off regardless of the on/off switch.
    enum Hold: Hashable { case sleep, lock, displaySleep, shutdown }

    enum CaptureIssue: Equatable {
        case permission
        case failed(String)
    }

    /// The main switch (manual or from the schedule).
    private(set) var isOn = false
    /// Scene in use (schedule or manual choice).
    private(set) var scene: LightScene = .evening
    private(set) var deviceStatus: AdalightDevice.Status = .closed
    private(set) var captureIssue: CaptureIssue?
    private(set) var audioIssue: String?
    /// Colours as they look (for the menu preview); updated only while `previewEnabled`.
    private(set) var preview: [RGB] = []
    private(set) var zones: [CGRect] = []
    private(set) var holds: Set<Hold> = []
    private(set) var isTesting = false

    var effectiveOn: Bool { isOn && holds.isEmpty }

    @ObservationIgnored var previewEnabled = false {
        didSet { if previewEnabled { updatePreview(force: true) } }
    }
    /// Scene the schedule wants right now (set by Automation).
    @ObservationIgnored var scheduledScene: () -> LightScene = { .evening }
    @ObservationIgnored var onPowerChange: ((Bool) -> Void)?

    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored let device = AdalightDevice()
    @ObservationIgnored private var sceneOverride: LightScene?
    @ObservationIgnored private var sampler: ScreenSampler?
    @ObservationIgnored private var music: MusicSource?
    @ObservationIgnored private var fire = FireEffect()
    /// Screen or music source currently running.
    @ObservationIgnored private var source: LightMode?
    @ObservationIgnored private var captureGeneration = 0

    // Output state, in "light" space (gamma applied, 0…1 per channel as sent to the strip).
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTick: CFTimeInterval = 0
    @ObservationIgnored private var level = 0.0
    @ObservationIgnored private var staticCurrent = RGB.black
    @ObservationIgnored private var staticTau = 0.12
    /// Per-LED colours from screen, fire or music, and their smoothed version.
    @ObservationIgnored private var dynamicTarget: [RGB] = []
    @ObservationIgnored private var dynamicCurrent: [RGB] = []
    @ObservationIgnored private var lastSent: [RGB] = []
    @ObservationIgnored private var testTask: Task<Void, Never>?
    @ObservationIgnored private var testFrame: [RGB]?

    init(prefs: Preferences) {
        self.prefs = prefs
    }

    func start() {
        device.onStatus = { [weak self] status in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wasConnected = if case .connected = self.deviceStatus { true } else { false }
                self.deviceStatus = status
                // Opening the port resets the board (~2 s), which swallows the fade-in; replay it.
                if case .connected = status, !wasConnected, self.effectiveOn, self.testFrame == nil {
                    self.level = 0
                    self.lastSent = []
                    self.animate()
                }
            }
        }
        device.onConnected = { [weak self] info in
            MainActor.assumeIsolated {
                guard let self, let vid = info.vendorID, let pid = info.productID else { return }
                if self.prefs.portVendorID != vid { self.prefs.portVendorID = vid }
                if self.prefs.portProductID != pid { self.prefs.portProductID = pid }
            }
        }
        prefs.onDeviceChange = { [weak self] in self?.applyDeviceConfig() }
        prefs.onOutputChange = { [weak self] in self?.update() }
        prefs.onZonesChange = { [weak self] in self?.reloadZones() }
        applyDeviceConfig()
        reloadZones()
        scene = scheduledScene()
        staticCurrent = staticTarget

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartSource(.screen) }
        }
    }

    // MARK: - Controls

    func setOn(_ on: Bool, reason: String) {
        if on != isOn { Log.info("Lights \(on ? "on" : "off") (\(reason))") }
        isOn = on
        update()
    }

    /// Manual scene choice; lasts until the next schedule event.
    func select(scene s: LightScene) {
        sceneOverride = s
        refreshScene(slow: false)
    }

    /// Re-reads the scheduled scene (dropping a manual choice when `resetOverride`).
    func refreshScene(slow: Bool, resetOverride: Bool = false) {
        if resetOverride { sceneOverride = nil }
        let s = sceneOverride ?? scheduledScene()
        if s != scene {
            Log.info("Scene: \(prefs.name(of: s))")
            scene = s
            staticTau = slow ? 1.2 : 0.25
        }
        update()
    }

    func hold(_ h: Hold) {
        guard !holds.contains(h) else { return }
        holds.insert(h)
        Log.info("Hold \(h)")
        update()
    }

    func release(_ h: Hold) {
        guard holds.contains(h) else { return }
        holds.remove(h)
        Log.info("Release \(h)")
        update()
    }

    /// Black + close the port before the Mac sleeps, so it is reopened fresh on wake.
    func prepareForSleep(completion: @escaping () -> Void) {
        holds.insert(.sleep)
        stopAnimation()
        stopSource()
        level = 0
        lastSent = []
        device.blackout(close: true, completion: completion)
    }

    func shutdown() {
        holds.insert(.shutdown)
        stopAnimation()
        stopSource()
        device.blackoutAndCloseSync()
    }

    /// Lights LEDs one by one in strip order, to check the layout.
    func runTest() {
        testTask?.cancel()
        let n = zones.count
        guard n > 0 else { return }
        isTesting = true
        testTask = Task { @MainActor in
            for i in 0..<n {
                var frame = Array(repeating: RGB.black, count: n)
                frame[i] = RGB(r: 0.6, g: 0.6, b: 0.6)
                testFrame = frame
                send()
                try? await Task.sleep(nanoseconds: 140_000_000)
                if Task.isCancelled { break }
            }
            testFrame = nil
            isTesting = false
            lastSent = []
            send()
        }
    }

    func requestScreenPermission() {
        if !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    /// Called when the menu opens: picks up a permission granted in System Settings meanwhile.
    func recheckCapture() {
        if captureIssue == .permission, CGPreflightScreenCaptureAccess() { restartSource(.screen) }
    }

    // MARK: - State

    private func applyDeviceConfig() {
        device.update(config: .init(path: prefs.portPath, baudRate: prefs.baudRate, order: prefs.colorOrder,
                                    vendorID: prefs.portVendorID == 0 ? nil : prefs.portVendorID,
                                    productID: prefs.portProductID == 0 ? nil : prefs.portProductID))
        lastSent = []
        update()
    }

    private func reloadZones() {
        zones = prefs.zones
        dynamicCurrent = []
        dynamicTarget = []
        sampler?.update(zones: zones)
        updateMusicConfig()
        lastSent = []
        update()
    }

    private var staticTarget: RGB {
        prefs.color(of: scene).scaled(prefs.brightness(of: scene)).power(prefs.gamma)
    }

    private func update() {
        // A deleted preset falls back to the scheduled scene.
        if !prefs.exists(scene) {
            sceneOverride = nil
            scene = scheduledScene()
        }
        let mode = prefs.mode
        let wanted: LightMode? = effectiveOn && (mode == .screen || mode == .music) ? mode : nil
        if wanted != source {
            stopSource()
            if let wanted { startSource(wanted) }
        }
        // Leaving a per-LED mode: crossfade from its average to the preset colour.
        if mode == .color, !dynamicCurrent.isEmpty { dropDynamic() }
        updateMusicConfig()
        onPowerChange?(isOn)
        animate()
    }

    private func dropDynamic() {
        if !dynamicCurrent.isEmpty {
            let sum = dynamicCurrent.reduce(RGB.black) { RGB(r: $0.r + $1.r, g: $0.g + $1.g, b: $0.b + $1.b) }
            staticCurrent = sum.scaled(1 / Double(dynamicCurrent.count))
            staticTau = 0.4
        }
        dynamicTarget = []
        dynamicCurrent = []
    }

    // MARK: - Sources

    private func startSource(_ mode: LightMode) {
        source = mode
        captureGeneration += 1
        switch mode {
        case .screen: startCapture(generation: captureGeneration)
        case .music: startMusic(generation: captureGeneration)
        default: break
        }
    }

    private func stopSource() {
        guard let s = source else { return }
        source = nil
        captureGeneration += 1
        dropDynamic()
        switch s {
        case .screen:
            if captureIssue == .permission { captureIssue = nil }
            if let sampler {
                self.sampler = nil
                Task { await sampler.stop() }
            }
        case .music:
            music?.stop()
            music = nil
        default: break
        }
    }

    private func restartSource(_ mode: LightMode) {
        guard source == mode else { return }
        stopSource()
        if mode == .screen { captureIssue = nil }
        update()
    }

    // MARK: - Music

    private func startMusic(generation: Int) {
        if AdalightDevice.dryRun { return }  // UI snapshots: no audio tap
        let m = music ?? MusicSource()
        music = m
        m.onColors = { [weak self] colors in
            MainActor.assumeIsolated { self?.receive(colors, generation: generation) }
        }
        updateMusicConfig()
        do {
            try m.start()
            audioIssue = nil
        } catch {
            Log.info("Music: \(error.localizedDescription)")
            audioIssue = error.localizedDescription
            music = nil
        }
    }

    private func updateMusicConfig() {
        guard let music else { return }
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let aspect = bounds.height > 0 ? Double(bounds.width / bounds.height) : 16.0 / 9
        music.update(.init(style: prefs.musicStyle, palette: prefs.musicPalette, sensitivity: prefs.musicSensitivity,
                           pulseColor: prefs.musicPulseColor, bassColor: prefs.musicBassColor,
                           trebleColor: prefs.musicTrebleColor, positions: MusicSource.positions(of: zones, aspect: aspect)))
    }

    // MARK: - Screen capture

    private func startCapture(generation: Int) {
        guard CGPreflightScreenCaptureAccess() else {
            captureIssue = .permission
            return
        }
        let s = ScreenSampler()
        sampler = s
        s.onColors = { [weak self] colors in
            MainActor.assumeIsolated { self?.receive(colors, generation: generation) }
        }
        s.onStop = { [weak self] message in
            MainActor.assumeIsolated {
                guard let self, self.captureGeneration == generation else { return }
                self.captureIssue = .failed(message)
                self.dynamicTarget = []
                self.animate()
            }
        }
        let zones = zones, fps = prefs.screenFPS
        Task { @MainActor in
            do {
                try await s.start(zones: zones, fps: fps)
                guard captureGeneration == generation else { await s.stop(); return }
                captureIssue = nil
            } catch {
                guard captureGeneration == generation else { return }
                Log.info("Capture: failed to start: \(error.localizedDescription)")
                captureIssue = CGPreflightScreenCaptureAccess() ? .failed(error.localizedDescription) : .permission
            }
        }
    }

    /// Colours from the screen or the music source (sRGB, one per zone).
    private func receive(_ colors: [RGB], generation: Int) {
        guard generation == captureGeneration, let source else { return }
        let gamma = prefs.gamma
        if source == .screen {
            let boost = prefs.screenBoost, brightness = prefs.screenBrightness
            dynamicTarget = colors.map { c in
                var c = c
                let m = c.maxComponent
                if boost > 0, m > 0 { c = c.scaled(min(1 + boost, 1 / m)) }
                return c.scaled(brightness).power(gamma)
            }
        } else {
            let brightness = prefs.musicBrightness
            dynamicTarget = colors.map { $0.scaled(brightness).power(gamma) }
        }
        animate()
    }

    // MARK: - Animation

    private func animate() {
        guard timer == nil, !holds.contains(.shutdown) else { return }
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 0.005
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func stopAnimation() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(0.1, max(0.001, now - lastTick))
        lastTick = now
        var settled = true

        let levelTarget = effectiveOn ? 1.0 : 0.0
        if level != levelTarget {
            let step = dt / (levelTarget > level ? 0.8 : 0.5)
            level = levelTarget > level ? min(levelTarget, level + step) : max(levelTarget, level - step)
            if level != levelTarget { settled = false }
        }

        let target = staticTarget
        if staticCurrent != target {
            staticCurrent = staticCurrent.mixed(to: target, 1 - exp(-dt / staticTau))
            if staticCurrent.distance(to: target) < 0.0004 { staticCurrent = target } else { settled = false }
        }
        if staticCurrent == target { staticTau = 0.12 }

        // Fire is generated here, frame by frame, while it is on or fading out.
        let mode = prefs.mode
        if mode == .fire, effectiveOn || level > 0 {
            let gamma = prefs.gamma, brightness = prefs.fireBrightness
            dynamicTarget = fire.frame(count: zones.count, dt: dt, flicker: prefs.fireFlicker)
                .map { $0.scaled(brightness).power(gamma) }
            settled = false
        } else if mode == .fire, !dynamicCurrent.isEmpty, level == 0 {
            dynamicTarget = []
            dynamicCurrent = []
        }

        if !dynamicTarget.isEmpty {
            if dynamicCurrent.count != dynamicTarget.count {
                dynamicCurrent = Array(repeating: staticCurrent, count: dynamicTarget.count)
            }
            // Screen: user smoothing. Fire and music shape their own motion; only a short blend
            // when switching in.
            let tau = mode == .screen ? prefs.screenSmoothing * 0.5 : 0.04
            let a = tau < 0.01 ? 1 : 1 - exp(-dt / tau)
            for i in dynamicCurrent.indices {
                let t = dynamicTarget[i]
                var c = dynamicCurrent[i].mixed(to: t, a)
                if c.distance(to: t) < 0.001 { c = t } else { settled = false }
                dynamicCurrent[i] = c
            }
        }

        send()
        if settled { stopAnimation() }
    }

    private func compose() -> [RGB] {
        if let testFrame { return testFrame }
        let k = level * level  // eases the fade so it looks even to the eye
        if !dynamicCurrent.isEmpty, dynamicCurrent.count == zones.count {
            return dynamicCurrent.map { $0.scaled(k) }
        }
        return Array(repeating: staticCurrent.scaled(k), count: zones.count)
    }

    private func send() {
        guard !holds.contains(.sleep), !holds.contains(.shutdown) else { return }
        let frame = compose()
        guard frame != lastSent else { return }
        lastSent = frame
        device.show(frame)
        updatePreview(force: false)
    }

    private func updatePreview(force: Bool) {
        guard previewEnabled else { return }
        let frame = force ? compose() : lastSent
        let inverse = 1 / max(0.1, prefs.gamma)
        preview = frame.map { $0.power(inverse) }
    }
}
