import AVFoundation
import CoreGraphics
import Foundation
import Testing

@testable import SerafinPlayback

@Suite struct TallCoverTests {
    @Test func coverIsWholeInTheTallPicture() throws {
        let cover = try stripes(side: TallCover.width)
        let tall = try #require(TallCover.picture(of: cover))
        #expect(tall.width * 4 == tall.height * 3)
        let (width, top) = (TallCover.width, TallCover.top)
        let original = try #require(TallCover.pixels(of: cover, width: width, height: width))
        let pixels = try #require(TallCover.pixels(of: tall, width: width, height: TallCover.height))
        #expect(Array(pixels[top * width..<(top + width) * width]) == original)
        // Nothing is left empty above or below it.
        #expect(pixels.allSatisfy { $0 >> 24 == 0xFF && $0 & 0xFF_FFFF != 0 })
    }

    @Test func coverOfAnotherShapeIsCropped() throws {
        let wide = try #require(try stripes(side: 400).cropping(to: CGRect(x: 0, y: 100, width: 400, height: 200)))
        let tall = try #require(TallCover.picture(of: wide))
        #expect(tall.width == TallCover.width && tall.height == TallCover.height)
    }

    @Test func plainCoverHasNoVisibleEdge() {
        let plain = [UInt32](repeating: 0xFF12_3456, count: 120 * 120)
        #expect(TallCover.extended(plain, width: 120, height: 160, top: 13).allSatisfy { $0 == 0xFF12_3456 })
    }

    @Test func whatIsInsideTheCoverIsNotRepeatedOutside() {
        // White in the middle, dark all round: none of the white may show above or below.
        var cover = [UInt32](repeating: 0xFF10_1010, count: 120 * 120)
        for y in 30..<90 {
            for x in 30..<90 { cover[y * 120 + x] = 0xFFFF_FFFF }
        }
        let tall = TallCover.extended(cover, width: 120, height: 160, top: 13)
        #expect((tall[..<(13 * 120)] + tall[(133 * 120)...]).allSatisfy { $0 == 0xFF10_1010 })
    }

    @Test func fileNamesHaveNoSlashes() {
        #expect(TallCovers.fileName("ab12/Primary/ff") == "ab12-Primary-ff")
    }

    @Test func videoIsTallStillAndMadeOnce() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TallCovers(folder: folder)
        let picture = try #require(TallCover.picture(of: try stripes(side: 400)))
        let video = try #require(await store.video(of: picture, id: "a/b"))
        let asset = AVURLAsset(url: video)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: TallCover.width, height: TallCover.height))
        #expect(abs(try await asset.load(.duration).seconds - 10) < 0.2)
        let made = try FileManager.default.attributesOfItem(atPath: video.path)[.creationDate] as? Date
        #expect(await store.video(of: picture, id: "a/b") == video)
        #expect(try FileManager.default.attributesOfItem(atPath: video.path)[.creationDate] as? Date == made)
    }

    private func stripes(side: Int) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: TallCover.colourSpace, bitmapInfo: TallCover.bitmapInfo))
        for stripe in 0..<8 {
            let shade = CGFloat(stripe) / 8
            context.setFillColor(CGColor(red: shade, green: 0.4, blue: 1 - shade, alpha: 1))
            context.fill(CGRect(x: stripe * side / 8, y: 0, width: side / 8, height: side))
        }
        return try #require(context.makeImage())
    }
}
