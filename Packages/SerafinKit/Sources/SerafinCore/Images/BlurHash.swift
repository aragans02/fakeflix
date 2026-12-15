import CoreGraphics
import Foundation
import JellyfinAPI
import Synchronization

/// Turns the short BlurHash strings Jellyfin sends with each item into small blurred pictures, shown in a picture's
/// place until the real one arrives, so a screen of covers is never a screen of grey boxes.
///
/// The decoding follows the published BlurHash algorithm (Wolt, MIT licence). Pictures are 24 pixels wide, which is
/// plenty for a blur, and kept in memory so each string is decoded once.
public enum BlurHash {
    private static let cache = Mutex<[String: CGImage]>([:])
    private static let size = 24

    /// The blurred picture for `item`'s image in `role`, or nil when the server sent no hash for it.
    public static func image(_ role: ImageRole, of item: BaseItemDto) -> CGImage? {
        guard let source = ImageURLs.source(role, of: item),
            let hashes = item.imageBlurHashes, let hash = Self.hashes(hashes, type: source.type)?[source.tag]
        else { return nil }
        return image(hash)
    }

    /// The blurred picture for `hash`, or nil when it isn't a valid BlurHash.
    public static func image(_ hash: String) -> CGImage? {
        if let cached = cache.withLock({ $0[hash] }) { return cached }
        guard let decoded = decode(hash, width: size, height: size) else { return nil }
        cache.withLock {
            if $0.count > 2000 { $0.removeAll() }
            $0[hash] = decoded
        }
        return decoded
    }

    private static func hashes(_ all: ImageBlurHashes, type: ImageType) -> [String: String]? {
        switch type {
        case .primary: all.primary
        case .backdrop: all.backdrop
        case .thumb: all.thumb
        case .logo: all.logo
        default: nil
        }
    }

    // MARK: - Decoding

    private static let characters = Array(
        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~")
    private static let values: [Character: Int] = Dictionary(
        uniqueKeysWithValues: characters.enumerated().map { ($1, $0) })

    private static func decode83(_ text: Substring) -> Int? {
        var value = 0
        for character in text {
            guard let digit = values[character] else { return nil }
            value = value * 83 + digit
        }
        return value
    }

    static func decode(_ hash: String, width: Int, height: Int, punch: Float = 1) -> CGImage? {
        let chars = Array(hash)
        guard chars.count >= 6, let sizeFlag = decode83(Substring(String(chars[0]))) else { return nil }
        let numY = sizeFlag / 9 + 1
        let numX = sizeFlag % 9 + 1
        guard chars.count == 4 + 2 * numX * numY,
            let quantisedMax = decode83(Substring(String(chars[1]))),
            let dcValue = decode83(Substring(String(chars[2...5])))
        else { return nil }
        let maximum = Float(quantisedMax + 1) / 166
        var colours: [(Float, Float, Float)] = [decodeDC(dcValue)]
        for index in 1..<(numX * numY) {
            let start = 4 + index * 2
            guard let value = decode83(Substring(String(chars[start..<(start + 2)]))) else { return nil }
            colours.append(decodeAC(value, maximum: maximum * punch))
        }

        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        var cosX = [Float](repeating: 0, count: width * numX)
        var cosY = [Float](repeating: 0, count: height * numY)
        for x in 0..<width {
            for i in 0..<numX { cosX[x * numX + i] = cos(Float.pi * Float(x) * Float(i) / Float(width)) }
        }
        for y in 0..<height {
            for j in 0..<numY { cosY[y * numY + j] = cos(Float.pi * Float(y) * Float(j) / Float(height)) }
        }
        for y in 0..<height {
            for x in 0..<width {
                var r: Float = 0
                var g: Float = 0
                var b: Float = 0
                for j in 0..<numY {
                    for i in 0..<numX {
                        let basis = cosX[x * numX + i] * cosY[y * numY + j]
                        let colour = colours[i + j * numX]
                        r += colour.0 * basis
                        g += colour.1 * basis
                        b += colour.2 * basis
                    }
                }
                let offset = (y * width + x) * 4
                pixels[offset] = linearToSRGB(r)
                pixels[offset + 1] = linearToSRGB(g)
                pixels[offset + 2] = linearToSRGB(b)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func decodeDC(_ value: Int) -> (Float, Float, Float) {
        (sRGBToLinear(value >> 16), sRGBToLinear((value >> 8) & 255), sRGBToLinear(value & 255))
    }

    private static func decodeAC(_ value: Int, maximum: Float) -> (Float, Float, Float) {
        let r = value / (19 * 19)
        let g = (value / 19) % 19
        let b = value % 19
        return (
            signPow((Float(r) - 9) / 9, 2) * maximum,
            signPow((Float(g) - 9) / 9, 2) * maximum,
            signPow((Float(b) - 9) / 9, 2) * maximum
        )
    }

    private static func signPow(_ value: Float, _ exponent: Float) -> Float {
        copysign(pow(abs(value), exponent), value)
    }

    private static func sRGBToLinear(_ value: Int) -> Float {
        let v = Float(value) / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    private static func linearToSRGB(_ value: Float) -> UInt8 {
        let v = max(0, min(1, value))
        return v <= 0.0031308
            ? UInt8(v * 12.92 * 255 + 0.5) : UInt8((1.055 * pow(v, 1 / 2.4) - 0.055) * 255 + 0.5)
    }
}
