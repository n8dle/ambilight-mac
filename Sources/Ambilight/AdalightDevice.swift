import Foundation

/// Adalight LED controller on a serial port (`Ada` + count + checksum, then RGB bytes per LED).
///
/// Everything runs on a private queue. The connection heals itself: a failed write closes the port
/// and it is reopened with back-off, so the strip comes back after sleep, a replug or a USB reset
/// without restarting the app.
final class AdalightDevice: @unchecked Sendable {
    /// No serial I/O (UI snapshots); reports a connected device.
    nonisolated(unsafe) static var dryRun = false

    struct Config: Equatable {
        /// "" = pick automatically.
        var path = ""
        var baudRate = 115_200
        var order = ColorOrder.rgb
        /// USB IDs of the last board that worked; used when the path changes (another USB port).
        var vendorID: Int?
        var productID: Int?
    }

    enum Status: Equatable {
        case closed
        case connecting
        case connected(String)
        case busy(String)
        case notFound
        case failed(String)
    }

    /// Delivered on the main queue.
    var onStatus: ((Status) -> Void)?
    /// Delivered on the main queue when a port opens.
    var onConnected: ((SerialPortInfo) -> Void)?

    private let queue = DispatchQueue(label: "ambilight.serial", qos: .userInitiated)
    private var config = Config()
    private var port: SerialPort?
    private var portInfo: SerialPortInfo?
    /// Last frame, LED bytes in device order (no header).
    private var frame: [UInt8] = []
    private var dirty = false
    private var flushScheduled = false
    private var wantOpen = false
    private var lastWrite = DispatchTime.now()
    private var keepAlive: DispatchSourceTimer?
    private var retry: DispatchSourceTimer?
    private var retryDelay = 1.0
    private var status = Status.closed {
        didSet {
            guard status != oldValue else { return }
            let s = status
            DispatchQueue.main.async { self.onStatus?(s) }
        }
    }

    func update(config new: Config) {
        queue.async {
            guard new != self.config else { return }
            let reopen = new.path != self.config.path || new.baudRate != self.config.baudRate
            self.config = new
            if reopen, self.port != nil {
                self.closePort()
                self.dirty = true
                self.scheduleFlush()
            }
        }
    }

    /// Shows a frame (components 0…1, gamma already applied). Opens the port if needed.
    func show(_ colors: [RGB]) {
        queue.async {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(colors.count * 3)
            for c in colors { self.config.order.append(c, to: &bytes) }
            guard bytes != self.frame || self.port == nil else { return }
            self.frame = bytes
            self.wantOpen = true
            self.dirty = true
            self.scheduleFlush()
        }
    }

    /// Sends an all-black frame. With `close`, also releases the port (sleep, quit).
    func blackout(close: Bool, completion: (() -> Void)? = nil) {
        queue.async {
            self.blackoutNow(close: close)
            if let completion { DispatchQueue.main.async(execute: completion) }
        }
    }

    /// Same as `blackout(close: true)` but waits for it; for app termination.
    func blackoutAndCloseSync() {
        queue.sync { blackoutNow(close: true) }
    }

    // MARK: - Queue

    private func blackoutNow(close: Bool) {
        if Self.dryRun { return }
        frame = [UInt8](repeating: 0, count: frame.count)
        dirty = false
        if let port, !frame.isEmpty {
            try? port.write(Self.header(ledCount: frame.count / 3) + frame)
            port.drain()
        }
        if close {
            wantOpen = false
            cancelRetry()
            closePort()
            status = .closed
        }
    }

    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.async { self.flush() }
    }

    private func flush() {
        flushScheduled = false
        guard wantOpen, dirty, !frame.isEmpty else { return }
        guard retry == nil, ensureOpen() else { return }
        write()
    }

    private func write() {
        guard let port else { return }
        do {
            try port.write(Self.header(ledCount: frame.count / 3) + frame)
            dirty = false
            lastWrite = .now()
        } catch {
            Log.info("Serial: \(error.localizedDescription), reconnecting")
            closePort()
            status = .failed(error.localizedDescription)
            scheduleRetry()
        }
    }

    private func ensureOpen() -> Bool {
        if Self.dryRun {
            status = .connected("Preview")
            return false
        }
        if port != nil { return true }
        guard let info = resolvePort() else {
            status = .notFound
            scheduleRetry()
            return false
        }
        status = .connecting
        do {
            let p = try SerialPort.open(path: info.path, baudRate: config.baudRate)
            // Opening the port resets most Arduino boards; wait for the "Ada" greeting
            // (or ~2 s for firmware without one) so the first frame isn't eaten by the bootloader.
            var received: [UInt8] = []
            let deadline = Date().addingTimeInterval(2.2)
            while Date() < deadline {
                received += p.read(timeout: 0.1)
                if received.count >= 3, String(decoding: received, as: UTF8.self).contains("Ada") { break }
            }
            port = p
            portInfo = info
            retryDelay = 1
            status = .connected(info.name)
            Log.info("Serial: opened \(info.path) (\(info.name)) at \(config.baudRate)")
            DispatchQueue.main.async { self.onConnected?(info) }
            startKeepAlive()
            return true
        } catch let error as SerialError {
            status = error.isBusy ? .busy(info.path) : .failed(error.localizedDescription)
            Log.info("Serial: \(info.path): \(error.localizedDescription)")
            scheduleRetry()
            return false
        } catch {
            return false
        }
    }

    private func resolvePort() -> SerialPortInfo? {
        let ports = SerialPorts.list()
        if !config.path.isEmpty, let p = ports.first(where: { $0.path == config.path }) { return p }
        if let vid = config.vendorID,
           let p = ports.first(where: { $0.vendorID == vid && $0.productID == config.productID }) { return p }
        if !config.path.isEmpty { return nil }
        return ports.first(where: \.isLikelyLED)
    }

    private func closePort() {
        keepAlive?.cancel()
        keepAlive = nil
        port?.close()
        port = nil
        portInfo = nil
    }

    /// Adalight firmware blanks the strip after some seconds without data, so a lit frame is
    /// repeated every second (like Prismatik's "ping device every second"). An all-black
    /// frame needs no repeats, so the timer idles while the lights are off.
    private func startKeepAlive() {
        keepAlive?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(250))
        t.setEventHandler { [weak self] in
            guard let self, self.port != nil, self.frame.contains(where: { $0 != 0 }) else { return }
            if DispatchTime.now().uptimeNanoseconds - self.lastWrite.uptimeNanoseconds > 900_000_000 { self.write() }
        }
        t.resume()
        keepAlive = t
    }

    private func scheduleRetry() {
        guard wantOpen, retry == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + retryDelay, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.cancelRetry()
            self.dirty = true
            self.flush()
        }
        t.resume()
        retry = t
        retryDelay = min(retryDelay * 2, 8)
    }

    private func cancelRetry() {
        retry?.cancel()
        retry = nil
    }

    static func header(ledCount: Int) -> [UInt8] {
        let hi = UInt8(((ledCount - 1) >> 8) & 0xFF)
        let lo = UInt8((ledCount - 1) & 0xFF)
        return [0x41, 0x64, 0x61, hi, lo, hi ^ lo ^ 0x55]
    }
}
