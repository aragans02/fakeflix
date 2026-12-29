import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Makes a still album cover move: it comes gently towards the viewer and back, and what stands out on it, such as a
/// person, comes a little closer than the rest. Everything is made on the device from the cover itself.
///
/// The cover is bent rather than cut up. The part around the subject swells smoothly, so nothing is ever missing behind
/// it, no title is split, and the cover at rest is exactly the original.
public enum CoverMotion {
    /// How long one loop lasts, in seconds. It ends as it began.
    public static let period: Double = 10

    /// Where the setting that turns moving covers on is kept.
    public static let settingKey = "uk.aragan.fakeflix.audio.animatedCovers"

    /// Whether moving covers are on, which they are until turned off.
    public static var isOn: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    /// Where everything is at one moment of the loop.
    struct Pose: Equatable {
        /// The size of the whole cover, which never uncovers its edges.
        let scale: Double
        /// How far the whole cover is to the right, as a fraction of its width.
        let offset: Double
        /// How far the subject has come forward, from 0 to 1.
        let closeness: Double

        /// The pose `seconds` into the loop, which repeats every ``CoverMotion/period``.
        init(at seconds: Double) {
            let angle = 2 * Double.pi * seconds / CoverMotion.period
            closeness = (1 - cos(angle)) / 2
            scale = 1 + 0.05 * closeness
            // Never more than half of what the size adds, which is what's spare on each side.
            offset = 0.4 * (scale - 1) * sin(angle)
        }
    }

    /// The shape of a moving picture: a square, or the taller one the iPhone's Lock Screen fills its width with.
    public enum Shape: String, Sendable {
        case square, tall

        /// The size of the picture, in pixels.
        public var size: CGSize {
            switch self {
            case .square: CGSize(width: 1080, height: 1080)
            case .tall: CGSize(width: 1080, height: 1440)
            }
        }

        /// How far down the picture the square cover starts, in pixels. A tall one has more room under the cover than
        /// above.
        public var coverTop: CGFloat { (size.height - size.width) / 3 }
    }

    // MARK: - The subject

    /// How much of each pixel belongs to the subject, from 0 to 1, rows from the top.
    struct Mask {
        let side: Int
        var values: [Float]

        /// The part of the cover the subject takes up, from 0 to 1.
        var coverage: Double { Double(values.count { $0 > 0.5 }) / Double(max(values.count, 1)) }

        /// The smallest box around the subject, in fractions from the top left, or nil when there's none.
        var bounds: CGRect? {
            var (left, top, right, bottom) = (side, side, -1, -1)
            for y in 0..<side {
                for x in 0..<side where values[y * side + x] > 0.5 {
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = max(bottom, y)
                }
            }
            guard right >= left else { return nil }
            let unit = 1 / CGFloat(side)
            return CGRect(
                x: CGFloat(left) * unit, y: CGFloat(top) * unit, width: CGFloat(right - left + 1) * unit,
                height: CGFloat(bottom - top + 1) * unit)
        }
    }

    /// The side of the small square the subject is looked at in.
    static let maskSide = 180

