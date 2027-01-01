import CoreGraphics
import Foundation

/// A cover as the iPhone's Lock Screen shows it from edge to edge: whole, in a taller picture where its colours carry on
/// around it, so there's no border. It doesn't move.
enum TallCover {
    /// The size of the picture, in pixels: as wide as the Lock Screen's and three to four, the shape iOS asks for.
    static let width = 1080
    static let height = 1440
    /// How far down the picture a square cover starts. There's more room under it, where the controls are.
    static let top = (height - width) / 3
    /// The part of the picture's height between the Lock Screen's clock and its controls, which a tall cover stays in.
    static let clear = 90..<1390

    /// The tall picture of `cover`, which is upright. A cover within a few per cent of square fills the width, and loses
    /// that little. Any other, such as a book's, keeps its own shape.
    static func picture(of cover: CGImage) -> CGImage? {
        guard cover.width > 0, cover.height > 0 else { return nil }
        let frame = frame(ofCover: cover.width, by: cover.height)
        let fitted = frame.width == frame.height ? square(cover, side: frame.width) : cover
        guard let fitted, var pixels = pixels(of: fitted, width: frame.width, height: frame.height) else { return nil }
        if frame.width < width {
            // The sides are the top and bottom of the cover on its side.
            pixels = turned(pixels, width: frame.width, height: frame.height)
            pixels = extended(pixels, width: frame.height, rows: frame.width, height: width, top: frame.left)
            pixels = turned(pixels, width: frame.height, height: width)
        }
        pixels = extended(pixels, width: width, rows: frame.height, height: height, top: frame.top)
        return image(of: pixels, width: width, height: height)
    }

    /// Where a cover of this width and height goes in the picture, in pixels from its top left.
    static func frame(ofCover coverWidth: Int, by coverHeight: Int) -> (left: Int, top: Int, width: Int, height: Int) {
        let ratio = Double(coverWidth) / Double(coverHeight)
        if (0.92...1.09).contains(ratio) { return (0, top, width, width) }
        let tallest = min(Double(width) / ratio, Double(clear.count))
        let size = (width: max(min(Int((tallest * ratio).rounded()), width), 1), height: max(Int(tallest.rounded()), 1))
        // Around the same middle as a square one, as far as the clock allows.
        let start = max(top + (width - size.height) / 2, clear.lowerBound)
        return ((width - size.width) / 2, start, size.width, size.height)
    }

    /// `pixels` with its rows as columns.
    private static func turned(_ pixels: [UInt32], width: Int, height: Int) -> [UInt32] {
        var result = [UInt32](repeating: 0, count: pixels.count)
        for y in 0..<height {
            for x in 0..<width { result[x * height + y] = pixels[y * width + x] }
        }
        return result
    }

    // MARK: - Around the cover

    /// The cover `pixels`, `rows` high, in a picture of the same width that's `height` high, `top` pixels down.
    ///
    /// Past the cover's first and last rows their colours carry on, more blurred the further they go, until only the
    /// broad colours along that side are left. It starts from the very row it meets, so no line shows where the cover
    /// ends, and takes nothing from further in, so no title or face shows there again.
    static func extended(_ pixels: [UInt32], width: Int, rows: Int, height: Int, top: Int) -> [UInt32] {
        var result = [UInt32](repeating: 0, count: width * height)
        for place in 0..<width * rows { result[top * width + place] = pixels[place] }
        let bottom = height - top - rows
        for isTop in [true, false] {
            /// The average of the `count` rows of the cover nearest this side.
            func outer(_ count: Int) -> [SIMD3<Float>] {
                var sums = [SIMD3<Float>](repeating: .zero, count: width)
                for row in 0..<count {
                    let line = (isTop ? row : rows - 1 - row) * width
                    for x in 0..<width { sums[x] += colour(pixels[line + x]) }
                }
                return sums.map { $0 / Float(count) }
            }
            let near = [outer(1)] + [6, 24, 72].map { blurred(outer(min(4, rows)), radius: $0 * width / 1080) }
            let far = blurred(outer(min(max(width / 17, 1), rows)), radius: width / 9)
            let depth = isTop ? top : bottom
            for past in 0..<depth {
                let distance = Float(past + 1)
                let level = blurLevel(distance * 1080 / Float(width))
                let (less, more) = (near[Int(level)], near[min(Int(level) + 1, near.count - 1)])
                let part = level - Float(Int(level))
                let along = distance / Float(depth)
                let fade = along * along * (3 - 2 * along)
                let line = (isTop ? top - 1 - past : top + rows + past) * width
                for x in 0..<width {
                    let close = less[x] + (more[x] - less[x]) * part
                    result[line + x] = pixel(close + (far[x] - close) * fade)
                }
            }
        }
        return result
    }

    /// Which of the ever more blurred rows to use this far past the cover, in pixels of a picture 1080 wide.
    private static func blurLevel(_ distance: Float) -> Float {
        if distance < 10 { return distance / 10 }
        if distance < 40 { return 1 + (distance - 10) / 30 }
        return min(2 + (distance - 40) / 70, 3)
    }

    private static func colour(_ pixel: UInt32) -> SIMD3<Float> {
        SIMD3(Float(pixel & 0xFF), Float(pixel >> 8 & 0xFF), Float(pixel >> 16 & 0xFF))
    }

    private static func pixel(_ colour: SIMD3<Float>) -> UInt32 {
        let whole = (colour + 0.5).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255))
        return 0xFF00_0000 | UInt32(whole.z) << 16 | UInt32(whole.y) << 8 | UInt32(whole.x)
    }

    /// A row blurred along its length: three passes of a plain average, which come close to a true Gaussian blur. Past
    /// its ends, the end carries on.
    static func blurred(_ row: [SIMD3<Float>], radius: Int) -> [SIMD3<Float>] {
        guard radius > 0, !row.isEmpty else { return row }
        var row = row
        for _ in 0..<3 {
            let source = row
            func value(_ place: Int) -> SIMD3<Float> { source[min(max(place, 0), source.count - 1)] }
            var sum = SIMD3<Float>.zero
            for place in -radius...radius { sum += value(place) }
            for place in source.indices {
                row[place] = sum / Float(2 * radius + 1)
                sum += value(place + radius + 1) - value(place - radius)
            }
        }
        return row
    }

    // MARK: - Bitmaps

    /// The pixels of every picture here, and of a video frame: BGRA in sRGB.
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    static var colourSpace: CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB() }

    /// The middle of `image` as a square of `side` pixels.
    static func square(_ image: CGImage, side: Int) -> CGImage? {
        let short = min(image.width, image.height)
        guard short > 0,
            let middle = image.cropping(
                to: CGRect(
                    x: (image.width - short) / 2, y: (image.height - short) / 2, width: short, height: short)),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: colourSpace,
                bitmapInfo: bitmapInfo)
        else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(middle, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    /// The pixels of `image`, rows from the top.
    static func pixels(of image: CGImage, width: Int, height: Int) -> [UInt32]? {
        var pixels = [UInt32](repeating: 0, count: width * height)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: colourSpace, bitmapInfo: bitmapInfo)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return isDrawn ? pixels : nil
    }

    /// The picture made of `pixels`, rows from the top.
    static func image(of pixels: [UInt32], width: Int, height: Int) -> CGImage? {
        var pixels = pixels
        return pixels.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colourSpace, bitmapInfo: bitmapInfo)?.makeImage()
        }
    }
}
