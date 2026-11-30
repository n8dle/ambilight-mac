import AppKit
import Foundation
import IOKit.pwr_mgt
import Observation

/// System sleep notifications via IOKit so sleep can be delayed briefly while the strip is switched off.
final class PowerObserver {
    // iokit_common_msg() values (macros are not imported into Swift).
    private let canSystemSleep: UInt32 = 0xE000_0270
    private let systemWillSleep: UInt32 = 0xE000_0280

    var onWillSleep: ((@escaping () -> Void) -> Void)?
    private var rootPort: io_connect_t = 0
    private var notifyPort: IONotificationPortRef?
    private var notifier: io_object_t = 0

    func start() {
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(refcon, &notifyPort, { refcon, _, messageType, argument in
            guard let refcon else { return }
            Unmanaged<PowerObserver>.fromOpaque(refcon).takeUnretainedValue().handle(messageType, argument)
        }, &notifier)
        guard rootPort != 0, let notifyPort else {
            Log.info("Power: IORegisterForSystemPower failed")
            return
        }
        IONotificationPortSetDispatchQueue(notifyPort, .main)
    }

    private func handle(_ type: UInt32, _ argument: UnsafeMutableRawPointer?) {
        let token = Int(bitPattern: argument)
        switch type {
        case canSystemSleep:
            IOAllowPowerChange(rootPort, token)
        case systemWillSleep:
            guard let onWillSleep else { IOAllowPowerChange(rootPort, token); return }
            var allowed = false
            let allow = { [rootPort] in
                guard !allowed else { return }
                allowed = true
                IOAllowPowerChange(rootPort, token)
            }
            onWillSleep(allow)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: allow)  // never block sleep for long
        default:
            break
        }
    }
}

/// Sleep/wake/lock/display handling and the sunset → night → sunrise schedule.
@Observable
@MainActor
final class Automation {
    private(set) var nextEventDescription = ""
    private(set) var todaySunrise: Date?
    private(set) var todaySunset: Date?

    @ObservationIgnored private let engine: LightEngine
    @ObservationIgnored private let prefs: Preferences
    @ObservationIgnored private let power = PowerObserver()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var screenLocked = false
    @ObservationIgnored private var displayAsleep = false
    /// Woke up at the lock screen; the strip waits until the password is entered.
    @ObservationIgnored private var wakePendingUnlock = false

    private enum Event { case sunset, sunrise, night, morning }

    init(engine: LightEngine, prefs: Preferences) {
        self.engine = engine
        self.prefs = prefs
    }

