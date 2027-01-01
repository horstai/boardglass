import Foundation
import IOKit
import IOUSBHost

/// A board's USB can be left stuck after a flash: the port is there and nothing comes through it, although the board runs.
/// Telling macOS to drop that one device and find it again ends it, as unplugging would, without cutting its power.
enum USB {
    struct Found: Equatable {
        var vendor: Int
        var product: Int
        var serial: String
    }

    /// Which of these is the board on this port. None unless its serial number names it and nothing else: hubs and adapters
    /// often have none, or one made of zeros.
    static func pick(_ devices: [Found], for port: Port) -> Int? {
        guard port.serial.count >= 6, port.serial.contains(where: { $0 != "0" }) else { return nil }
        let same = devices.indices.filter { devices[$0] == Found(vendor: port.vendor, product: port.product, serial: port.serial) }
        return same.count == 1 ? same[0] : nil
    }

    static func reset(_ port: Port) -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        var services: [io_service_t] = [], devices: [Found] = []
        defer { services.forEach { IOObjectRelease($0) } }
        while case let service = IOIteratorNext(iterator), service != 0 {
            func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            services.append(service)
            devices.append(Found(vendor: value("idVendor") as? Int ?? 0, product: value("idProduct") as? Int ?? 0, serial: value("USB Serial Number") as? String ?? ""))
        }
        guard let one = pick(devices, for: port) else { return false }
        IOObjectRetain(services[one])       // IOUSBHostDevice lets go of one when it is done
        guard let device = try? IOUSBHostDevice(__ioService: services[one], options: [], queue: nil, interestHandler: nil) else { return false }
        defer { device.destroy() }
        return (try? device.reset()) != nil
    }
}
