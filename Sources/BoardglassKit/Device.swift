import CoreGraphics
import Foundation
import Observation

public struct Simulator: Codable, Sendable, Hashable {
    public var name: String
    public var command: [String]
    public var folder: String?
    public init(name: String, command: [String], folder: String? = nil) { self.name = name; self.command = command; self.folder = folder }
}

public struct LogLine: Identifiable, Sendable {
    public let id: Int
    public let at: Date
    public let text: String
}

/// A point on the charts: about half a second.
public struct Beat: Identifiable, Sendable {
    public let id: Int
    public let at: Date
    public let smoothness: Smoothness?      // nil: nothing moved
    public let work: Double?                // milliseconds to draw a frame, usually
    public let heap: Int?
}

public struct DeviceError: LocalizedError {
    public var errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}

/// A board on a cable or a simulator, and everything known about it.
@MainActor @Observable
public final class Device: Identifiable {
    public enum Kind { case board(Port), simulator(Simulator) }

    public enum State: Equatable {
        case connecting
        case live                     // it speaks Boardglass
        case plain                    // connected, its firmware doesn't
        case busy                     // another program has the port
        case released(String)         // let go of, for somebody else to use
        case gone
        case failed(String)
    }

    public let id: String             // what agents call it
    public internal(set) var kind: Kind
    public private(set) var state = State.connecting
    public private(set) var hello: Hello?
    /// The library has said it is there, whether or not it answers since.
    public private(set) var announced = false
    public private(set) var chip: String?
    public private(set) var image: CGImage?
    /// The same, small and seldom, for lists: they needn't follow sixty pictures a second.
    public private(set) var glyph: CGImage?
    public private(set) var picture: Picture?
    public private(set) var logs: [LogLine] = []
    public private(set) var beats: [Beat] = []
    public private(set) var recent: [Frame] = []
    public private(set) var heapLeast: Int?
    public private(set) var measuring = false
    public var baud = 115_200 { didSet { if baud != oldValue, port != nil { reconnect() } } }
    /// Where agents and people touch it, for the ripple on the picture.
    public private(set) var touches: [Touch] = []

    public struct Touch: Identifiable, Equatable, Sendable {
        public let id: Int
        public let from: CGPoint, to: CGPoint
        public let ms: Int
        public let at: Date
    }

    /// On screen in the app: then its picture is kept fresh.
    @ObservationIgnored public var seen = false { didSet { if seen { mirror() } } }

