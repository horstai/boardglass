import CoreGraphics
import Foundation

/// A piece of a tool's answer, as MCP has it.
public enum Content: Sendable, Equatable {
    case text(String), png(Data)

    public var json: [String: Any] {
        switch self {
        case .text(let text): ["type": "text", "text": text]
        case .png(let data): ["type": "image", "data": data.base64EncodedString(), "mimeType": "image/png"]
        }
    }

    init?(json: [String: Any]) {
        if let text = json["text"] as? String { self = .text(text) }
        else if let image = json["data"] as? String, let data = Data(base64Encoded: image) { self = .png(data) }
        else { return nil }
    }
}

/// What a tool is given. Agents sometimes send numbers as text, so both are read.
public struct Arguments: @unchecked Sendable {
    public let values: [String: Any]
    public init(_ values: [String: Any]) { self.values = values }

    public func text(_ key: String) -> String? { values[key] as? String }
    public func number(_ key: String) -> Double? {
        if let n = values[key] as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        return (values[key] as? String).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil }
    }
    public func list(_ key: String) -> [String]? { values[key] as? [String] }
    func need(_ key: String) throws -> Double {
        guard let n = number(key), abs(n) < 100_000 else { throw DeviceError("\(key) is missing: a number, in the screen's pixels.") }
        return n
    }
}

public struct Tool: Sendable {
    public struct Field: Sendable {
        public let name: String, type: String, about: String, needed: Bool
    }
    public let name: String
    public let title: String
    public let about: String
    public let fields: [Field]
    public let changes: Bool            // false: it only looks

    public var schema: [String: Any] {
        var properties: [String: Any] = [:]
        for field in fields {
            properties[field.name] = field.type == "strings" ? ["type": "array", "items": ["type": "string"], "description": field.about] as [String: Any]
                : ["type": field.type, "description": field.about]
        }
        return ["type": "object", "properties": properties, "required": fields.filter(\.needed).map(\.name)]
    }

    private static let device = Field(name: "device", type: "string", about: "The device's id from list_devices. May be left out when only one is live.", needed: false)
    private static func f(_ name: String, _ type: String, _ about: String, needed: Bool = false) -> Field { Field(name: name, type: type, about: about, needed: needed) }
    private static let xy = [f("x", "number", "Pixels from the left", needed: true), f("y", "number", "Pixels from the top", needed: true)]
    private static let path = [f("from_x", "number", "Start, pixels from the left", needed: true), f("from_y", "number", "Start, pixels from the top", needed: true),
                               f("to_x", "number", "End, pixels from the left", needed: true), f("to_y", "number", "End, pixels from the top", needed: true)]

    public static let all: [Tool] = [
        Tool(name: "list_devices", title: "List devices", about: "Every board on USB and every simulator: id, whether its screen can be seen (live) or only its log (plain), size, firmware version, actions.", fields: [], changes: false),
        Tool(name: "screenshot", title: "Take a screenshot", about: "The device's screen right now as a picture, one pixel for each of the screen's. Coordinates in it are the ones tap and swipe take.", fields: [device], changes: false),
        Tool(name: "read_screen", title: "Read the screen", about: "The texts on the screen with their places, without a picture. The cheapest way to check what a screen says or to find what to tap.", fields: [device], changes: false),
        Tool(name: "tap", title: "Tap", about: "Taps the screen: at x and y, or in the middle of a text on it. Give hold_ms for a long press.", fields: [device, f("text", "string", "Tap this text instead of a point"), f("x", "number", "Pixels from the left"), f("y", "number", "Pixels from the top"), f("hold_ms", "number", "How long to hold, 80 if left out")], changes: true),
        Tool(name: "swipe", title: "Swipe", about: "Moves a finger from one point to another.", fields: [device] + path + [f("ms", "number", "How long it takes, 200 if left out; longer drags slowly")], changes: true),
        Tool(name: "run_action", title: "Run an action", about: "Runs one of the actions the firmware offers (list_devices names them), such as a side button or a reset.", fields: [device, f("name", "string", "The action's name", needed: true)], changes: true),
        Tool(name: "wait_for_text", title: "Wait for a text", about: "Waits until a text is on the screen. Use it after a tap or a flash instead of guessing a delay.", fields: [device, f("text", "string", "Part of the text, in any case", needed: true), f("seconds", "number", "At most this long, 10 if left out")], changes: false),
        Tool(name: "measure_frame_rate", title: "Measure the frame rate", about: "Measures how smooth the screen moves, on the device itself: frames a second while something moves, usual and slowest frame, frames that came late, and the time to draw one. With from_x, from_y, to_x and to_y it swipes there and back while it measures.", fields: [device, f("seconds", "number", "How long, 3 if left out")] + path.map { f($0.name, $0.type, $0.about) } + [f("ms", "number", "How long one swipe takes, 200 if left out")], changes: true),
        Tool(name: "read_logs", title: "Read the log", about: "The newest lines the device printed, oldest first. Works with any firmware.", fields: [device, f("lines", "number", "At most this many, 100 if left out"), f("contains", "string", "Only lines with this, in any case")], changes: false),
        Tool(name: "start_simulator", title: "Start a simulator", about: "Starts the built-in demo, or with command any program that speaks Boardglass on stdin and stdout.", fields: [f("name", "string", "What to call it"), f("command", "strings", "The program and its arguments"), f("folder", "string", "Where to start it"), f("size", "string", "For the demo: 466x466, 320x240, 172x320..."), f("round", "boolean", "For the demo: a round screen")], changes: true),
        Tool(name: "stop_simulator", title: "Stop a simulator", about: "Stops a simulator and takes it off the list.", fields: [f("device", "string", "The simulator's id", needed: true)], changes: true),
        Tool(name: "flash", title: "Flash a board", about: "Lets go of the board's port, runs your command (build and flash), connects again, and answers with the end of the command's output and the board's first log lines. {port} in the command becomes the port; ESPPORT is set too. Example: [\"idf.py\", \"-p\", \"{port}\", \"flash\"]", fields: [device, f("command", "strings", "The program and its arguments", needed: true), f("folder", "string", "Where to run it: the project's folder", needed: true), f("seconds", "number", "At most this long, 600 if left out")], changes: true),
        Tool(name: "setup", title: "How to add the library", about: "How to add Boardglass to firmware that doesn't have it, step by step, for ESP-IDF, Arduino and simulators.", fields: [], changes: false),
    ]
}

