import Foundation

/// A device's answer to `hello`.
public struct Hello: Codable, Sendable, Equatable {
    public var `protocol`: Int
    public var name: String
    public var board: String
    public var version: String
    public var width: Int
    public var height: Int
    public var round: Bool
    public var texts: Bool
    public var actions: [String]
}

/// One text on the screen and where it is, in the screen's pixels.
public struct ScreenText: Codable, Sendable, Equatable {
    public var text: String
    public var x: Int
    public var y: Int
    public var w: Int
    public var h: Int
}

/// What a device reports about twice a second.
public struct Stats: Codable, Sendable, Equatable {
    public var span: Int                 // milliseconds
    public var lost: Int
    public var heap: Int?
    public var heapLeast: Int?
    public var frames: [[Int]]           // since the one before, time to draw it; in units of 10 microseconds
}

/// One frame, in milliseconds. `gap` is nil for the first after a rest: nothing was moving, so it wasn't slow.
public struct Frame: Sendable, Equatable {
    public var gap: Double?
    public var work: Double
    public init(gap: Double?, work: Double) { self.gap = gap; self.work = work }
}

public extension Stats {
    var list: [Frame] {
        frames.compactMap { $0.count == 2 ? Frame(gap: $0[0] > 0 ? Double($0[0]) / 100 : nil, work: Double($0[1]) / 100) : nil }
    }
}

/// What a stretch of frames says about smoothness.
public struct Smoothness: Sendable, Equatable, Codable {
    public var frames: Int
    public var fps: Double               // while something moved
    public var slowestMs: Double
    public var typicalMs: Double         // half of the frames were faster
    public var late: Int                 // frames that came more than half a frame after the 60 Hz beat

    /// Nil when nothing moved.
    public init?(_ frames: [Frame]) {
        let gaps = frames.compactMap(\.gap).sorted()
        guard !gaps.isEmpty else { return nil }
        self.frames = gaps.count
        fps = 1000 * Double(gaps.count) / gaps.reduce(0, +)
        slowestMs = gaps[gaps.count - 1]
        typicalMs = gaps[gaps.count / 2]
        late = gaps.filter { $0 > 25 }.count
    }
}

enum Line: Equatable {
    case log(String)
    case ready
    case stats(Stats)
    case data(id: Int, String)
    case pixels(id: Int, Data)
    case live(Data)                                    // part of a picture nobody asked for
    case picture(number: Int, bytes: Int, crc: String)   // and its end
    case done(id: Int, String)
    case refused(id: Int, String)
    case junk

    init(_ text: String) {
        // A log line without its end can stand in front of ours.
        guard let mark = text.range(of: "@bg ") else { self = .log(text); return }
        let parts = text[mark.upperBound...].split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { self = .junk; return }
        let rest = parts.count > 2 ? parts[2] : ""
        if parts[0] == "!" {
            if parts[1] == "ready" { self = .ready; return }
            if parts[1] == "stats", let stats = try? JSONDecoder().decode(Stats.self, from: Data(rest.utf8)) { self = .stats(stats); return }
            if parts[1] == ":", let bytes = Data(base64Encoded: rest) { self = .live(bytes); return }
            struct End: Decodable { var number: Int, bytes: Int, crc: String }
            if parts[1] == "picture", let end = try? JSONDecoder().decode(End.self, from: Data(rest.utf8)) { self = .picture(number: end.number, bytes: end.bytes, crc: end.crc); return }
            self = .junk
            return
        }
        guard let id = Int(parts[0]) else { self = .junk; return }
        switch parts[1] {
        case "+": self = .data(id: id, rest)
        case ":": self = Data(base64Encoded: rest).map { .pixels(id: id, $0) } ?? .junk
        case "ok": self = .done(id: id, rest)
        case "err": self = .refused(id: id, rest)
        default: self = .junk
        }
    }
}
