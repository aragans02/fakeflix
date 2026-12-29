import AVFoundation
import CoreGraphics
import Foundation
import Testing

@testable import SerafinPlayback

@Suite struct CoverMotionTests {
    @Test func loopEndsWhereItBegan() {
        #expect(CoverMotion.Pose.rest.scale == 1)
        #expect(CoverMotion.Pose.rest.subjectScale == 1)
        let end = CoverMotion.Pose(at: CoverMotion.period)
        #expect(abs(end.scale - 1) < 1e-9)
        #expect(abs(end.offset) < 1e-9)
        #expect(abs(end.subjectOffset) < 1e-9)
    }

    @Test func coverNeverUncoversItsEdges() {
        for step in 0..<200 {
            let pose = CoverMotion.Pose(at: Double(step) / 200 * CoverMotion.period)
            #expect(abs(pose.offset) <= (pose.scale - 1) / 2 + 1e-9)
            #expect(pose.subjectScale >= 1)
        }
    }

    @Test func holeTakesTheColourAroundIt() {
        let side = 12
        var colours = [SIMD4<Float>](repeating: SIMD4(10, 20, 30, 255), count: side * side)
        var hole = [Bool](repeating: false, count: side * side)
        for y in 3..<9 {
            for x in 3..<9 {
                hole[y * side + x] = true
                colours[y * side + x] = SIMD4(250, 250, 250, 255)
            }
        }
        CoverMotion.carryInwards(&colours, into: hole, side: side)
        #expect(colours.allSatisfy { abs($0.x - 10) < 0.01 && abs($0.z - 30) < 0.01 })
    }

    @Test func subjectOffTheBottomStaysJoinedThere() throws {
        let cover = try picture(side: 200)
        let layers = try #require(CoverMotion.layers(of: cover, mask: mask(side: 200, rows: 60..<200)))
        #expect(layers.subject != nil)
        #expect(layers.anchor.y == 1)
        let middle = try #require(CoverMotion.layers(of: cover, mask: mask(side: 200, rows: 60..<140)))
        #expect(abs(middle.anchor.y - 0.5) < 0.01)
    }

    @Test func tinySubjectIsLeftOut() throws {
        #expect(CoverMotion.layers(of: try picture(side: 200), mask: mask(side: 200, rows: 100..<104)) == nil)
    }

    @Test func fileNamesHaveNoSlashes() {
        #expect(CoverLoops.fileName("ab12/Primary/ff", .tall) == "ab12-Primary-ff-tall-1")
    }

    @Test func videoIsTallAndLoopsOnce() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = CoverLoops(folder: folder)
        let cover = try picture(side: 400)
        let loop = try #require(await store.loop(of: cover, id: "a/b", shape: .tall))
        let asset = AVURLAsset(url: loop.video)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 1080, height: 1440))
        #expect(abs(try await asset.load(.duration).seconds - CoverMotion.period) < 0.1)
        #expect(FileManager.default.fileExists(atPath: loop.still.path))
        #expect(await store.loop(of: cover, id: "a/b", shape: .tall) == loop)
    }

    private func mask(side: Int, rows: Range<Int>) -> CoverMotion.Mask {
        var bytes = [UInt8](repeating: 0, count: side * side)
        for y in rows {
            for x in 60..<140 { bytes[y * side + x] = 255 }
        }
        return CoverMotion.Mask(side: side, bytes: bytes)
    }

    private func picture(side: Int) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CoverMotion.colourSpace, bitmapInfo: CoverMotion.bitmapInfo))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return try #require(context.makeImage())
    }
}