/// Does what agents ask.
@MainActor
public final class Desk {
    private let hub: Hub
    private let demo: String?
    public init(hub: Hub, demo: String?) { self.hub = hub; self.demo = demo }

    public func call(_ tool: String, _ a: Arguments) async throws -> [Content] {
        if tool == "list_devices" { return [.text(list())] }
        let note = hub.began(tool, a.text("device") ?? (try? pick(a))?.id, Self.summary(tool, a))
        do {
            let content = try await perform(tool, a)
            hub.ended(note, nil, failed: false)
            return content
        } catch {
            hub.ended(note, error.localizedDescription, failed: true)
            throw error
        }
    }

    private static func summary(_ tool: String, _ a: Arguments) -> String {
        func n(_ key: String) -> String { a.number(key).map { "\(Int($0))" } ?? "?" }
        return switch tool {
        case "screenshot": "Looked at the screen"
        case "read_screen": "Read the screen"
        case "tap": a.text("text").map { "Tapped \"\($0)\"" } ?? "Tapped \(n("x")), \(n("y"))"
        case "swipe": "Swiped \(n("from_x")), \(n("from_y")) to \(n("to_x")), \(n("to_y"))"
        case "run_action": a.text("name") ?? "Ran an action"
        case "wait_for_text": "Waited for \"\(a.text("text") ?? "")\""
        case "measure_frame_rate": "Measured the frame rate"
        case "read_logs": "Read the log"
        case "start_simulator": "Started a simulator"
        case "stop_simulator": "Stopped a simulator"
        case "release": "Flashing"
        case "reconnect": "Back after flashing"
        default: tool
        }
    }

    private func pick(_ a: Arguments) throws -> Device {
        if let id = a.text("device"), !id.isEmpty {
            if let device = hub.device(id) ?? hub.devices.first(where: { $0.name.lowercased() == id.lowercased() }) { return device }
            throw DeviceError("There is no device \"\(id)\". There are: \(hub.devices.map(\.id).joined(separator: ", ")).")
        }
        let here = hub.devices.filter { $0.state != .gone }, live = here.filter { $0.state == .live }
        if live.count == 1 { return live[0] }
        if live.isEmpty, here.count == 1 { return here[0] }
        if here.isEmpty { throw DeviceError("Nothing is connected. Plug a board in, or call start_simulator.") }
        throw DeviceError("Say which device: \(here.map(\.id).joined(separator: ", ")).")
    }

    private func list() -> String {
        if hub.devices.isEmpty { return "Nothing is connected. Plug a board in, or call start_simulator." }
        let devices: [[String: Any]] = hub.devices.map { d in
            var it: [String: Any] = ["id": d.id, "name": d.name, "kind": d.isSimulator ? "simulator" : "board"]
            it["state"] = switch d.state {
            case .live: "live"
            case .plain where d.announced: "plain: log only, its firmware has the Boardglass library but does not answer (stuck?)"
            case .plain: "plain: log only, its firmware has no Boardglass library (see the setup tool)"
            case .connecting: "connecting"
            case .busy: "busy: another program has its port"
            case .released(let why): "released: \(why)"
            case .gone: "gone"
            case .failed(let why): "failed: \(why)"
            }
            if let port = d.port { it["port"] = port.path }
            if let chip = d.chip { it["chip"] = chip }
            if let h = d.hello {
                it["screen"] = ["width": h.width, "height": h.height, "shape": h.round ? "round" : "rectangle"] as [String: Any]
                it["board"] = h.board
                it["firmware"] = h.version
                it["actions"] = h.actions
            }
            return it
        }
        return Self.json(devices)
    }

