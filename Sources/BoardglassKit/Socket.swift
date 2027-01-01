import Darwin
import Foundation

/// The way in for agents: a Unix socket only this user can open. One JSON object a line, in both directions.
public enum HubSocket {
    public static var folder: URL {
        if let other = ProcessInfo.processInfo.environment["BOARDGLASS_HOME"] { return URL(fileURLWithPath: other) }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Boardglass")
    }
    public static var path: String { folder.appendingPathComponent("hub.sock").path }

    static func address(_ path: String) throws -> sockaddr_un {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: a.sun_path) else { throw DeviceError("The path of the socket is too long: \(path)") }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        return a
    }

    static func with<T>(_ a: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var a = a
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }

    /// Nil when no app listens.
    public static func connect() -> Int32? {
        guard let a = try? address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        guard with(a, { Darwin.connect(fd, $0, $1) }) == 0 else { Darwin.close(fd); return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    static func write(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var at = 0
            while at < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + at, raw.count - at)
                if n > 0 { at += n } else if errno != EINTR { return false }
            }
            return true
        }
    }

    /// Reads whole lines until the other side is gone.
    static func lines(_ fd: Int32, _ each: (Data) -> Void) {
        var rest = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return }
            rest.append(contentsOf: buffer[0..<n])
            while let end = rest.firstIndex(of: 10) {
                each(Data(rest[rest.startIndex..<end]))
                rest = Data(rest[rest.index(after: end)...])
            }
        }
    }
}

public final class HubServer: @unchecked Sendable {
    private let desk: Desk
    private var fd: Int32 = -1

    public init(desk: Desk) { self.desk = desk }

    public func start() throws {
        try FileManager.default.createDirectory(at: HubSocket.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let other = HubSocket.connect() { Darwin.close(other); throw DeviceError("Boardglass is running already.") }
        unlink(HubSocket.path)
        let a = try HubSocket.address(HubSocket.path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        let old = umask(0o177)
        let bound = HubSocket.with(a) { Darwin.bind(fd, $0, $1) }
        umask(old)
        guard bound == 0, listen(fd, 16) == 0 else { throw DeviceError("Agents can't connect: \(String(cString: strerror(errno)))") }
        let listening = fd
        Thread.detachNewThread { [self] in
            while true {
                let client = accept(listening, nil, nil)
                if client < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                Thread.detachNewThread { [self] in serve(client) }
            }
        }
    }

    public func stop() {
        Darwin.close(fd)
        unlink(HubSocket.path)
    }

    private func serve(_ client: Int32) {
        let out = DispatchQueue(label: "boardglass.client"), group = DispatchGroup()
        HubSocket.lines(client) { line in
            guard let ask = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = ask["id"] as? Int, let tool = ask["tool"] as? String else { return }
            let arguments = Arguments(ask["arguments"] as? [String: Any] ?? [:])
            group.enter()
            Task { [desk] in
                var reply: [String: Any] = ["id": id]
                do { reply["content"] = try await desk.call(tool, arguments).map(\.json) } catch { reply["error"] = error.localizedDescription }
                var data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{\"id\":\(id),\"error\":\"unreadable answer\"}".utf8)
                data.append(10)
                let whole = data
                out.async { _ = HubSocket.write(client, whole); group.leave() }
            }
        }
        group.notify(queue: out) { Darwin.close(client) }
    }
}

/// The other end, for the command line and MCP.
public final class HubClient: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var open: [Int: CheckedContinuation<[Content], Error>] = [:]
    private var last = 0
    private var over = false

    /// Opens the app, in the background, when it isn't running.
    public static func connect(openingApp: Bool = true) async throws -> HubClient {
        if let fd = HubSocket.connect() { return HubClient(fd) }
        guard openingApp else { throw DeviceError("Boardglass isn't running.") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // This program lives in Boardglass.app/Contents/Resources/bin.
        let me = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? ""
        if let app = me.range(of: ".app/") { p.arguments = ["-g", String(me[..<app.lowerBound]) + ".app"] } else { p.arguments = ["-g", "-b", "dev.boardglass.app"] }
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw DeviceError("Boardglass isn't installed. Put Boardglass.app into Applications and open it once.") }
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            if let fd = HubSocket.connect() {
                try await Task.sleep(for: .seconds(2))     // it finds and greets the boards
                return HubClient(fd)
            }
        }
        throw DeviceError("Boardglass didn't start within 10 seconds.")
    }

    private init(_ fd: Int32) {
        self.fd = fd
        Thread.detachNewThread { [self] in
            HubSocket.lines(fd) { self.take($0) }
            let left = lock.withLock { () -> [CheckedContinuation<[Content], Error>] in over = true; defer { open = [:] }; return Array(open.values) }
            for it in left { it.resume(throwing: DeviceError("Boardglass was closed.")) }
        }
    }

    public var isOver: Bool { lock.withLock { over } }

    private func take(_ line: Data) {
        guard let reply = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let id = reply["id"] as? Int,
              let it = lock.withLock({ open.removeValue(forKey: id) }) else { return }
        if let error = reply["error"] as? String { it.resume(throwing: DeviceError(error)) } else {
            it.resume(returning: (reply["content"] as? [[String: Any]] ?? []).compactMap(Content.init(json:)))
        }
    }

    public func call(_ tool: String, _ arguments: Arguments) async throws -> [Content] {
        let id = lock.withLock { last += 1; return last }
        var data = try JSONSerialization.data(withJSONObject: ["id": id, "tool": tool, "arguments": arguments.values])
        data.append(10)
        let whole = data
        return try await withCheckedThrowingContinuation { then in
            let gone = lock.withLock { () -> Bool in if !over { open[id] = then }; return over }
            if gone { then.resume(throwing: DeviceError("Boardglass was closed.")); return }
            if !HubSocket.write(fd, whole), let it = lock.withLock({ open.removeValue(forKey: id) }) { it.resume(throwing: DeviceError("Boardglass was closed.")) }
        }
    }
}
