import Foundation

/// The MCP server an agent starts: `boardglass mcp`. It reads JSON-RPC on stdin and passes the work on to the app.
public actor Agent {
    private var hub: HubClient?
    public init() {}

    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let instructions = """
    Boardglass shows real boards on USB and simulators, and lets you check your own firmware: see the screen, read its texts, tap, swipe, measure the frame rate, read the log, flash.
    A good loop: change the code, flash (or restart the simulator), wait_for_text, screenshot, try the change with tap and swipe, measure_frame_rate during a swipe, read_logs for errors. \
    Look at the screenshot yourself before you say that something works. Prefer read_screen over screenshot when only the words matter.
    Be careful on real boards: what you tap there happens for real.
    """

    /// The answer to one message, nil for a notification.
    public func answer(_ message: [String: Any]) async -> [String: Any]? {
        guard let id = message["id"], !(id is NSNull) else { return nil }
        let method = message["method"] as? String ?? "", params = message["params"] as? [String: Any] ?? [:]
        func result(_ value: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": value] }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return result(["protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0], "capabilities": ["tools": [String: Any]()],
                           "serverInfo": ["name": "boardglass", "title": "Boardglass", "version": Boardglass.version], "instructions": Self.instructions])
        case "ping": return result([:])
        case "tools/list":
            return result(["tools": Tool.all.map { tool -> [String: Any] in
                ["name": tool.name, "title": tool.title, "description": tool.about, "inputSchema": tool.schema,
                 "annotations": ["readOnlyHint": !tool.changes, "openWorldHint": false] as [String: Any]]
            }])
        case "tools/call":
            guard let name = params["name"] as? String, Tool.all.contains(where: { $0.name == name }) else {
                return ["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "There is no such tool."] as [String: Any]]
            }
            do {
                let content = try await call(name, Arguments(params["arguments"] as? [String: Any] ?? [:]))
                return result(["content": content.map(\.json), "isError": false])
            } catch {
                return result(["content": [Content.text(error.localizedDescription).json], "isError": true])
            }
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Unknown method \(method)"] as [String: Any]]
        }
    }

    public func call(_ tool: String, _ a: Arguments) async throws -> [Content] {
        if tool == "setup" { return [.text(Boardglass.setup)] }
        if hub == nil || hub?.isOver == true { hub = try await HubClient.connect() }
        guard let hub else { throw DeviceError("Boardglass isn't running.") }
        return tool == "flash" ? try await flash(hub, a) : try await hub.call(tool, a)
    }

    /// The command runs here, with the agent's own folder and permissions, never inside the app.
    private func flash(_ hub: HubClient, _ a: Arguments) async throws -> [Content] {
        guard let command = a.list("command"), !command.isEmpty else { throw DeviceError("command is missing: a list, the program first.") }
        guard let folder = a.text("folder"), FileManager.default.fileExists(atPath: folder) else { throw DeviceError("folder is missing or isn't there.") }
        guard case .text(let port)? = try await hub.call("release", a).first else { throw DeviceError("The board's port couldn't be freed.") }
        let run: (status: Int32, output: String)
        do {
            run = try await Self.run(command.map { $0.replacingOccurrences(of: "{port}", with: port) }, in: folder, port: port, seconds: min(max(a.number("seconds") ?? 600, 5), 3600))
        } catch {
            _ = try? await hub.call("reconnect", a)
            throw error
        }
        let back = try await hub.call("reconnect", a)
        let end = run.output.split(separator: "\n", omittingEmptySubsequences: false).suffix(40).joined(separator: "\n")
        guard run.status == 0 else { throw DeviceError("The command failed with exit code \(run.status). The end of its output:\n\(end)") }
        return [.text("The command finished. The end of its output:\n\(end)")] + back
    }

    static func run(_ command: [String], in folder: String, port: String, seconds: Double) async throws -> (status: Int32, output: String) {
        try await withCheckedThrowingContinuation { then in
            DispatchQueue.global().async {
                let p = Process(), pipe = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                p.arguments = command
                p.currentDirectoryURL = URL(fileURLWithPath: folder)
                p.environment = ProcessInfo.processInfo.environment.merging(["ESPPORT": port]) { $1 }
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch { then.resume(throwing: error); return }
                let late = DispatchWorkItem { p.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: late)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                late.cancel()
                let output = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r", with: "\n")
                then.resume(returning: (p.terminationStatus, output + (p.terminationReason == .uncaughtSignal ? "\nStopped after \(Int(seconds)) s." : "")))
            }
        }
    }

    /// Serves until stdin closes. Several calls may run at once.
    public static func serve() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let agent = Agent(), out = Output()
        await withTaskGroup(of: Void.self) { group in
            for await line in input() {
                guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                    if !line.isEmpty { out.write(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "That isn't JSON."] as [String: Any]]) }
                    continue
                }
                let one = Box(message)
                group.addTask { if let answer = await agent.reply(one) { out.write(answer.value) } }
            }
        }
    }

    private func reply(_ message: Box) async -> Box? { await answer(message.value).map(Box.init) }

    private static func input() -> AsyncStream<String> {
        AsyncStream { stream in
            Thread.detachNewThread {
                while let line = readLine() { stream.yield(line) }
                stream.finish()
            }
        }
    }

    private struct Box: @unchecked Sendable {
        let value: [String: Any]
        init(_ value: [String: Any]) { self.value = value }
    }

    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        func write(_ message: [String: Any]) {
            guard var data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) else { return }
            data.append(10)
            lock.withLock { FileHandle.standardOutput.write(data) }
        }
    }
}
