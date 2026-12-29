import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Makes a still album cover move: what stands out on it, such as a person, comes gently towards the viewer and back
/// while what's behind follows more slowly. Everything is made on the device from the cover itself.
///
/// The player draws the layers live; the Lock Screen gets the same movement as a short looping video.
public enum CoverMotion {
    /// How long one loop lasts, in seconds. It ends as it began.
    public static let period: Double = 10

    /// Where the setting that turns moving covers on is kept.
    public static let settingKey = "uk.aragan.fakeflix.audio.animatedCovers"

    /// Whether moving covers are on, which they are until turned off.
    public static var isOn: Bool { UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true }

    /// Where everything is at one moment of the loop. Offsets are fractions of the cover's width.
    public struct Pose: Equatable, Sendable {
        /// The size of the whole cover, which never uncovers its edges.
        public let scale: Double
        /// How far the whole cover is to the right.
        public let offset: Double
        /// The size of the subject on the cover, on top of the cover's own.
        public let subjectScale: Double
        /// How far the subject is to the right on the cover.
        public let subjectOffset: Double

        /// The cover as it is when still.
        public static let rest = Pose(at: 0)

        /// The pose `seconds` into the loop, which repeats every ``CoverMotion/period``.
        public init(at seconds: Double) {
            let angle = 2 * Double.pi * seconds / CoverMotion.period
            let closeness = (1 - cos(angle)) / 2
            let sway = sin(angle) * closeness
            scale = 1 + 0.05 * closeness
            // Never more than half of what the size adds, which is what's spare on each side.
            offset = 0.4 * (scale - 1) * sway
            subjectScale = 1 + 0.05 * closeness
            subjectOffset = 0.008 * sway
        }
    }

    /// A square cover taken apart.
    public struct Layers: Sendable {
        /// The cover, with its background carried on a little way under the subject's edge.
        public let background: CGImage
        /// The subject alone, as large as the cover, or nil when nothing stands out.
        public let subject: CGImage?
        /// The point the subject grows from, in fractions of the cover from its top left.
        public let anchor: CGPoint
    }

    /// Takes `cover` apart. A cover without a clear subject still moves, as a whole.
    ///
    /// - Parameter cover: The cover, upright. One that isn't square is cropped to its middle.
    static func layers(of cover: CGImage) -> Layers? {
        guard let cover = squared(cover) else { return nil }
        let whole = Layers(background: cover, subject: nil, anchor: CGPoint(x: 0.5, y: 0.5))
        guard let mask = subjectMask(of: cover) else { return whole }
        return layers(of: cover, mask: mask) ?? whole
    }

    /// The middle of `image` as a square, drawn into plain sRGB.
    static func squared(_ image: CGImage) -> CGImage? {
        let side = min(image.width, image.height)
        guard side > 0, let context = context(width: side, height: side) else { return nil }
        context.interpolationQuality = .high
        context.draw(
            image,
            in: CGRect(
                x: (side - image.width) / 2, y: (side - image.height) / 2, width: image.width, height: image.height))
        return context.makeImage()
    }

    // MARK: - Taking the cover apart

    /// How much of each pixel belongs to the subject, a byte each, rows from the top.
    struct Mask {
        let side: Int
        var bytes: [UInt8]

        /// The part of the cover the subject takes up, from 0 to 1.
        var coverage: Double { Double(bytes.count { $0 > 127 }) / Double(max(bytes.count, 1)) }

        /// The smallest box around the subject, in fractions from the top left, or nil when there's none.
        var bounds: CGRect? {
            var (left, top, right, bottom) = (side, side, -1, -1)
            for y in 0..<side {
                for x in 0..<side where bytes[y * side + x] > 127 {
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

    /// Finds the people and things that stand out on `cover`. Nil when there are none or they can't be looked for.
    private static func subjectMask(of cover: CGImage) -> Mask? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cover)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first,
            !found.allInstances.isEmpty,
            let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler)
        else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let side = cover.width
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float,
            CVPixelBufferGetWidth(buffer) == side, CVPixelBufferGetHeight(buffer) == side,
            let base = CVPixelBufferGetBaseAddress(buffer)
        else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var bytes = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            let row = (base + y * rowBytes).assumingMemoryBound(to: Float32.self)
            for x in 0..<side { bytes[y * side + x] = UInt8(min(max(row[x], 0), 1) * 255) }
        }
        return Mask(side: side, bytes: bytes)
    }

