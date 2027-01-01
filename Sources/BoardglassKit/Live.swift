import CoreGraphics
import Foundation

/// A picture the device pushed by itself, as it came off the wire.
public struct LivePicture: Sendable {
    public var number: Int
    public var packed: Data
    public var bytes: Int
    public var crc: String
    public var isWhole: Bool { packed.count == bytes && UInt32(crc, radix: 16) == crc32(packed) }
}

/// The screen as the live pictures have built it up. See docs/PROTOCOL.md, "Live pictures".
struct LiveCanvas {
    let width: Int
    let height: Int
    private(set) var pixels: [UInt16]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt16](repeating: 0, count: width * height)
    }

    mutating func apply(_ packed: Data) throws {
        let width = width, height = height
        try packed.withUnsafeBytes { raw in
            try pixels.withUnsafeMutableBufferPointer { canvas in
                let end = raw.count
                var at = 0
                var halves: [(x: Int, y: Int, w: Int, h: Int)] = []
                func byte() throws -> Int {
                    guard at < end else { throw Picture.Failure.damaged }
                    defer { at += 1 }
                    return Int(raw[at])
                }
                func word() throws -> Int { let low = try byte(); return try low | byte() << 8 }

                while at < end {
                    let step = try byte(), x = try word(), y = try word(), w = try word(), h = try word()
                    guard step == 1 || step == 2, w > 0, h > 0, x + w <= width, y + h <= height else { throw Picture.Failure.damaged }
                    let across = (w + step - 1) / step, count = across * ((h + step - 1) / step)
                    var seen = [UInt16](repeating: 0, count: 64)
                    var last: UInt16 = 0, n = 0, column = 0, row = y * width + x
                    func put(_ p: UInt16) {
                        canvas[row + column * step] = p
                        n += 1
                        column += 1
                        if column == across { column = 0; row += step * width }
                    }
                    while n < count {
                        let op = try byte()
                        if op < 0x40 {
                            guard n + op + 1 <= count else { throw Picture.Failure.damaged }
                            for _ in 0...op { put(last) }
                            continue
                        }
                        var r = Int(last >> 11), g = Int(last >> 5 & 63), b = Int(last & 31)
                        if op < 0x80 {
                            r += (op >> 4 & 3) - 2; g += (op >> 2 & 3) - 2; b += (op & 3) - 2
                            last = UInt16((r & 31) << 11 | (g & 63) << 5 | b & 31)
                        } else if op < 0xC0 {
                            let dg = (op & 63) - 32, both = try byte()
                            r += (dg >> 1) + (both >> 4) - 8; g += dg; b += (dg >> 1) + (both & 15) - 8
                            last = UInt16((r & 31) << 11 | (g & 63) << 5 | b & 31)
                        } else if op < 0xFE {
                            last = seen[op & 63]
                        } else if op == 0xFE {
                            last = UInt16(try word())
                        } else {
                            throw Picture.Failure.damaged
                        }
                        seen[Int((UInt32(last) &* 0x9E35 & 0xFFFF) >> 10)] = last
                        put(last)
                    }
                    if step == 2 { halves.append((x, y, w, h)) }
                }

                // What came at half the size: the pixels between are the middle of their neighbours, once every part is in its place.
                func middle(_ a: UInt16, _ b: UInt16) -> UInt16 { (a & b) &+ (((a ^ b) & 0xF7DE) >> 1) }
                for part in halves {
                    for y in stride(from: part.y, to: part.y + part.h, by: 2) {
                        let row = y * width
                        for x in stride(from: part.x + 1, to: part.x + part.w, by: 2) {
                            canvas[row + x] = middle(canvas[row + x - 1], canvas[x + 1 < width ? row + x + 1 : row + x - 1])
                        }
                    }
                }
                // Only now the rows between: they reach into the next part, whose own row has to be whole first.
                for part in halves {
                    for y in stride(from: part.y + 1, to: part.y + part.h, by: 2) {
                        let row = y * width, below = y + 1 < height ? row + width : row - width
                        for x in part.x..<part.x + part.w { canvas[row + x] = middle(canvas[row - width + x], canvas[below + x]) }
                    }
                }
            }
        }
    }
}

/// Unpacks live pictures away from the main thread. When the screen in the app is behind, only the newest is shown.
final class LiveScreen: @unchecked Sendable {
    private let queue = DispatchQueue(label: "boardglass.live", qos: .userInteractive)
    private var canvas: LiveCanvas
    private let round: Bool
    private var next = 0
    private var broken = false, dirty = false, showing = false
    private let show: @MainActor (CGImage) -> Void
    private let onBroken: @Sendable () -> Void

    init(width: Int, height: Int, round: Bool, show: @escaping @MainActor (CGImage) -> Void, onBroken: @escaping @Sendable () -> Void) {
        canvas = LiveCanvas(width: width, height: height)
        self.round = round
        self.show = show
        self.onBroken = onBroken
    }

    func take(_ picture: LivePicture) {
        queue.async { [self] in
            if picture.number == 0 { next = 0; broken = false }     // the whole screen: a fresh start
            guard !broken else { return }
            do {
                guard picture.number == next, picture.isWhole else { throw Picture.Failure.damaged }
                try canvas.apply(picture.packed)
            } catch {
                broken = true
                onBroken()
                return
            }
            next += 1
            dirty = true
            publish()
        }
    }

    private func publish() {
        guard dirty, !showing else { return }
        dirty = false
        guard let image = Picture(width: canvas.width, height: canvas.height, pixels: canvas.pixels).image(round: round) else { return }
        showing = true
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated { show(image) }
            queue.async { [self] in showing = false; publish() }
        }
    }
}
