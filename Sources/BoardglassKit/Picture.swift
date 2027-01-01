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

    /// On a round screen the corners don't exist, so they are left clear.
    public func image(round: Bool = false) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: pixels.count * 4)
        let cx = Double(width - 1) / 2, cy = Double(height - 1) / 2, radius = Double(min(width, height)) / 2
        for y in 0..<height {
            for x in 0..<width {
                let p = pixels[y * width + x], at = (y * width + x) * 4
                var alpha = 1.0
                if round {
                    let dx = Double(x) - cx, dy = Double(y) - cy
                    alpha = min(1, max(0, radius - (dx * dx + dy * dy).squareRoot() + 0.5))
                }
                bytes[at] = UInt8(Double((Int(p >> 11) * 255 + 15) / 31) * alpha)
                bytes[at + 1] = UInt8(Double((Int(p >> 5 & 63) * 255 + 31) / 63) * alpha)
                bytes[at + 2] = UInt8(Double((Int(p & 31) * 255 + 15) / 31) * alpha)
                bytes[at + 3] = UInt8(255 * alpha)
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    public func png(round: Bool = false) -> Data? {
        guard let image = image(round: round) else { return nil }
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, nil)
        return CGImageDestinationFinalize(to) ? data as Data : nil
    }
}

func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = ~0
    for byte in data {
        crc ^= UInt32(byte)
        for _ in 0..<8 { crc = crc & 1 != 0 ? crc >> 1 ^ 0xEDB8_8320 : crc >> 1 }
    }
    return ~crc
}