    /// The layers of the square `cover` whose subject is `mask`, or nil when the subject is too small to notice or
    /// nearly the whole cover.
    static func layers(of cover: CGImage, mask: Mask) -> Layers? {
        guard cover.width == mask.side, (0.03...0.8).contains(mask.coverage), let bounds = mask.bounds else {
            return nil
        }
        // A subject that runs off the cover's bottom stays joined to it there; any other grows from its middle.
        let runsOffBottom = bounds.maxY > 0.97
        let anchor = CGPoint(x: bounds.midX, y: runsOffBottom ? 1 : bounds.midY)
        var mask = mask
        if bounds.minY < 0.03 { fade(&mask, fromTop: true) }
        if runsOffBottom { fade(&mask, fromTop: false) }

        let frame = CGRect(x: 0, y: 0, width: mask.side, height: mask.side)
        guard let shape = grey(mask.bytes, side: mask.side),
            let cut = context(width: mask.side, height: mask.side),
            let behind = context(width: mask.side, height: mask.side)
        else { return nil }
        cut.clip(to: frame, mask: shape)
        cut.draw(cover, in: frame)

        behind.draw(cover, in: frame)
        if let (fill, hole) = filling(of: cover, mask: mask) {
            behind.interpolationQuality = .high
            behind.clip(to: frame, mask: hole)
            behind.draw(fill, in: frame)
        }
        guard let subject = cut.makeImage(), let background = behind.makeImage() else { return nil }
        return Layers(background: background, subject: subject, anchor: anchor)
    }

    /// Lets the subject go softly at an edge it runs off, where the Lock Screen's taller picture carries on.
    private static func fade(_ mask: inout Mask, fromTop: Bool) {
        let depth = max(mask.side / 16, 1)
        for line in 0..<depth {
            let y = fromTop ? line : mask.side - 1 - line
            for x in 0..<mask.side {
                mask.bytes[y * mask.side + x] = UInt8(Int(mask.bytes[y * mask.side + x]) * line / depth)
            }
        }
    }

    /// The side of the small picture the background under the subject is made up in.
    static let fillSide = 96

