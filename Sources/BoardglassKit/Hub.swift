import Foundation
import Observation

/// Every device there is, and what agents did with them.
@MainActor @Observable
public final class Hub {
    public private(set) var devices: [Device] = []
    public private(set) var activity: [Activity] = []
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var ignored: Set<String> = []

    public struct Activity: Identifiable, Sendable {
        public let id: Int
        public let at: Date
        public let tool: String
        public let device: String?
        public var summary: String
        public var failed = false
        public var running = true
    }

    public init() {}

    public var boards: [Device] { devices.filter { !$0.isSimulator } }
    public var simulators: [Device] { devices.filter(\.isSimulator) }
    public func device(_ id: String?) -> Device? { devices.first { $0.id == id } }

    public func start() {
        guard ticking == nil else { return }
        ticking = Task { [weak self] in
            var n = 0
            while !Task.isCancelled {
                let ports = await Task.detached { Port.all() }.value
                guard let self else { return }
                self.see(ports)
                n += 1
                if n % 3 == 0 { for device in self.devices { device.keepAlive() } }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    public func stop() {
        ticking?.cancel()
        ticking = nil
        for device in devices { device.disconnect() }
    }

    func see(_ ports: [Port]) {
        for port in ports {
            if let device = devices.first(where: { $0.port?.key == port.key }) {
                if device.port != port { device.kind = .board(port) }      // another socket
            } else {
                let device = Device(id: free(Self.slug(port)), kind: .board(port))
                devices.append(device)
                if port.looksLikeBoard { device.connect() } else { device.release("It may not be a board. Connect it if it is") }
            }
        }
        for device in devices { if let port = device.port { device.tend(present: ports.contains(port)) } }
    }

    /// A board that was unplugged, out of the list.
    public func forget(_ device: Device) {
        device.disconnect()
        devices.removeAll { $0 === device }
    }

    @discardableResult
    public func start(_ simulator: Simulator) -> Device {
        let device = Device(id: free(Self.slug(simulator.name)), kind: .simulator(simulator))
        devices.append(device)
        device.connect()
        return device
    }

    nonisolated static func slug(_ name: String) -> String {
        let words = name.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return words.isEmpty ? "device" : words.joined(separator: "-")
    }

    nonisolated static func slug(_ port: Port) -> String {
        let tail = port.key.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.suffix(4).lowercased()
        return (port.vendor == 0x303A ? "esp32" : "board") + "-" + tail
    }

    private func free(_ name: String) -> String {
        guard devices.contains(where: { $0.id == name }) else { return name }
        return (2...).lazy.map { "\(name)-\($0)" }.first { id in !self.devices.contains { $0.id == id } }!
    }

    // MARK: Activity

    func began(_ tool: String, _ device: String?, _ summary: String) -> Int {
        let id = (activity.last?.id ?? 0) + 1
        activity.append(Activity(id: id, at: Date(), tool: tool, device: device, summary: summary))
        if activity.count > 300 { activity.removeFirst(100) }
        return id
    }

    func ended(_ id: Int, _ summary: String?, failed: Bool) {
        guard let at = activity.lastIndex(where: { $0.id == id }) else { return }
        activity[at].running = false
        activity[at].failed = failed
        if let summary { activity[at].summary = summary }
    }
}
