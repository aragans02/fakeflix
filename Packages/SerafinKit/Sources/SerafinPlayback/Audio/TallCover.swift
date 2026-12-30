import CoreGraphics
import Foundation

/// An album cover as the iPhone's Lock Screen shows it from edge to edge: the square cover, whole, in a taller picture
/// whose colours carry on above and below it, so there's no border around it. It doesn't move.
enum TallCover {
    /// The size of the picture, in pixels: as wide as the Lock Screen's and three to four, the shape iOS asks for.
    static let width = 1080
    static let height = 1440
    /// How far down the picture the cover starts. There's more room under it, where the controls are.
    static let top = (height - width) / 3

    /// The tall picture of `cover`, which is upright. One that isn't square is cropped to its middle.
    static func picture(of cover: CGImage) -> CGImage? {
        guard let square = square(cover, side: width), let pixels = pixels(of: square, width: width, height: width)
        else { return nil }
        return image(of: extended(pixels, width: width, height: height, top: top), width: width, height: height)
    }

    // MARK: - Above and below the cover

    /// The square cover `pixels` in a taller picture, `top` pixels down. Around it the cover's colours carry on, out of
    /// focus from the very edge, so no title shows there a second time.
    static func extended(_ pixels: [UInt32], width: Int, height: Int, top: Int) -> [UInt32] {
        let step = 4
        let (columns, rows) = (width / step, height / step)
        /// The cover's row that a row of the tall picture mirrors.
        func mirrored(_ y: Int) -> Int {
            let line = y - top
            return min(max(line < 0 ? -line - 1 : line >= width ? 2 * width - 1 - line : line, 0), width - 1)
        }
        // Small, blurred, then smoothly enlarged again, a channel at a time.
        var soft: [[Float]] = []
        for channel in 0..<3 {
            let shift = UInt32(channel * 8)
            var values = [Float](repeating: 0, count: columns * rows)
            for y in 0..<rows {
                for x in 0..<columns {
                    var sum: UInt32 = 0
                    for dy in 0..<step {
                        let line = mirrored(y * step + dy) * width
                        for dx in 0..<step { sum += pixels[line + x * step + dx] >> shift & 0xFF }
                    }
                    values[y * columns + x] = Float(sum) / Float(step * step)
                }
            }
            soft.append(blurred(values, width: columns, height: rows, radius: columns / 16))
        }
        // The cover stays sharp to its edge, and gives way to the blur over a few pixels past it.
        let ramp = Float(width) * 0.035
        var result = [UInt32](repeating: 0, count: width * height)
        for y in 0..<height {
            let source = mirrored(y) * width
            let past = Float(y < top ? top - y : max(y - top - width + 1, 0))
            if past == 0 {
                for x in 0..<width { result[y * width + x] = pixels[source + x] }
                continue
            }
            let along = min(past / ramp, 1)
            let amount = along * along * (3 - 2 * along)
            let smallY = min(max((Float(y) + 0.5) / Float(step) - 0.5, 0), Float(rows) - 1.01)
            for x in 0..<width {
                let smallX = min(max((Float(x) + 0.5) / Float(step) - 0.5, 0), Float(columns) - 1.01)
                let at = Int(smallY) * columns + Int(smallX)
                let (across, down) = (smallX - Float(Int(smallX)), smallY - Float(Int(smallY)))
                var pixel: UInt32 = 0xFF00_0000
                for channel in 0..<3 {
                    let values = soft[channel]
                    let upper = values[at] * (1 - across) + values[at + 1] * across
                    let lower = values[at + columns] * (1 - across) + values[at + columns + 1] * across
                    let blur = upper * (1 - down) + lower * down
                    let sharp = Float(pixels[source + x] >> UInt32(channel * 8) & 0xFF)
                    pixel |= UInt32(min(max(sharp + (blur - sharp) * amount + 0.5, 0), 255)) << UInt32(channel * 8)
                }
                result[y * width + x] = pixel
            }
        }
        return result
    }

    /// `values` blurred: three passes of a plain average, which come close to a true Gaussian blur.
    static func blurred(_ values: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        var values = values
        for _ in 0..<3 {
            values = averaged(values, count: height, length: width, stride: 1, lineStride: width, radius: radius)
            values = averaged(values, count: width, length: height, stride: width, lineStride: 1, radius: radius)
        }
        return values
    }

    /// Each value averaged with those up to `radius` either side of it along its line. Past the ends, the end carries on.
    private static func averaged(
        _ values: [Float], count: Int, length: Int, stride: Int, lineStride: Int, radius: Int
    ) -> [Float] {
        var result = values
        let share = 1 / Float(2 * radius + 1)
        for line in 0..<count {
            let start = line * lineStride
            func value(_ place: Int) -> Float { values[start + min(max(place, 0), length - 1) * stride] }
            var sum: Float = 0
            for place in -radius...radius { sum += value(place) }
            for place in 0..<length {
                result[start + place * stride] = sum * share
                sum += value(place + radius + 1) - value(place - radius)
            }
        }
        return result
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