    /// Finds the people and things that stand out on `cover`. Nil when there are none.
    ///
    /// - Throws: Vision's error when it couldn't look, as it may not in the background.
    static func subject(of cover: CGImage) throws -> Mask? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cover)
        try handler.perform([request])
        guard let found = request.results?.first, !found.allInstances.isEmpty else { return nil }
        let buffer = try found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let (width, height) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float, width > 0, height > 0,
            let base = CVPixelBufferGetBaseAddress(buffer)
        else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var values = [Float](repeating: 0, count: maskSide * maskSide)
        for y in 0..<maskSide {
            let row = (base + (y * height / maskSide) * rowBytes).assumingMemoryBound(to: Float32.self)
            for x in 0..<maskSide { values[y * maskSide + x] = min(max(row[x * width / maskSide], 0), 1) }
        }
        return Mask(side: maskSide, values: values)
    }

    // MARK: - The picture

    /// A cover ready to be drawn at any moment of its loop, in the shape it's shown in.
    struct Picture {
        let width: Int
        let height: Int
        /// The picture at rest, BGRA, rows from the top.
        private let pixels: [UInt32]
        /// How far from the subject's middle each part of the picture is drawn from when the subject is closest, in
        /// pixels, at a quarter of the picture's size. Empty when nothing stands out.
        private let bendX: [Float]
        private let bendY: [Float]

        /// How many pixels across each value of the bend covers.
        static let step = 4
        /// How much larger the subject gets on top of the whole cover.
        static let swell: Float = 0.06

        /// Whether something on the cover comes forward on its own.
        var hasSubject: Bool { !bendX.isEmpty }

        /// - Parameter cover: The cover, upright. One that isn't square is cropped to its middle.
        init?(cover: CGImage, shape: Shape) throws {
            try self.init(cover: cover, shape: shape, mask: CoverMotion.subject(of:))
        }

        /// As above, with the subject found by `mask`, which gets the cover as a square.
        init?(cover: CGImage, shape: Shape, mask find: (CGImage) throws -> Mask?) rethrows {
            width = Int(shape.size.width)
            height = Int(shape.size.height)
            let top = Int(shape.coverTop)
            guard let square = CoverMotion.square(cover, side: width),
                var pixels = CoverMotion.pixels(of: square, width: width, height: width)
            else { return nil }
            if height > width { pixels = CoverMotion.extended(pixels, width: width, height: height, top: top) }
            self.pixels = pixels
            if let mask = try find(square), (0.03...0.85).contains(mask.coverage), let bounds = mask.bounds {
                (bendX, bendY) = Self.bend(mask, bounds, width: width, height: height, top: top)
            } else {
                (bendX, bendY) = ([], [])
            }
        }

        /// Where each part of the picture is drawn from as the subject swells: most in the middle of it, and less and
        /// less towards what's around it.
        private static func bend(
            _ mask: Mask, _ bounds: CGRect, width: Int, height: Int, top: Int
        ) -> ([Float], [Float]) {
            let (columns, rows) = (width / step, height / step)
            var near = [Float](repeating: 0, count: columns * rows)
            for y in 0..<rows {
                // Above and below the cover, whatever is at its edge carries on.
                let line = min(max((y * step - top) * mask.side / width, 0), mask.side - 1)
                for x in 0..<columns {
                    near[y * columns + x] = mask.values[line * mask.side + x * step * mask.side / width]
                }
            }
            near = CoverMotion.blurred(near, width: columns, height: rows, radius: columns / 14)
            // A subject that runs off the cover's bottom keeps still there; any other swells from its middle.
            let anchorX = Float(bounds.midX) * Float(width)
            let anchorY = Float(top) + Float(bounds.maxY > 0.97 ? 1 : bounds.midY) * Float(width)
            var (bendX, bendY) = (near, near)
            for y in 0..<rows {
                for x in 0..<columns {
                    let amount = swell * near[y * columns + x]
                    bendX[y * columns + x] = amount * (Float(x * step) - anchorX)
                    bendY[y * columns + x] = amount * (Float(y * step) - anchorY)
                }
            }
            return (bendX, bendY)
        }

        /// Draws one moment of the loop as BGRA into `base`, which has room for the whole picture.
        ///
        /// The processor does this, a pixel at a time, since iOS stops an app in the background from using the GPU.
        func draw(_ pose: Pose, into base: UnsafeMutableRawPointer, bytesPerRow: Int) {
            let (width, height, step) = (width, height, Self.step)
            let columns = width / step
            let shrink = Float(1 / pose.scale)
            let closeness = Float(pose.closeness)
            let (middleX, middleY) = (Float(width) / 2, Float(height) / 2)
            let shift = Float(pose.offset) * Float(width)
            let (lastX, lastY) = (Float(width) - 1.01, Float(height) - 1.01)
            let bends = hasSubject
            pixels.withUnsafeBufferPointer { source in
                bendX.withUnsafeBufferPointer { bendX in
                    bendY.withUnsafeBufferPointer { bendY in
                        for row in 0..<height {
                            let line = (base + row * bytesPerRow).assumingMemoryBound(to: UInt32.self)
                            let unbentY = middleY + (Float(row) - middleY) * shrink
                            let gridY = min(max(unbentY / Float(step), 0), Float(height / step) - 1.01)
                            let gridRow = Int(gridY)
                            let gridDown = gridY - Float(gridRow)
                            for column in 0..<width {
                                var x = middleX + (Float(column) - middleX - shift) * shrink
                                var y = unbentY
                                if bends {
                                    let gridX = min(max(x / Float(step), 0), Float(columns) - 1.01)
                                    let gridColumn = Int(gridX)
                                    let across = gridX - Float(gridColumn)
                                    let at = gridRow &* columns &+ gridColumn
                                    let (a, b) = ((1 - across) * (1 - gridDown), across * (1 - gridDown))
                                    let (c, d) = ((1 - across) * gridDown, across * gridDown)
                                    let below = at &+ columns
                                    x -= closeness
                                        * (bendX[at] * a + bendX[at &+ 1] * b + bendX[below] * c + bendX[below &+ 1] * d)
                                    y -= closeness
                                        * (bendY[at] * a + bendY[at &+ 1] * b + bendY[below] * c + bendY[below &+ 1] * d)
                                }
                                x = min(max(x, 0), lastX)
                                y = min(max(y, 0), lastY)
                                let (left, above) = (Int(x), Int(y))
                                let right = UInt32((x - Float(left)) * 256)
                                let down = UInt32((y - Float(above)) * 256)
                                let place = above &* width &+ left
                                line[column] = Self.mix(
                                    source[place], source[place &+ 1], source[place &+ width],
                                    source[place &+ width &+ 1], right: right, down: down)
                            }
                        }
                    }
                }
            }
        }

        /// Four neighbouring pixels mixed by how far to the right and down the wanted point is, out of 256.
        @inline(__always) static func mix(
            _ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32, right: UInt32, down: UInt32
        ) -> UInt32 {
            let ofD = (right &* down) >> 8
            let ofB = right &- ofD
            let ofC = down &- ofD
            let ofA = 256 &- ofB &- ofC &- ofD
            // Two channels at a time, each with a spare byte above it.
            let even: UInt32 = 0x00FF_00FF
            let first =
                ((a & even) &* ofA &+ (b & even) &* ofB &+ (c & even) &* ofC &+ (d & even) &* ofD) >> 8 & even
            let second =
                ((a >> 8 & even) &* ofA &+ (b >> 8 & even) &* ofB &+ (c >> 8 & even) &* ofC
                    &+ (d >> 8 & even) &* ofD) & ~even
            return first | second
        }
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

    /// The pixels of a video frame and of every picture here: BGRA in sRGB.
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
}
