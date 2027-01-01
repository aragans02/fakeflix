import Foundation
import Testing

@testable import SerafinDesign

@Suite("Opening animation")
struct RibbonIntroTests {
    private static let screens = [
        CGSize(width: 375, height: 667), CGSize(width: 402, height: 874), CGSize(width: 1032, height: 1376),
        CGSize(width: 1376, height: 1032),
    ]

    @Test("Held still, the F has the logo's own corners", arguments: screens)
    func restsAsTheLogo(size: CGSize) throws {
        let shapes = RibbonIntro(size: size).outlines(at: RibbonIntro.Beat.leave)
        let bar = try bounds(#require(shapes[.topBar]))
        let stem = try bounds(#require(shapes[.stem]))
        let scale = bar.width / 462
        // The drawing's top bar runs from 281 to 743 and its stem from 202 down to 821, around a middle of 512, 511.5.
        #expect(abs(bar.minX - (size.width / 2 - 231 * scale)) < 0.1)
        #expect(abs(bar.minY - (size.height / 2 - 309.5 * scale)) < 0.1)
        #expect(abs(bar.height - 120 * scale) < 0.1)
        #expect(abs(stem.width - 120 * scale) < 0.1)
        #expect(abs(stem.height - 619 * scale) < 0.1)
    }

    @Test("Nothing of the ribbon shows at the start or the end", arguments: screens)
    func comesAndGoesOffScreen(size: CGSize) {
        let intro = RibbonIntro(size: size)
        let screen = CGRect(origin: .zero, size: size)
        for time in [0, RibbonIntro.Beat.end - 0.05] {
            for (part, outlines) in intro.outlines(at: time) {
                for outline in outlines {
                    #expect(!bounds([outline]).intersects(screen), "\(part) at \(time)")
                }
            }
        }
    }

    @Test("The F holds for about two seconds")
    func holds() {
        let intro = RibbonIntro(size: Self.screens[1])
        #expect(RibbonIntro.Beat.leave - RibbonIntro.Beat.second >= 1.9)
        #expect(intro.sheen(at: RibbonIntro.Beat.second + 0.5) < 0.01)
        #expect(intro.sheen(at: RibbonIntro.Beat.leave - 0.1) < 0.01)
    }

    @Test("The black covers the app until the ribbon leaves, then clears")
    func reveals() {
        #expect(RibbonIntro.backdrop(at: 0) == 1)
        #expect(RibbonIntro.backdrop(at: RibbonIntro.Beat.leave) == 1)
        #expect(RibbonIntro.backdrop(at: RibbonIntro.Beat.end) == 0)
    }

    private func bounds(_ outlines: [[CGPoint]]) -> CGRect {
        let points = outlines.joined()
        let (xs, ys) = (points.map(\.x), points.map(\.y))
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return .null }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