    func start() {
        engine.scheduledScene = { [weak self] in self?.scene() ?? .evening }
        prefs.onScheduleChange = { [weak self] in
            guard let self else { return }
            self.reschedule()
            self.engine.refreshScene(slow: false)
        }
        prefs.onHoldsChange = { [weak self] in self?.applyHolds() }
        engine.refreshScene(slow: false)

        power.onWillSleep = { [weak self] allow in
            MainActor.assumeIsolated {
                guard let self else { allow(); return }
                self.wakeTask?.cancel()
                guard self.prefs.offOnSleep else { allow(); return }
                Log.info("Sleep: switching off")
                self.engine.prepareForSleep(completion: allow)
            }
        }
        power.start()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.displayAsleep = true
                self?.applyHolds()
            }
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.displayAsleep = false
                self?.applyHolds()
            }
        }
        ws.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.info("Power off: switching off")
                self?.engine.shutdown()
            }
        }
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screenLocked = true
                self?.applyHolds()
            }
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.screenLocked = false
                self.applyHolds()
                if self.wakePendingUnlock {
                    self.wakePendingUnlock = false
                    Log.info("Unlocked: finishing wake")
                    self.finishWake(after: 1)
                }
            }
        }
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule() }
        }

        reschedule()
        applySchedule(reason: "launch")
    }

    // MARK: Sleep / wake / lock

    private func didWake() {
        wakeTask?.cancel()
        // Nothing happens at the lock screen: the password field gets the Mac to itself.
        if prefs.waitForUnlock, Self.isSessionLocked() {
            Log.info("Wake: waiting for login")
            screenLocked = true
            wakePendingUnlock = true
            return
        }
        finishWake(after: 1.5)
    }

    /// Re-applies the schedule and lets the strip reconnect (after USB has settled).
    private func finishWake(after delay: TimeInterval) {
        wakePendingUnlock = false
        wakeTask?.cancel()
        wakeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            Log.info("Wake")
            reschedule()
            engine.refreshScene(slow: false, resetOverride: true)
            applySchedule(reason: "wake")
            engine.release(.sleep)
        }
    }

    static func isSessionLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    private func applyHolds() {
        if prefs.offOnLock && screenLocked { engine.hold(.lock) } else { engine.release(.lock) }
        if prefs.offOnDisplaySleep && displayAsleep { engine.hold(.displaySleep) } else { engine.release(.displaySleep) }
    }

    // MARK: Schedule

    /// nil when the sun schedule is off or no location is set.
    func lightsShouldBeOn(at date: Date = Date()) -> Bool? {
        guard prefs.sunScheduleEnabled, let lat = prefs.latitude, let lon = prefs.longitude else { return nil }
        guard let rise = SunCalculator.time(of: .sunrise, on: date, latitude: lat, longitude: lon),
              let set = SunCalculator.time(of: .sunset, on: date, latitude: lat, longitude: lon) else { return nil }
        let on = set.addingTimeInterval(Double(prefs.sunsetOffsetMinutes) * 60)
        let off = rise.addingTimeInterval(Double(prefs.sunriseOffsetMinutes) * 60)
        return date >= on || date < off
    }

    /// Night from the night start until morning (sunrise, or 07:00 without a location).
    func scene(at date: Date = Date()) -> LightScene {
        guard prefs.nightEnabled else { return .evening }
        let cal = Calendar.current
        let minutes = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        var morning = 7 * 60
        if let lat = prefs.latitude, let lon = prefs.longitude,
           let rise = SunCalculator.time(of: .sunrise, on: date, latitude: lat, longitude: lon) {
            let r = rise.addingTimeInterval(Double(prefs.sunriseOffsetMinutes) * 60)
            morning = cal.component(.hour, from: r) * 60 + cal.component(.minute, from: r)
        }
        let start = prefs.nightStartMinutes
        let night = start >= morning ? (minutes >= start || minutes < morning) : (minutes >= start && minutes < morning)
        return night ? .night : .evening
    }

    func applySchedule(reason: String) {
        if let on = lightsShouldBeOn() {
            engine.setOn(on, reason: "schedule, \(reason)")
        } else if reason == "launch" {
            engine.setOn(prefs.lastOn, reason: "restore, \(reason)")
        }
    }

    private func fire(_ event: Event) {
        switch event {
        case .sunset:
            engine.refreshScene(slow: true, resetOverride: true)
            engine.setOn(true, reason: "sunset")
        case .sunrise:
            engine.setOn(false, reason: "sunrise")
            engine.refreshScene(slow: false, resetOverride: true)
        case .night, .morning:
            engine.refreshScene(slow: true, resetOverride: true)
        }
    }

    func reschedule() {
        timer?.invalidate()
        timer = nil
        let now = Date()
        var events: [(Date, Event)] = []
        let cal = Calendar.current
        let hasLocation = prefs.latitude != nil && prefs.longitude != nil

        if prefs.sunScheduleEnabled, let lat = prefs.latitude, let lon = prefs.longitude {
            todaySunrise = SunCalculator.time(of: .sunrise, on: now, latitude: lat, longitude: lon)
            todaySunset = SunCalculator.time(of: .sunset, on: now, latitude: lat, longitude: lon)
            for offset in 0...2 {
                guard let day = cal.date(byAdding: .day, value: offset, to: now) else { continue }
                if let r = SunCalculator.time(of: .sunrise, on: day, latitude: lat, longitude: lon) {
                    events.append((r.addingTimeInterval(Double(prefs.sunriseOffsetMinutes) * 60), .sunrise))
                }
                if let s = SunCalculator.time(of: .sunset, on: day, latitude: lat, longitude: lon) {
                    events.append((s.addingTimeInterval(Double(prefs.sunsetOffsetMinutes) * 60), .sunset))
                }
            }
        } else {
            todaySunrise = nil
            todaySunset = nil
        }
        if prefs.nightEnabled {
            for offset in 0...2 {
                guard let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)) else { continue }
                events.append((day.addingTimeInterval(Double(prefs.nightStartMinutes) * 60), .night))
                if !hasLocation || !prefs.sunScheduleEnabled {
                    // Morning switch back to the evening colour when there is no sunrise event.
                    events.append((day.addingTimeInterval(7 * 3600), .morning))
                }
            }
        }

        let upcoming = events.filter { $0.0 > now }.sorted { $0.0 < $1.0 }
        let next = upcoming.first(where: { $0.1 != .morning })
        if !prefs.sunScheduleEnabled {
            nextEventDescription = "Manual"
        } else if !hasLocation {
            nextEventDescription = "Set your location to enable"
        } else if let next {
            // Within a day the time alone is clear; further out add the date.
            let time = next.0.formatted(date: next.0.timeIntervalSince(now) < 20 * 3600 ? .omitted : .abbreviated, time: .shortened)
            nextEventDescription = switch next.1 {
            case .sunset: "Turns on at \(time)"
            case .sunrise: "Turns off at \(time)"
            case .night, .morning: "Night at \(time)"
            }
        } else {
            nextEventDescription = "No sunrise/sunset soon"
        }

        guard let first = upcoming.first else { return }
        let t = Timer(fire: first.0.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.fire(first.1)
                self?.reschedule()
            }
        }
        t.tolerance = 20
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
