import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What is on a device's screen: RGB565, one value a pixel, the way the device had it.
public struct Picture: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt16]

    public enum Failure: Error, Equatable { case damaged }

    /// Unpacks the runs described in docs/PROTOCOL.md.
    public init(packed: Data, width: Int, height: Int) throws {
        let count = width * height
        guard width > 0, height > 0, count <= 4_000_000, packed.count % 2 == 0 else { throw Failure.damaged }
        var out = [UInt16]()
        out.reserveCapacity(count)
        try packed.withUnsafeBytes { raw in
            var at = 0
            func next() throws -> UInt16 {
                guard at + 2 <= raw.count else { throw Failure.damaged }
                defer { at += 2 }
                return UInt16(raw[at]) | UInt16(raw[at + 1]) << 8
            }
            while at < raw.count {
                let head = try next()
                let n = Int(head & 0x7FFF)
                guard n > 0, out.count + n <= count else { throw Failure.damaged }
                if head & 0x8000 != 0 {
                    for _ in 0..<n { out.append(try next()) }
                } else {
                    out.append(contentsOf: repeatElement(try next(), count: n))
                }
            }
        }
        guard out.count == count else { throw Failure.damaged }
        self.width = width
        self.height = height
        pixels = out
    }

    init(width: Int, height: Int, pixels: [UInt16]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Every RGB565 value as the four bytes of an opaque pixel, worked out once.
    private static let colors: [UInt32] = (0..<65536).map { p in
        let r = UInt32(((p >> 11) * 255 + 15) / 31), g = UInt32(((p >> 5 & 63) * 255 + 31) / 63), b = UInt32(((p & 31) * 255 + 15) / 31)
        return r | g << 8 | b << 16 | 0xFF00_0000
    }

    /// On a round screen the corners don't exist, so they are left clear.
    public func image(round: Bool = false) -> CGImage? {
        var bytes = [UInt32](repeating: 0, count: pixels.count)
        let mask = round ? RoundMask.of(width, height) : nil
        Self.colors.withUnsafeBufferPointer { colors in
            pixels.withUnsafeBufferPointer { from in
                bytes.withUnsafeMutableBufferPointer { to in
                    for i in 0..<from.count { to[i] = colors[Int(from[i])] }
                    guard let mask else { return }
                    for i in mask.clear { to[i] = 0 }
                    for (i, alpha) in mask.edge {
                        let c = to[i]
                        let part = { (shift: UInt32) in UInt32(Double(c >> shift & 255) * alpha) << shift }
                        to[i] = part(0) | part(8) | part(16) | UInt32(255 * alpha) << 24
                    }
                }
            }
        }
        let data = bytes.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    public func png(round: Bool = false) -> Data? {
        guard let image = image(round: round) else { return nil }
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, nil)
        return CGImageDestinationFinalize(to) ? data as Data : nil
    }
}

private let crcTable: [UInt32] = (0..<256).map { n in
    (0..<8).reduce(UInt32(n)) { c, _ in c & 1 != 0 ? c >> 1 ^ 0xEDB8_8320 : c >> 1 }
}

func crc32(_ data: Data) -> UInt32 {
    crcTable.withUnsafeBufferPointer { table in
        data.withUnsafeBytes { raw in
            var crc: UInt32 = ~0
            for byte in raw { crc = table[Int(UInt8(truncatingIfNeeded: crc) ^ byte)] ^ crc >> 8 }
            return ~crc
        }
    }
}

/// Which pixels of a round screen are outside it, and which are on its rim.
private final class RoundMask: @unchecked Sendable {
    var clear: [Int] = []
    var edge: [(Int, Double)] = []

    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: [Int: RoundMask] = [:]

    static func of(_ width: Int, _ height: Int) -> RoundMask {
        lock.lock(); defer { lock.unlock() }
        if let mask = made[width << 16 | height] { return mask }
        let mask = RoundMask()
        let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2, radius = Double(min(width, height)) / 2
        for y in 0..<height {
            for x in 0..<width {
                let dx = Double(x) - cx, dy = Double(y) - cy
                let alpha = min(1, max(0, radius - (dx * dx + dy * dy).squareRoot() + 0.5))
                if alpha == 0 { mask.clear.append(y * width + x) } else if alpha < 1 { mask.edge.append((y * width + x, alpha)) }
            }
        }
        made[width << 16 | height] = mask
        return mask
    }
}
