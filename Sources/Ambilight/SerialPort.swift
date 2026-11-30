import Darwin
import Foundation
import IOKit
import IOKit.serial

struct SerialPortInfo: Identifiable, Hashable {
    let path: String
    let name: String
    let vendorID: Int?
    let productID: Int?
    var id: String { path }

    /// USB-serial chips found on Arduino-style boards (CH340, CP210x, FTDI, native USB).
    var isLikelyLED: Bool {
        let p = path.lowercased()
        return vendorID != nil || p.contains("usbserial") || p.contains("usbmodem") || p.contains("wchusbserial") || p.contains("slab")
    }
}

enum SerialPorts {
    /// Serial ports, call-out devices (/dev/cu.*) only. Bluetooth and debug ports are skipped.
    static func list() -> [SerialPortInfo] {
        guard let matching = IOServiceMatching(kIOSerialBSDServiceValue) as NSMutableDictionary? else { return [] }
        matching[kIOSerialBSDTypeKey] = kIOSerialBSDAllTypes
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var out: [SerialPortInfo] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let path = IORegistryEntryCreateCFProperty(service, kIOCalloutDeviceKey as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String else { continue }
            let lower = path.lowercased()
            if lower.contains("bluetooth") || lower.contains("debug-console") || lower.contains("wlan") { continue }
            let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            func property(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault, options)
            }
            let product = (property("USB Product Name") ?? property("kUSBProductString")) as? String
            out.append(SerialPortInfo(path: path,
                                      name: product ?? (path as NSString).lastPathComponent,
                                      vendorID: property("idVendor") as? Int,
                                      productID: property("idProduct") as? Int))
        }
        return out.sorted { $0.path < $1.path }
    }
}

enum SerialError: LocalizedError {
    case open(Int32)
    case configure(Int32)
    case io(Int32)
    case timeout

    var isBusy: Bool { if case .open(let e) = self { return e == EBUSY } else { return false } }

    var errorDescription: String? {
        switch self {
        case .open(let e) where e == EBUSY: "Port is in use by another app"
        case .open(let e): "Can't open port: \(String(cString: strerror(e)))"
        case .configure(let e): "Can't configure port: \(String(cString: strerror(e)))"
        case .io(let e): "Write failed: \(String(cString: strerror(e)))"
        case .timeout: "Device is not reading data"
        }
    }
}

/// Raw 8N1 serial port (POSIX).
final class SerialPort {
    // _IO('t', 13) / _IO('t', 14): function-like macros are not imported into Swift.
    private static let TIOCEXCL: UInt = 0x2000_740D

    private var fd: Int32

    private init(fd: Int32) { self.fd = fd }

    deinit { close() }

    static func open(path: String, baudRate: Int) throws -> SerialPort {
        let fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else { throw SerialError.open(errno) }
        // Exclusive access, like Prismatik: a second app gets EBUSY instead of garbling frames.
        if ioctl(fd, TIOCEXCL) == -1 {
            let e = errno
            Darwin.close(fd)
            throw SerialError.open(e)
        }
        var t = termios()
        guard tcgetattr(fd, &t) == 0 else {
            let e = errno
            Darwin.close(fd)
            throw SerialError.configure(e)
        }
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(CRTSCTS | CSTOPB | PARENB | CSIZE)
        t.c_cflag |= tcflag_t(CS8)
        cfsetspeed(&t, speed_t(baudRate))
        guard tcsetattr(fd, TCSANOW, &t) == 0 else {
            let e = errno
            Darwin.close(fd)
            throw SerialError.configure(e)
        }
        tcflush(fd, TCIOFLUSH)
        return SerialPort(fd: fd)
    }

    func write(_ bytes: [UInt8]) throws {
        guard fd >= 0 else { throw SerialError.io(EBADF) }
        let deadline = Date().addingTimeInterval(0.5)
        var offset = 0
        try bytes.withUnsafeBytes { buffer in
            while offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n > 0 {
                    offset += n
                    continue
                }
                let e = errno
                guard n < 0, e == EAGAIN || e == EINTR else { throw SerialError.io(e) }
                if Date() > deadline { throw SerialError.timeout }
                var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = poll(&p, 1, 50)
            }
        }
    }

    /// Reads whatever arrives within `timeout`.
    func read(timeout: TimeInterval) -> [UInt8] {
        guard fd >= 0 else { return [] }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, Int32(timeout * 1000)) > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: 64)
        let n = Darwin.read(fd, &buffer, buffer.count)
        return n > 0 ? Array(buffer.prefix(n)) : []
    }

    /// Waits until everything written has gone out.
    func drain() {
        if fd >= 0 { tcdrain(fd) }
    }

    func close() {
        guard fd >= 0 else { return }
        Darwin.close(fd)
        fd = -1
    }
}
