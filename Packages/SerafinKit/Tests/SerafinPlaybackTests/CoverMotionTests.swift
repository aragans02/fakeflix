import AVFoundation
import CoreGraphics
import Foundation
import Testing

@testable import SerafinPlayback

@Suite struct CoverMotionTests {
    @Test func loopEndsWhereItBegan() {
        for seconds in [0, CoverMotion.period] {
            let pose = CoverMotion.Pose(at: seconds)
            #expect(abs(pose.scale - 1) < 1e-9)
            #expect(abs(pose.offset) < 1e-9)
            #expect(abs(pose.closeness) < 1e-9)
        }
    }

    @Test func coverNeverUncoversItsEdges() {
        for step in 0..<200 {
            let pose = CoverMotion.Pose(at: Double(step) / 200 * CoverMotion.period)
            #expect(abs(pose.offset) <= (pose.scale - 1) / 2 + 1e-9)
        }
    }

    @Test func mixingKeepsAColourAndMeetsHalfway() {
        typealias Picture = CoverMotion.Picture
        let colour: UInt32 = 0xFF12_80FE
        #expect(Picture.mix(colour, colour, colour, colour, right: 77, down: 201) == colour)
        #expect(Picture.mix(0xFF00_0000, 0xFFFF_FFFF, 0, 0, right: 0, down: 0) == 0xFF00_0000)
        #expect(Picture.mix(0xFF00_0000, 0xFF80_8080, 0, 0, right: 128, down: 0) == 0xFF40_4040)
    }

    @Test func blurKeepsAPlainPicturePlain() {
        let plain = CoverMotion.blurred([Float](repeating: 7, count: 30 * 20), width: 30, height: 20, radius: 4)
        #expect(plain.allSatisfy { abs($0 - 7) < 0.001 })
    }

    @Test func coverIsUntouchedInATallPicture() {
        let (width, height, top) = (120, 160, 13)
        let cover = (0..<width * width).map { 0xFF00_0000 | UInt32($0 % 251) << 8 | UInt32($0 / width) }
        let tall = CoverMotion.extended(cover, width: width, height: height, top: top)
        #expect(tall.count == width * height)
        #expect(Array(tall[top * width..<(top + width) * width]) == cover)
    }

    @Test func restIsTheOriginalAndTheSubjectMoves() throws {
        let cover = try stripes(side: 1080)
        let picture = try #require(CoverMotion.Picture(cover: cover, shape: .square) { _ in mask(rows: 50..<130) })
        #expect(picture.hasSubject)
        let original = try #require(CoverMotion.pixels(of: cover, width: 1080, height: 1080))
        #expect(frame(picture, at: 0) == original)
        #expect(frame(picture, at: CoverMotion.period / 2) != original)
    }

    @Test func tinySubjectIsLeftAlone() throws {
        let cover = try stripes(side: 1080)
        let picture = try #require(CoverMotion.Picture(cover: cover, shape: .square) { _ in mask(rows: 90..<93) })
        #expect(!picture.hasSubject)
    }

    @Test func fileNamesHaveNoSlashes() {
        #expect(CoverLoops.fileName("ab12/Primary/ff", .tall) == "ab12-Primary-ff-tall-3")
    }

    @Test func videoIsTallAndIsMadeOnce() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        // One frame a second, since a test build draws them slowly.
        let store = CoverLoops(folder: folder, framesPerSecond: 1, needsSubject: false)
        let cover = try stripes(side: 400)
        // Nothing is made in Low Power Mode or when the machine is hot.
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled, ProcessInfo.processInfo.thermalState.rawValue < 2 else {
            return
        }
        let loop = try #require(await store.loop(of: cover, id: "a/b", shape: .tall))
        let asset = AVURLAsset(url: loop.video)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1080, height: 1440))
        #expect(FileManager.default.fileExists(atPath: loop.still.path))
        #expect(await store.loop(of: cover, id: "a/b", shape: .tall) == loop)
    }

    private func frame(_ picture: CoverMotion.Picture, at seconds: Double) -> [UInt32] {
        var pixels = [UInt32](repeating: 0, count: picture.width * picture.height)
        pixels.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            picture.draw(CoverMotion.Pose(at: seconds), into: base, bytesPerRow: picture.width * 4)
        }
        return pixels
    }

    private func mask(rows: Range<Int>) -> CoverMotion.Mask {
        let side = CoverMotion.maskSide
        var values = [Float](repeating: 0, count: side * side)
        for y in rows {
            for x in 50..<130 { values[y * side + x] = 1 }
        }
        return CoverMotion.Mask(side: side, values: values)
    }

    private func stripes(side: Int) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CoverMotion.colourSpace, bitmapInfo: CoverMotion.bitmapInfo))
        for stripe in 0..<8 {
            let shade = CGFloat(stripe) / 8
            context.setFillColor(CGColor(red: shade, green: 0.4, blue: 1 - shade, alpha: 1))
            context.fill(CGRect(x: stripe * side / 8, y: 0, width: side / 8, height: side))
        }
        return try #require(context.makeImage())
    }
}
