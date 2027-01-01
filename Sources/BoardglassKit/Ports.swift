import Foundation
import IOKit
import IOKit.serial

/// A serial port on USB, as macOS describes it. Any board shows up here, whatever firmware it runs.
public struct Port: Sendable, Hashable, Identifiable {
    public var path: String
    public var vendor: Int
    public var product: Int
    public var productName: String
    public var serial: String
    public var id: String { path }

    public init(path: String, vendor: Int, product: Int, productName: String, serial: String) {
        self.path = path; self.vendor = vendor; self.product = product; self.productName = productName; self.serial = serial
    }

    /// Stays the same when the board moves to another socket, where its USB chip has a number of its own.
    public var key: String { serial.count >= 6 ? serial : path }

    /// What to call it until its firmware says more.
    public var name: String {
        switch vendor {
        case 0x303A: "ESP32"
        case 0x10C4, 0x1A86, 0x0403, 0x067B: "Board on \(bridge ?? "USB")"
        case 0x239A: productName.isEmpty ? "Adafruit board" : productName
        case 0x2886: productName.isEmpty ? "Seeed board" : productName
        case 0x2341, 0x2A03: productName.isEmpty ? "Arduino board" : productName
        default: productName.isEmpty ? "USB device" : productName
        }
    }

    public var bridge: String? {
        switch vendor {
        case 0x10C4: "CP210x"
        case 0x1A86: "CH34x"
        case 0x0403: "FTDI"
        case 0x067B: "PL2303"
        default: nil
        }
    }

    /// Opened without being asked. Anything else on USB (a printer, a radio) waits for a click.
    public var looksLikeBoard: Bool { [0x303A, 0x10C4, 0x1A86, 0x0403, 0x067B, 0x239A, 0x2886, 0x2341, 0x2A03, 0x2E8A].contains(vendor) }

    public static func all() -> [Port] {
        var found: [Port] = []
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching(kIOSerialBSDServiceValue),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func above(_ key: String) -> Any? {
                IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
            }
            guard let path = above(kIOCalloutDeviceKey) as? String, let vendor = above("idVendor") as? Int else { continue }
            found.append(Port(path: path, vendor: vendor, product: above("idProduct") as? Int ?? 0,
                              productName: above("USB Product Name") as? String ?? "", serial: above("USB Serial Number") as? String ?? ""))
        }
        return found.sorted { $0.path < $1.path }
    }
}
