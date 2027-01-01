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

    @Test func nearlySquareCoverFillsTheWidth() {
        #expect(TallCover.frame(ofCover: 1000, by: 1020) == (0, TallCover.top, 1080, 1080))
    }

    @Test func bookCoverKeepsItsShapeBetweenTheClockAndTheControls() throws {
        let frame = TallCover.frame(ofCover: 400, by: 600)
        #expect(abs(Double(frame.width) / Double(frame.height) - 2.0 / 3) < 0.002)
        #expect(frame.top >= TallCover.clear.lowerBound && frame.top + frame.height <= TallCover.clear.upperBound)
        #expect(abs(frame.left * 2 + frame.width - TallCover.width) <= 1)

        let book = try #require(try stripes(side: 600).cropping(to: CGRect(x: 0, y: 0, width: 400, height: 600)))
        let tall = try #require(TallCover.picture(of: book))
        #expect(tall.width == TallCover.width && tall.height == TallCover.height)
        let pixels = try #require(TallCover.pixels(of: tall, width: tall.width, height: tall.height))
        let original = try #require(TallCover.pixels(of: book, width: frame.width, height: frame.height))
        for y in [0, frame.height / 2, frame.height - 1] {
            let start = (frame.top + y) * tall.width + frame.left
            #expect(Array(pixels[start..<start + frame.width]) == Array(original[y * frame.width..<(y + 1) * frame.width]))
        }
        #expect(pixels.allSatisfy { $0 >> 24 == 0xFF && $0 & 0xFF_FFFF != 0 })
    }

    @Test func wideCoverIsWhole() {
        let frame = TallCover.frame(ofCover: 1600, by: 900)
        #expect(frame.left == 0 && frame.width == TallCover.width && abs(frame.height - 608) <= 1)
    }

    @Test func plainCoverHasNoVisibleEdge() {
        let plain = [UInt32](repeating: 0xFF12_3456, count: 120 * 120)
        #expect(TallCover.extended(plain, width: 120, rows: 120, height: 160, top: 13).allSatisfy { $0 == 0xFF12_3456 })
    }

    @Test func whatIsInsideTheCoverIsNotRepeatedOutside() {
        // White in the middle, dark all round: none of the white may show above or below.
        var cover = [UInt32](repeating: 0xFF10_1010, count: 120 * 120)
        for y in 30..<90 {
            for x in 30..<90 { cover[y * 120 + x] = 0xFFFF_FFFF }
        }
        let tall = TallCover.extended(cover, width: 120, rows: 120, height: 160, top: 13)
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