    static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private func perform(_ tool: String, _ a: Arguments) async throws -> [Content] {
        switch tool {
        case "screenshot":
            let device = try pick(a), picture = try await device.screenshot()
            guard let png = picture.png(round: device.hello?.round ?? false) else { throw DeviceError("The picture couldn't be made.") }
            return [.png(png), .text("\(device.name), \(picture.width) x \(picture.height) pixels\(device.hello?.round == true ? ", round" : "")")]
        case "read_screen":
            return [.text(Self.write(try await pick(a).texts()))]
        case "tap":
            let device = try pick(a), ms = Int(a.number("hold_ms") ?? 80)
            var at: CGPoint
            if let text = a.text("text"), !text.isEmpty {
                at = try await place(of: text, on: device)
            } else {
                at = CGPoint(x: try a.need("x"), y: try a.need("y"))
            }
            try await device.drag(from: at, to: at, ms: ms)
            return [.text("Tapped \(Int(at.x)), \(Int(at.y))\(ms > 300 ? " for \(ms) ms" : "").")]
        case "swipe":
            let (from, to) = try Self.path(a)
            try await pick(a).drag(from: from, to: to, ms: Int(a.number("ms") ?? 200))
            return [.text("Swiped.")]
        case "run_action":
            guard let name = a.text("name") else { throw DeviceError("name is missing.") }
            try await pick(a).run(action: name)
            return [.text("Ran \(name).")]
        case "wait_for_text":
            guard let text = a.text("text"), !text.isEmpty else { throw DeviceError("text is missing.") }
            return [.text(try await wait(for: text, on: pick(a), seconds: min(max(a.number("seconds") ?? 10, 0), 300)))]
        case "measure_frame_rate":
            return [.text(try await measure(pick(a), a))]
        case "read_logs":
            let device = try pick(a), most = min(max(Int(a.number("lines") ?? 100), 1), 2000)
            var lines = device.logs.map(\.text)
            if let part = a.text("contains"), !part.isEmpty { lines = lines.filter { $0.localizedCaseInsensitiveContains(part) } }
            return [.text(lines.isEmpty ? "No lines." : lines.suffix(most).joined(separator: "\n"))]
        case "start_simulator":
            let device = hub.start(try simulator(a))
            for _ in 0..<50 where device.state == .connecting { try await Task.sleep(for: .milliseconds(100)) }
            guard device.state == .live else {
                let said = device.logs.suffix(10).map(\.text).joined(separator: "\n")
                let why: String = if case .failed(let why) = device.state { why } else { "it didn't answer hello on stdout" }
                hub.forget(device)
                throw DeviceError("The simulator didn't start: \(why).\(said.isEmpty ? "" : "\n" + said)")
            }
            return [.text("Started \(device.id), \(device.hello?.width ?? 0) x \(device.hello?.height ?? 0).")]
        case "stop_simulator":
            let device = try pick(a)
            guard device.isSimulator else { throw DeviceError("\(device.id) is a board, not a simulator.") }
            hub.forget(device)
            return [.text("Stopped \(device.id).")]
        case "release":                                     // the two halves of flash; the command itself runs in the agent's own process
            let device = try pick(a)
            guard let port = device.port else { throw DeviceError("\(device.id) is a simulator. Stop it, build, and start it again.") }
            device.release(a.text("why") ?? "an agent is flashing it")
            return [.text(port.path)]
        case "reconnect":
            return [.text(try await back(pick(a)))]
        default:
            throw DeviceError("There is no tool \"\(tool)\".")
        }
    }

    private static func write(_ texts: [ScreenText]) -> String {
        texts.isEmpty ? "No texts on the screen." : texts.map { "\"\($0.text)\" at x \($0.x), y \($0.y), \($0.w) x \($0.h)" }.joined(separator: "\n")
    }

    private static func path(_ a: Arguments) throws -> (CGPoint, CGPoint) {
        (CGPoint(x: try a.need("from_x"), y: try a.need("from_y")), CGPoint(x: try a.need("to_x"), y: try a.need("to_y")))
    }

