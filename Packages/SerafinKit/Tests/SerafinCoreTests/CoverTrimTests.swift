import CoreGraphics
import Testing

@testable import SerafinCore

@Suite struct CoverTrimTests {
    @Test func aSquareCoverBetweenPlainBarsIsFound() throws {
        let part = try #require(CoverTrim.square(in: try picture(width: 1280, height: 720, cover: 720)))
        #expect(abs(part.width * 1280 - 713) < 3)
        #expect(abs(part.height * 720 - 713) < 3)
        #expect(abs(part.midX - 0.5) < 0.001 && abs(part.midY - 0.5) < 0.001)
        let trimmed = try #require(CoverTrim.trimmed(try picture(width: 1280, height: 720, cover: 720), id: nil))
        #expect(abs(trimmed.width - trimmed.height) <= 2)
    }

    @Test func blackAboveAndBelowComesOffToo() throws {
        // A 16:9 thumbnail in a 4:3 frame, the cover in the middle of both.
        let part = try #require(CoverTrim.square(in: try picture(width: 480, height: 360, cover: 270)))
        #expect(abs(part.width * 480 - 267) < 12)
        #expect(abs(part.height * 360 - 267) < 12)
    }

    @Test func tallPicturesLoseBarsAboveAndBelow() throws {
        let part = try #require(CoverTrim.square(in: try picture(width: 600, height: 900, cover: 600)))
        #expect(abs(part.height * 900 - 594) < 3)
    }

    @Test func aPictureThatFillsItsFrameIsLeftAlone() throws {
        #expect(CoverTrim.square(in: try picture(width: 1280, height: 720, cover: nil)) == nil)
        #expect(CoverTrim.square(in: try picture(width: 600, height: 900, cover: nil)) == nil)
        // A square one, with or without a plain border, is the shape it should be.
        #expect(CoverTrim.square(in: try picture(width: 600, height: 600, cover: 400)) == nil)
    }

    /// Plain navy with a checked square `cover` pixels wide in the middle, or checks all over without one.
    private func picture(width: Int, height: Int, cover: Int?) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.12, green: 0.18, blue: 0.33, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let area =
            cover.map { CGRect(x: (width - $0) / 2, y: (height - $0) / 2, width: $0, height: $0) }
            ?? CGRect(x: 0, y: 0, width: width, height: height)
        context.clip(to: area)
        let check = 45
        for row in 0...(height / check) {
            for column in 0...(width / check) {
                let isLight = (row + column).isMultiple(of: 2)
                context.setFillColor(red: isLight ? 0.95 : 0.7, green: isLight ? 0.9 : 0.1, blue: 0.2, alpha: 1)
                context.fill(CGRect(x: column * check, y: row * check, width: check, height: check))
            }
        }
        return try #require(context.makeImage())
    }
}
