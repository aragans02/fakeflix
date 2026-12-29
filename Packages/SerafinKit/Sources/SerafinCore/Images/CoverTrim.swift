import CoreGraphics
import Synchronization

/// Finds the square cover inside a picture that has plain bars around it.
///
/// Music that came from a video site often carries the video's thumbnail: the square cover in the middle of a wide
/// picture, with flat colour either side, and sometimes black above and below as well. The bars are in the file, so the
/// picture's own shape says nothing about them. A wide or tall picture that really fills its frame is left alone.
public enum CoverTrim {
    /// The width and height the picture is looked at in, which is enough to tell a plain bar from a picture.
    private static let side = 96
    /// How far a bar's pixels may be from its colour, out of 255, for JPEG's noise.
    private static let tolerance = 18
    /// What was found for each picture, so a list that's scrolled looks at each only once.
    private static let found = Mutex<[String: CGRect?]>([:])

    /// The square cover inside `image` without its bars, or nil when it has none.
    ///
    /// - Parameters:
    ///   - image: The picture, upright.
    ///   - id: What tells this picture from others, such as ``Artwork/pictureID(_:of:)``, to remember the answer under.
    public static func trimmed(_ image: CGImage, id: String?) -> CGImage? {
        let part: CGRect?
        if let id, let known = found.withLock({ $0[id] }) {
            part = known
        } else {
            part = square(in: image)
            if let id {
                found.withLock {
                    if $0.count > 2000 { $0.removeAll() }
                    $0.updateValue(part, forKey: id)
                }
            }
        }
        guard let part else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        return image.cropping(
            to: CGRect(
                x: part.minX * size.width, y: part.minY * size.height, width: part.width * size.width,
                height: part.height * size.height
            ).integral)
    }

    /// Where the square cover is in `image`, in fractions of its width and height, or nil when it's square already or
    /// has no bars.
    static func square(in image: CGImage) -> CGRect? {
        let ratio = CGFloat(image.width) / CGFloat(max(image.height, 1))
        guard image.height > 0, !(0.92...1.09).contains(ratio) else { return nil }
        guard let pixels = smallPixels(of: image) else { return nil }
        let isWide = ratio > 1
        // Along the long side `line` counts, and `across` along the short one, so one search does for both shapes.
        func colour(_ line: Int, _ across: Int) -> SIMD4<Int> {
            let base = isWide ? (across * side + line) * 4 : (line * side + across) * 4
            return SIMD4(Int(pixels[base]), Int(pixels[base + 1]), Int(pixels[base + 2]), 0)
        }
        func isPlain(_ colours: [SIMD4<Int>]) -> Bool {
            guard !colours.isEmpty else { return true }
            let sum = colours.reduce(SIMD4<Int>.zero) { $0 &+ $1 }
            let mean = SIMD4(sum.x / colours.count, sum.y / colours.count, sum.z / colours.count, 0)
            let off = colours.count { colour in
                let gap = colour &- mean
                return max(abs(gap.x), abs(gap.y), abs(gap.z)) > tolerance
            }
            return off * 50 <= colours.count
        }
        let long = isWide ? ratio : 1 / ratio

        // Plain edges along the short side, as black above and below a wide thumbnail. Even, or they're the picture's.
        var edge = 0
        while edge < side / 4, isPlain((0..<side).map { colour($0, edge) }),
            isPlain((0..<side).map { colour($0, side - 1 - edge) })
        {
            edge += 1
        }
        for inset in edge > 0 ? [edge, 0] : [0] {
            let short = 1 - 2 * CGFloat(inset) / CGFloat(side)
            // The share of the long side a square as deep as what's left takes, and the bar at each end of it.
            let share = short / long
            let bar = Int((1 - share) / 2 * CGFloat(side)) - 1
            guard bar >= 2 else { continue }
            let rows = inset..<(side - inset)
            let isBarred = [0..<bar, (side - bar)..<side].allSatisfy { lines in
                isPlain(lines.flatMap { line in rows.map { colour(line, $0) } })
            }
            guard isBarred else { continue }
            // A hair inside, so no sliver of the bar shows.
            let kept = CGSize(width: share * 0.99, height: short * 0.99)
            let part = isWide ? kept : CGSize(width: kept.height, height: kept.width)
            return CGRect(x: (1 - part.width) / 2, y: (1 - part.height) / 2, width: part.width, height: part.height)
        }
        return nil
    }

    /// `image` squeezed into a small square of RGBA pixels, its top row first.
    private static func smallPixels(of image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}