    private func place(of text: String, on device: Device) async throws -> CGPoint {
        guard let size = device.hello else { _ = try await device.texts(); throw DeviceError("The device isn't ready.") }
        let all = try await device.texts().filter { t in
            (0..<size.width).contains(t.x + t.w / 2) && (0..<size.height).contains(t.y + t.h / 2)     // not on a page beside this one
        }
        let found = all.filter { $0.text.compare(text, options: .caseInsensitive) == .orderedSame }
        let some = found.isEmpty ? all.filter { $0.text.localizedCaseInsensitiveContains(text) } : found
        guard let one = some.first else { throw DeviceError("\"\(text)\" isn't on the screen. It says:\n\(Self.write(all))") }
        guard some.count == 1 else { throw DeviceError("\"\(text)\" is there \(some.count) times. Tap one by its place:\n\(Self.write(some))") }
        return CGPoint(x: one.x + one.w / 2, y: one.y + one.h / 2)
    }

    private func wait(for text: String, on device: Device, seconds: Double) async throws -> String {
        let from = Date()
        var said: [ScreenText] = [], trouble: Error?
        repeat {
            do {
                said = try await device.texts()
                trouble = nil
                if let hit = said.first(where: { $0.text.localizedCaseInsensitiveContains(text) }) {
                    return String(format: "\"%@\" is there, after %.1f s.", hit.text, Date().timeIntervalSince(from))
                }
            } catch { trouble = error }                     // it may be restarting
            try await Task.sleep(for: .milliseconds(150))
        } while Date().timeIntervalSince(from) < seconds
        if let trouble { throw trouble }
        throw DeviceError("\"\(text)\" didn't come within \(Int(seconds)) s. The screen says:\n\(Self.write(said))")
    }

    private func measure(_ device: Device, _ a: Arguments) async throws -> String {
        let seconds = min(max(a.number("seconds") ?? 3, 0.5), 60), ms = Int(a.number("ms") ?? 200)
        let swipes = a.number("from_x") != nil
        let path = swipes ? try Self.path(a) : nil
        let frames = try await device.measure(seconds: seconds) {
            guard let (from, to) = path else { return }
            let until = Date().addingTimeInterval(seconds)
            var there = true
            while Date() < until {
                try await device.drag(from: there ? from : to, to: there ? to : from, ms: ms)
                there.toggle()
                try await Task.sleep(for: .milliseconds(350))
            }
        }
        guard let s = Smoothness(frames) else {
            return "Nothing moved: \(frames.count) frames in \(seconds) s. That isn't slow, only still. Measure during a swipe or an animation."
        }
        let work = frames.map(\.work).sorted()
        return Self.json(["fps_while_moving": (s.fps * 10).rounded() / 10, "frames": s.frames, "usual_frame_ms": s.typicalMs, "slowest_frame_ms": s.slowestMs,
                          "frames_over_25_ms": s.late, "usual_drawing_ms": work[work.count / 2], "slowest_drawing_ms": work[work.count - 1],
                          "mirrored_picture": "paused while measuring"])
    }

    private func simulator(_ a: Arguments) throws -> Simulator {
        if let command = a.list("command"), !command.isEmpty {
            let name = (command[0] as NSString).lastPathComponent
            return Simulator(name: a.text("name") ?? name, command: command, folder: a.text("folder"))
        }
        return try demo(size: a.text("size") ?? "466x466", round: a.values["round"] as? Bool ?? (a.text("size") == nil), name: a.text("name") ?? "Demo")
    }

    public func demo(size: String, round: Bool, name: String) throws -> Simulator {
        guard let demo else { throw DeviceError("This build has no demo simulator.") }
        return Simulator(name: name, command: [demo, "--size", size, "--name", name] + (round ? ["--round"] : []))
    }

    private func back(_ device: Device) async throws -> String {
        let before = device.logs.last?.id ?? 0
        func connect() async throws {
            device.reconnect()
            for _ in 0..<200 {
                if device.state == .live { break }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await connect()
        // Not one line from it: its USB may be stuck rather than the board.
        var unstuck = false
        if device.state != .live, !device.logs.contains(where: { $0.id > before }), let port = device.port {
            device.release("its USB is being reset")
            unstuck = USB.reset(port)
            if unstuck { try await Task.sleep(for: .seconds(3)) }
            try await connect()
        }
        try await Task.sleep(for: .seconds(1))
        let lines = device.logs.filter { $0.id > before }.prefix(60).map(\.text).joined(separator: "\n")
        var how = switch device.state {
        case .live: "\(device.id) is back and live, firmware \(device.hello?.version ?? "?")."
        case .plain: "\(device.id) is back, without the Boardglass library: only its log can be read."
        default: "\(device.id) didn't come back within 20 s."
        }
        if unstuck { how += " Nothing came from it at first, so its USB connection was reset once, as unplugging it would (it kept its power)." }
        return lines.isEmpty ? how : how + "\nIts first log lines:\n" + lines
    }
}