    /// What to paint where the subject was, and where to: the colours around it carried inwards. Only the rim ever
    /// shows, by a few pixels, as the subject moves.
    private static func filling(of cover: CGImage, mask: Mask) -> (fill: CGImage, hole: CGImage)? {
        let side = fillSide
        var hole = [Bool](repeating: false, count: side * side)
        var strength = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let rows = (y * mask.side / side)..<max((y + 1) * mask.side / side, y * mask.side / side + 1)
                let columns = (x * mask.side / side)..<max((x + 1) * mask.side / side, x * mask.side / side + 1)
                var most: UInt8 = 0
                for row in rows {
                    for column in columns { most = max(most, mask.bytes[row * mask.side + column]) }
                }
                strength[y * side + x] = most
            }
        }
        // One step wider than the subject, so none of its edge is taken for background.
        var wide = strength
        for y in 0..<side {
            for x in 0..<side {
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    guard (0..<side).contains(x + dx), (0..<side).contains(y + dy) else { continue }
                    wide[y * side + x] = max(wide[y * side + x], strength[(y + dy) * side + x + dx])
                }
                hole[y * side + x] = wide[y * side + x] > 12
            }
        }
        guard let small = context(width: side, height: side) else { return nil }
        small.interpolationQuality = .high
        small.draw(cover, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = small.data else { return nil }
        let rowBytes = small.bytesPerRow
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var colours = [SIMD4<Float>](repeating: .zero, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let at = y * rowBytes + x * 4
                colours[y * side + x] = SIMD4(
                    Float(pixels[at]), Float(pixels[at + 1]), Float(pixels[at + 2]), Float(pixels[at + 3]))
            }
        }
        carryInwards(&colours, into: hole, side: side)
        for y in 0..<side {
            for x in 0..<side {
                let at = y * rowBytes + x * 4
                let colour = colours[y * side + x]
                for channel in 0..<4 { pixels[at + channel] = UInt8(min(max(colour[channel], 0), 255)) }
            }
        }
        guard let fill = small.makeImage(), let edges = grey(wide, side: side) else { return nil }
        return (fill, edges)
    }

    /// Fills `hole` from its rim inwards with the average of what's next to it, a ring at a time.
    static func carryInwards(_ colours: inout [SIMD4<Float>], into hole: [Bool], side: Int) {
        var isKnown = hole.map { !$0 }
        guard isKnown.contains(true) else { return }
        while true {
            var ring: [(Int, SIMD4<Float>)] = []
            for y in 0..<side {
                for x in 0..<side where !isKnown[y * side + x] {
                    var sum = SIMD4<Float>.zero
                    var count: Float = 0
                    for ny in max(y - 1, 0)...min(y + 1, side - 1) {
                        for nx in max(x - 1, 0)...min(x + 1, side - 1) where isKnown[ny * side + nx] {
                            sum += colours[ny * side + nx]
                            count += 1
                        }
                    }
                    if count > 0 { ring.append((y * side + x, sum / count)) }
                }
            }
            if ring.isEmpty { return }
            for (place, colour) in ring {
                colours[place] = colour
                isKnown[place] = true
            }
        }
    }

    // MARK: - The Lock Screen's picture

    /// The shape of a moving picture: a square, or the taller one the iPhone's Lock Screen fills its width with.
    public enum Shape: String, Sendable {
        case square, tall

        /// The size of the picture, in pixels.
        var size: CGSize {
            switch self {
            case .square: CGSize(width: 1080, height: 1080)
            case .tall: CGSize(width: 1080, height: 1440)
            }
        }

        /// Where the square cover sits in the picture, from its bottom left. In the tall one there's more room under
        /// the cover than above.
        var coverFrame: CGRect {
            CGRect(x: 0, y: (size.height - size.width) * 2 / 3, width: size.width, height: size.width)
        }
    }

    /// The whole of a moving picture behind its subject. Above and below the cover, a tall one carries on as the
    /// cover's reflection, more blurred the further it goes.
    static func canvas(_ layers: Layers, shape: Shape) -> CGImage? {
        let size = shape.size
        let frame = shape.coverFrame
        let all = CGRect(origin: .zero, size: size)
        guard let context = context(width: Int(size.width), height: Int(size.height)) else { return nil }
        context.interpolationQuality = .high
        context.draw(layers.background, in: frame)
        guard shape == .tall else { return context.makeImage() }
        for edge in [frame.minY, frame.maxY] {
            context.saveGState()
            context.clip(
                to: edge == frame.minY
                    ? CGRect(x: 0, y: 0, width: size.width, height: edge)
                    : CGRect(x: 0, y: edge, width: size.width, height: size.height - edge))
            context.translateBy(x: 0, y: 2 * edge)
            context.scaleBy(x: 1, y: -1)
            context.draw(layers.background, in: frame)
            context.restoreGState()
        }
        guard let sharp = context.makeImage(), let blurred = softened(sharp), let fade = extensionFade(shape) else {
            return nil
        }
        context.clip(to: all, mask: fade)
        context.draw(blurred, in: all)
        return context.makeImage()
    }

    /// `image` very blurred, by drawing it small and then larger again in steps.
    private static func softened(_ image: CGImage) -> CGImage? {
        var image = image
        for divisor in [4, 16, 40, 16, 4] {
            let (width, height) = (1080 / divisor, image.height * 1080 / image.width / divisor)
            guard let context = context(width: width, height: height) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let next = context.makeImage() else { return nil }
            image = next
        }
        return image
    }

    /// How blurred each line of a tall picture is: not at all on the cover, fully a little way past its edges.
    private static func extensionFade(_ shape: Shape) -> CGImage? {
        let (width, height) = (Int(shape.size.width), Int(shape.size.height))
        let frame = shape.coverFrame
        let (top, bottom) = (height - Int(frame.maxY), height - Int(frame.minY))
        var bytes = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let past = y < top ? Double(top - y) / Double(top) : Double(y - bottom) / Double(height - bottom)
            guard past > 0 else { continue }
            let amount = min(past / 0.5, 1)
            let value = UInt8(amount * amount * (3 - 2 * amount) * 255)
            for x in 0..<width { bytes[y * width + x] = value }
        }
        return grey(bytes, width: width, height: height)
    }

    /// Draws one moment of a moving picture into `context`, which is as large as `shape`.
    static func draw(_ pose: Pose, canvas: CGImage, layers: Layers, shape: Shape, in context: CGContext) {
        let size = shape.size
        let frame = shape.coverFrame
        context.saveGState()
        context.translateBy(x: size.width * (0.5 + pose.offset), y: size.height / 2)
        context.scaleBy(x: pose.scale, y: pose.scale)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        context.draw(canvas, in: CGRect(origin: .zero, size: size))
        if let subject = layers.subject {
            let anchor = CGPoint(
                x: frame.minX + frame.width * layers.anchor.x, y: frame.maxY - frame.height * layers.anchor.y)
            context.translateBy(x: anchor.x + frame.width * pose.subjectOffset, y: anchor.y)
            context.scaleBy(x: pose.subjectScale, y: pose.subjectScale)
            context.translateBy(x: -anchor.x, y: -anchor.y)
            context.draw(subject, in: frame)
        }
        context.restoreGState()
    }

    // MARK: - Bitmaps

    /// The pixels of a video frame and of every picture here: BGRA in sRGB.
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    static var colourSpace: CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB() }

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colourSpace,
            bitmapInfo: bitmapInfo)
    }

    private static func grey(_ bytes: [UInt8], side: Int) -> CGImage? { grey(bytes, width: side, height: side) }

    /// A grey picture that a context can be clipped to: white lets everything through.
    private static func grey(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        guard bytes.count == width * height, let provider = CGDataProvider(data: Data(bytes) as CFData) else {
            return nil
        }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