    @ObservationIgnored private var talk: Conversation?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var seq: Int?
    @ObservationIgnored private var glyphAt = Date.distantPast
    @ObservationIgnored private var canvas: LiveScreen?   // while the device pushes its pictures
    @ObservationIgnored private var lost = false          // a live picture was, so ask again
    @ObservationIgnored private var mirroring: Task<Void, Never>?
    @ObservationIgnored private var lastUse = Date.distantPast
    @ObservationIgnored private var still = 0              // > 0: no pictures now, somebody measures
    @ObservationIgnored private var pictureTurn = Turn()
    @ObservationIgnored private var fingerTurn = Turn()
    @ObservationIgnored private var heard: [Frame]?
    @ObservationIgnored private var greeting: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var retryAt = Date.distantPast

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }

    public var port: Port? { if case .board(let port) = kind { port } else { nil } }
    public var isSimulator: Bool { port == nil }

    public var name: String {
        if let name = hello?.name, !name.isEmpty { return name }
        switch kind {
        case .board(let port): return chip ?? port.name
        case .simulator(let it): return it.name
        }
    }

    public var detail: String {
        if let hello { return hello.board.isEmpty ? "\(hello.width) x \(hello.height)" : hello.board }
        return switch kind {
        case .board(let port): (port.path as NSString).lastPathComponent
        case .simulator: "Simulator"
        }
    }

    // MARK: Connecting

    public func connect() {
        guard talk == nil else { return }
        generation += 1
        announced = false
        let mine = generation
        let box = Mailbox { [weak self] events in
            guard let self, self.generation == mine else { return }
            for event in events { self.take(event) }
        }
        do {
            switch kind {
            case .board(let port):
                let fd = try Wire.openPort(port.path, baud: baud)
                talk = Conversation(input: fd, output: fd) { box.put($0) }
            case .simulator(let it):
                talk = try start(it, box)
            }
        } catch let error as Wire.Failure {
            state = error.busy ? .busy : .failed(error.localizedDescription)
            retryAt = Date().addingTimeInterval(2)
            return
        } catch {
            state = .failed(error.localizedDescription)
            retryAt = .distantFuture
            return
        }
        state = .connecting
        talk?.start()
        greet(tries: 3)
    }

    private func start(_ it: Simulator, _ box: Mailbox) throws -> Conversation {
        guard let program = it.command.first else { throw DeviceError("No program to start.") }
        let folder = URL(fileURLWithPath: it.folder ?? NSHomeDirectory())
        let p = Process(), toIt = Pipe(), fromIt = Pipe(), errors = Pipe()
        if program.contains("/") {
            p.executableURL = URL(fileURLWithPath: program, relativeTo: folder)
            p.arguments = Array(it.command.dropFirst())
        } else {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = it.command
        }
        p.currentDirectoryURL = folder
        p.standardInput = toIt
        p.standardOutput = fromIt
        p.standardError = errors
        errors.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") { box.put(.log(String(line))) }
        }
        p.terminationHandler = { p in
            if p.terminationStatus != 0, p.terminationReason == .exit { box.put(.log("The simulator stopped with exit code \(p.terminationStatus).")) }
        }
        try p.run()
        process = p
        // Copies of its ends of the pipes, which the wire closes itself.
        let input = dup(fromIt.fileHandleForReading.fileDescriptor), output = dup(toIt.fileHandleForWriting.fileDescriptor)
        _ = fcntl(output, F_SETNOSIGPIPE, 1)
        try? fromIt.fileHandleForReading.close()
        try? toIt.fileHandleForWriting.close()
        return Conversation(input: input, output: output) { box.put($0) }
    }

    private func greet(tries: Int) {
        greeting?.cancel()
        greeting = Task { [weak self] in
            // The last two come late, without "Connecting": a board that just restarted may still be booting.
            for n in 0..<(tries + 2) {
                guard let self, !Task.isCancelled, let talk = self.talk else { return }
                if n >= tries {
                    self.hello = nil
                    self.image = nil
                    self.glyph = nil
                    self.state = .plain
                    guard (try? await Task.sleep(for: .seconds(n == tries ? 4 : 10))) != nil, self.talk === talk else { return }
                }
                if let answer = try? await talk.ask("hello", wait: n == 0 ? 0.7 : 1.5),
                   let hello = try? JSONDecoder().decode(Hello.self, from: Data(answer.text.utf8)) {
                    guard !Task.isCancelled, self.talk === talk else { return }
                    guard hello.protocol == 1, hello.width > 0, hello.height > 0 else {
                        self.state = .failed("Its firmware speaks a newer Boardglass. Update this app.")
                        return
                    }
                    self.hello = hello
                    self.state = .live
                    self.seq = nil
                    self.mirroring?.cancel()
                    self.mirroring = nil
                    _ = try? await talk.ask("stats on")
                    self.mirror()
                    return
                }
            }
        }
    }

    public func lookAgain() {
        if talk == nil { connect() } else { state = .connecting; greet(tries: 3) }
    }

    /// Lets go of the port, so that another program can flash the board.
    public func release(_ why: String) {
        disconnect()
        state = .released(why)
    }

    public func reconnect() {
        disconnect()
        connect()
    }

    public func disconnect() {
        generation += 1
        greeting?.cancel()
        mirroring?.cancel()
        mirroring = nil
        talk?.close()
        talk = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
    }

    /// Called about once a second with the ports that are there.
    func tend(present: Bool) {
        guard port != nil else { return }
        if !present {
            if talk != nil { disconnect() }
            if state != .gone { state = .gone; image = nil; glyph = nil }
            return
        }
        switch state {
        case .gone: connect()
        case .busy, .failed: if talk == nil, Date() >= retryAt { connect() }
        default: break
        }
    }

    private func take(_ event: Conversation.Event) {
        switch event {
        case .log(let text):
            count += 1
            logs.append(LogLine(id: count, at: Date(), text: text))
            if logs.count > 5000 { logs.removeFirst(1000) }
            if let chip = Self.chip(in: text) { self.chip = chip }
        case .ready:
            announced = true
            greet(tries: 3)
        case .stats(let stats):
            let frames = stats.list
            heard?.append(contentsOf: frames)
            // A lone redraw now and then (a clock's hand) isn't motion, and would stand in the chart as a stall.
            if frames.filter({ $0.gap != nil }).count >= 5 { recent.append(contentsOf: frames) }
            if recent.count > 180 { recent.removeFirst(recent.count - 180) }
            heapLeast = stats.heapLeast ?? heapLeast
            count += 1
            let work = frames.map(\.work).sorted()
            beats.append(Beat(id: count, at: Date(), smoothness: Smoothness(frames), work: work.isEmpty ? nil : work[work.count / 2], heap: stats.heap))
            if beats.count > 600 { beats.removeFirst(100) }
        case .ended:
            disconnect()
            state = isSimulator ? .gone : .connecting
            if !isSimulator { retryAt = Date().addingTimeInterval(0.5); state = .failed("The connection was interrupted.") }
        }
    }

    /// The chip says what it is each time it starts: "ESP-ROM:esp32s3-20210327".
    nonisolated static func chip(in line: String) -> String? {
        if let at = line.range(of: "ESP-ROM:") {
            let name = line[at.upperBound...].prefix { $0.isLetter || $0.isNumber }.lowercased()
            guard name.hasPrefix("esp32") else { return nil }
            let model = name.dropFirst(5).uppercased()
            return model.isEmpty ? "ESP32" : "ESP32-\(model)"
        }
        return line.hasPrefix("ets Jun  8 2016") || line.hasPrefix("ets Jul 29 2019") ? "ESP32" : nil
    }

    // MARK: The screen

    private func live() throws -> Conversation {
        switch state {
        case .live: if let talk { return talk }
        case .plain where announced: throw DeviceError("\(name) has the Boardglass library but has stopped answering: the firmware is stuck, or never gets to boardglass_poll(). read_logs shows how far it got; flash a fix.")
        case .plain: throw DeviceError("\(name) is connected, but its firmware doesn't have the Boardglass library, so only its log can be read. Add the library (the setup tool says how) and flash it.")
        case .busy: throw DeviceError("Another program is using the port of \(name). Close it, for instance a serial monitor.")
        case .released(let why): throw DeviceError("\(name) was released: \(why). Reconnect it first.")
        case .gone: throw DeviceError("\(name) isn't connected any more.")
        case .connecting: throw DeviceError("\(name) is still connecting. Try again in a second.")
        case .failed(let why): throw DeviceError(why)
        }
        throw DeviceError("\(name) isn't connected.")
    }

    private func mirror() {
        guard mirroring == nil, state == .live, seen || Date().timeIntervalSince(lastUse) < 10, let talk else { return }
        mirroring = Task { [weak self] in
            defer { if let self, self.talk === talk { self.mirroring = nil } }
            guard (try? await talk.ask("watch on")) != nil else { return }
            var misses = 0, pushing = false, asked = Date.distantPast, pinged = Date()
            var pushes = true     // until it says it can't
            defer { talk.pictures(to: nil) }
            while !Task.isCancelled {
                guard let self, self.talk === talk else { return }
                guard self.seen || Date().timeIntervalSince(self.lastUse) < 10 else {
                    _ = try? await talk.ask("watch off")
                    pushing = false
                    if self.seen { _ = try? await talk.ask("watch on"); continue }
                    return
                }
                if self.still > 0 {
                    if pushing { _ = try? await talk.ask("live off"); pushing = false }
                    _ = try? await talk.ask("ping")          // it stops reporting when nobody is there
                    try? await Task.sleep(for: .milliseconds(300))
                    continue
                }
                // A device that can push its pictures is only listened to; the others are asked again and again.
                if pushes {
                    if !pushing || (self.lost && Date().timeIntervalSince(asked) > 0.3) {
                        self.listen(talk)
                        self.lost = false
                        asked = Date()
                        do {
                            _ = try await talk.ask("live on")
                            pushing = true
                        } catch Conversation.Failure.refused(let why) {
                            if why.hasPrefix("unknown command") || why.hasPrefix("no memory") { pushes = false }
                        } catch {
                            misses += 1
                            if misses == 3 { self.lookAgain(); return }
                        }
                    } else if Date().timeIntervalSince(pinged) > 2 {
                        pinged = Date()
                        if (try? await talk.ask("ping")) != nil { misses = 0 } else { misses += 1 }
                        if misses == 3 { self.lookAgain(); return }
                    }
                    if pushes {
                        try? await Task.sleep(for: .milliseconds(100))
                        continue
                    }
                }
                do {
                    try await self.fetch(talk, whole: false)
                    misses = 0
                } catch Conversation.Failure.refused {
                    // no picture yet
                } catch {
                    misses += 1
                    if misses == 3 { self.lookAgain(); return }
                }
                try? await Task.sleep(for: .milliseconds(self.isSimulator ? 16 : 40))
            }
        }
    }

    /// Takes the live pictures of this conversation.
    private func listen(_ talk: Conversation) {
        guard let hello else { return }
        let screen = LiveScreen(width: hello.width, height: hello.height, round: hello.round, show: { [weak self] image in
            guard let self, self.talk === talk else { return }
            self.show(image)
        }, onBroken: { [weak self] in
            Task { @MainActor in self?.lost = true }
        })
        canvas = screen
        talk.pictures { screen.take($0) }
    }

    private func show(_ image: CGImage) {
        self.image = image
        if Date().timeIntervalSince(glyphAt) > 1 { glyph = image; glyphAt = Date() }
    }

    private func fetch(_ talk: Conversation, whole: Bool) async throws {
        try await pictureTurn.run {
            let answer = try await talk.ask((whole ? "still" : "screen") + (self.seq.map { " \($0)" } ?? ""), wait: 8)
            struct Head: Decodable { var same: Bool?; var width: Int?; var height: Int?; var seq: Int?; var bytes: Int?; var crc: String? }
            let head = try JSONDecoder().decode(Head.self, from: Data(answer.text.utf8))
            if head.same == true { return }
            guard let w = head.width, let h = head.height, let seq = head.seq else { throw Picture.Failure.damaged }
            let round = self.hello?.round ?? false, packed = answer.pixels
            let (picture, image) = try await Task.detached(priority: .userInitiated) {
                guard packed.count == head.bytes, String(format: "%08x", crc32(packed)) == head.crc else { throw Picture.Failure.damaged }
                let picture = try Picture(packed: packed, width: w, height: h)
                return (picture, picture.image(round: round))
            }.value
            self.picture = picture
            if let image { self.show(image) }
            self.seq = seq
        }
    }

    /// The screen as it is now, all from one moment.
    public func screenshot() async throws -> Picture {
        let talk = try live()
        lastUse = Date()
        mirror()
        let until = Date().addingTimeInterval(6)
        while true {
            do {
                try await fetch(talk, whole: true)
                if let picture { return picture }
            } catch Conversation.Failure.refused(let why) where Date() < until {
                if why.hasPrefix("no memory") { throw DeviceError("\(name) has no memory for a copy of its screen. See borrow_screen in boardglass.h.") }
            } catch Picture.Failure.damaged where Date() < until {
                seq = nil
            }
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    public func texts() async throws -> [ScreenText] {
        let talk = try live()
        return try await talk.ask("texts").data.compactMap { try? JSONDecoder().decode(ScreenText.self, from: Data($0.utf8)) }
    }

    public func drag(from: CGPoint, to: CGPoint, ms: Int) async throws {
        let talk = try live()
        guard let hello else { return }
        for p in [from, to] where p.x < 0 || p.y < 0 || Int(p.x) >= hello.width || Int(p.y) >= hello.height {
            throw DeviceError("(\(Int(p.x)), \(Int(p.y))) is outside the screen, which is \(hello.width) x \(hello.height).")
        }
        let ms = min(max(ms, 20), 30_000)
        try await fingerTurn.run {
            self.count += 1
            let touch = Touch(id: self.count, from: from, to: to, ms: ms, at: Date())
            self.touches.append(touch)
            Task {
                try? await Task.sleep(for: .milliseconds(ms + 700))
                self.touches.removeAll { $0.id == touch.id }
            }
            _ = try await talk.ask("touch \(Int(from.x)) \(Int(from.y)) \(Int(to.x)) \(Int(to.y)) \(ms)", wait: Double(ms) / 1000 + 5)
        }
    }

    public func run(action: String) async throws {
        let talk = try live()
        guard let hello, hello.actions.contains(action) else {
            throw DeviceError("\(name) has no action \"\(action)\". It has: \(hello?.actions.joined(separator: ", ") ?? "none").")
        }
        _ = try await talk.ask("action \(action)")
    }

    /// Frames while `during` runs, and a little after. No pictures are sent meanwhile, because sending them takes the device's time.
    public func measure(seconds: Double, during: () async throws -> Void) async throws -> [Frame] {
        let talk = try live()
        guard !measuring else { throw DeviceError("\(name) is being measured already.") }
        measuring = true
        still += 1
        defer { measuring = false; still -= 1; heard = nil }
        try await pictureTurn.run { }                       // the last picture is through
        _ = try? await talk.ask("live off")                 // and none are pushed; an older device refuses, which is as good
        _ = try await talk.ask("stats on")                  // starts a fresh count
        heard = []
        let from = Date()
        try await during()
        while Date().timeIntervalSince(from) < seconds {
            try await Task.sleep(for: .milliseconds(100))
            if Int(Date().timeIntervalSince(from) * 10) % 20 == 0 { _ = try? await talk.ask("ping") }
        }
        try await Task.sleep(for: .milliseconds(600))       // the last report
        return heard ?? []
    }

    /// Keeps a device reporting that isn't on screen.
    func keepAlive() {
        guard state == .live, mirroring == nil, let talk else { return }
        Task { if (try? await talk.ask("ping")) == nil, self.talk === talk { self.lookAgain() } else if beats.last.map({ Date().timeIntervalSince($0.at) > 3 }) ?? true { _ = try? await talk.ask("stats on") } }
    }
}

/// One at a time, in the order they came.
@MainActor
final class Turn {
    private var last: Task<Void, Never>?

    func run<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = last
        let mine = Task { @MainActor in
            await before?.value
            return try await work()
        }
        last = Task { _ = try? await mine.value }
        return try await mine.value
    }
}

/// Carries events from the wire's queue to the main thread, many at a time.
final class Mailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Conversation.Event] = []
    private let open: @MainActor ([Conversation.Event]) -> Void

    init(open: @escaping @MainActor ([Conversation.Event]) -> Void) { self.open = open }

    func put(_ event: Conversation.Event) {
        let first = lock.withLock { waiting.append(event); return waiting.count == 1 }
        guard first else { return }
        DispatchQueue.main.async { [self] in
            let events = lock.withLock { defer { waiting = [] }; return waiting }
            MainActor.assumeIsolated { open(events) }
        }
    }
}
