import Foundation

/// The shapes of Fakeflix's opening animation at any moment: the origami F pulled into place as a ribbon, held, then
/// pulled on and out of the screen.
///
/// The ribbon really is one strip. It comes in from the right edge along the top bar, turns at the fold, and runs down
/// the stem; going out, it carries on the same way until its end has passed through the fold and off the bottom. The
/// middle bar is a second strip that slides in behind the stem. At rest the shapes are the logo's own, point for point.
public struct RibbonIntro: Sendable {
    /// One flat-coloured part of the F, listed from back to front.
    public enum Part: Int, CaseIterable, Sendable {
        case shade, topBar, topBarLight, topBarDark, middleBar, middleBarFold, middleBarLight, middleBarCrease
        case stem, stemLight, stemDark, stemCrease
    }

    /// The moments of the animation, in seconds from its start. The sound's two notes land on the first two.
    public enum Beat {
        /// The stem has dropped into place: "tu".
        public static let first: Double = 0.44
        /// The middle bar has hit the stem: "dum".
        public static let second: Double = 0.66
        /// The ribbon starts to leave, two seconds after the F is whole, while the app loads behind it.
        public static let leave: Double = 2.65
        /// The black behind the ribbon starts to clear, showing the app.
        public static let reveal: Double = 2.98
        /// The ribbon is gone and the app is in full view.
        public static let end: Double = 3.3
    }

    /// The logo's own height and middle, in the units of its 1024-point drawing.
    private static let logoHeight = 620.0
    private static let middle = CGPoint(x: 512, y: 511.5)

    private let size: CGSize
    private let scale: CGFloat
    /// The screen's right and bottom edges, in the logo's units.
    private let right: CGFloat
    private let bottom: CGFloat

    /// Creates the animation for a screen of `size`.
    public init(size: CGSize) {
        self.size = size
        scale = max(min(CGFloat(min(size.width, size.height)) * 0.55, 340), 1) / Self.logoHeight
        right = Self.middle.x + CGFloat(size.width) / 2 / scale
        bottom = Self.middle.y + CGFloat(size.height) / 2 / scale
    }

    /// The outlines of every part `time` seconds in, in the screen's points. A part that isn't showing has none.
    public func outlines(at time: Double) -> [Part: [[CGPoint]]] {
        let pull = pull(at: time)
        var shapes: [Part: [[CGPoint]]] = [:]

        let whole = Strip(pull: pull.main, ripple: ripple(pull.main, at: time))
        shapes[.topBar] = [whole.bar(nil)]
        shapes[.stem] = [whole.stem(nil)]
        shapes[.stemCrease] = [whole.crease()]
        shapes[.topBarLight] = Self.lightFacets.map(whole.bar)
        shapes[.stemLight] = Self.lightFacets.map(whole.stem)
        shapes[.topBarDark] = Self.darkFacets.map(whole.bar)
        shapes[.stemDark] = Self.darkFacets.map(whole.stem)

        // The scrap of the ribbon's back under the top bar, which opens as the fold is pulled flat.
        let open = pull.main < 0 ? Self.smooth(1 + pull.main / 240) : Self.smooth(1 - pull.main / 190)
        if open > 0 {
            shapes[.shade] = [
                [CGPoint(x: 400, y: 321), CGPoint(x: 401 + 46 * open, y: 321), CGPoint(x: 400, y: 322 + 46 * open)]
            ]
        }

        let middleBar = middleBar(pull: pull.middle, at: time)
        let isFront = { (point: CGPoint) in point.x + point.y - 973 }
        shapes[.middleBar] = [Self.cut(middleBar, keeping: isFront)]
        shapes[.middleBarFold] = [Self.cut(middleBar) { -isFront($0) }]
        shapes[.middleBarLight] = [
            Self.cut(Self.cut(Self.cut(middleBar, keeping: isFront)) { $0.x + $0.y - (1050 - pull.middle) }) {
                (1110 - pull.middle) - $0.x - $0.y
            }
        ]
        shapes[.middleBarCrease] = [Self.cut(Self.cut(middleBar) { isFront($0) + 2 }) { 2 - isFront($0) }]

        return shapes.mapValues { outlines in
            outlines.filter { $0.count > 2 }.map { $0.map(onScreen) }
        }
    }

    /// How strongly the ribbon's facets catch the light at `time`, from 0 when it lies flat to 1 at full speed.
    public func sheen(at time: Double) -> Double {
        let step = 1.0 / 240
        let speed = abs(pull(at: time + step).main - pull(at: time - step).main) / (2 * step)
        return min(speed / 2200, 1)
    }

    /// How much of the black behind the ribbon is left at `time`.
    public static func backdrop(at time: Double) -> Double {
        1 - smooth((time - Beat.reveal) / (Beat.end - Beat.reveal))
    }

    // MARK: - Movement

    /// How far each strip is from rest, along its own length: before its place when negative, past it when positive.
    private func pull(at time: CGFloat) -> (main: CGFloat, middle: CGFloat) {
        if time > Beat.leave {
            // The screen's own length and the ribbon's tail, so nothing is left behind on a taller screen.
            let progress = min((time - Beat.leave) / (Beat.end - 0.06 - Beat.leave), 1)
            let out = (bottom + 180) * pow(progress, 2.6)
            return (out, out)
        }
        return (
            Self.arrival(from: right + 230, start: 0, landing: Beat.first, at: time),
            Self.arrival(from: right - 290, start: 0.2, landing: Beat.second, at: time)
        )
    }

    /// A hard pull that lands still moving, runs a touch too far, and is tugged back.
    private static func arrival(from distance: CGFloat, start: CGFloat, landing: CGFloat, at time: CGFloat) -> CGFloat {
        guard time < landing else {
            let after = time - landing
            return 22 * exp(-after * 15) * sin(after * 24)
        }
        let left = 1 - max((time - start) / (landing - start), 0)
        return -distance * pow(left, 1.7)
    }

    /// The wave running through the loose ribbon: bigger the further it is from rest, and flat once pulled tight.
    private func ripple(_ pull: CGFloat, at time: CGFloat) -> @Sendable (CGFloat) -> CGFloat {
        let height = 30 * Self.smooth(abs(pull) / 620)
        return { distance in
            height * Self.smooth(distance / 420) * sin(distance / 105 + time * 17)
        }
    }

    private func middleBar(pull: CGFloat, at time: CGFloat) -> [CGPoint] {
        let wave = ripple(pull, at: time)
        let steps = 20
        // Its leading end stays tucked behind the stem, and is cut off there.
        let edge = { (y: CGFloat, lead: CGFloat, tail: CGFloat) in
            (0...steps).map { step -> CGPoint in
                let x = lead + (tail - lead) * CGFloat(step) / CGFloat(steps)
                return CGPoint(x: x, y: y + wave(x - 401))
            }
        }
        let outline =
            edge(462, 341 - pull, 623 - pull) + edge(572, 299 - pull, 581 - pull).reversed()
        return Self.cut(outline) { $0.x - 396 }
    }

    // MARK: - Shapes

    /// Stretches of the ribbon that catch the light or fall into shade as it moves, measured along it.
    private static let lightFacets: [ClosedRange<CGFloat>] = [120...300]
    private static let darkFacets: [ClosedRange<CGFloat>] = [470...640]

    /// The long strip, `pull` past its place. Both edges are measured along the ribbon so that a point on the stem has
    /// its own height as its measure, and the fold turns the bar's x into 603 - x.
    private struct Strip {
        let pull: CGFloat
        let ripple: @Sendable (CGFloat) -> CGFloat

        /// Where the ribbon starts and ends on its outer and inner edges, both cut at the logo's angles.
        private func ends(_ facet: ClosedRange<CGFloat>?) -> (near: [CGFloat], far: [CGFloat]) {
            guard let facet else { return ([-140 + pull, -88 + pull], [785 + pull, 821 + pull]) }
            return (
                [facet.lowerBound + pull, facet.lowerBound + 60 + pull],
                [facet.upperBound + pull, facet.upperBound + 60 + pull]
            )
        }

        /// The ribbon before the fold, coming in along the top.
        func bar(_ facet: ClosedRange<CGFloat>?) -> [CGPoint] {
            let (near, far) = ends(facet)
            let edge = { (y: CGFloat, side: Int) in
                RibbonIntro.steps(near[side], far[side]).map { measure -> CGPoint in
                    let x = 603 - measure
                    return CGPoint(x: x, y: y + ripple(x - 401))
                }
            }
            return RibbonIntro.cut(edge(202, 0) + edge(322, 1).reversed()) { $0.x - 281 }
        }

        /// The ribbon after the fold, going down the stem.
        func stem(_ facet: ClosedRange<CGFloat>?) -> [CGPoint] {
            let (near, far) = ends(facet)
            let edge = { (x: CGFloat, side: Int) in
                RibbonIntro.steps(near[side], far[side]).map { measure in
                    CGPoint(x: x + ripple(measure - 572), y: measure)
                }
            }
            return RibbonIntro.cut(edge(401, 0) + edge(281, 1).reversed()) { $0.x + $0.y - 603 }
        }

        /// The thin bright line along the fold, where there's ribbon in it.
        func crease() -> [CGPoint] {
            RibbonIntro.cut(stem(nil)) { 606 - $0.x - $0.y }
        }
    }

    private static func steps(_ start: CGFloat, _ end: CGFloat) -> [CGFloat] {
        (0...48).map { start + (end - start) * CGFloat($0) / 48 }
    }

    /// The part of `outline` where `side` is above zero.
    private static func cut(_ outline: [CGPoint], keeping side: (CGPoint) -> CGFloat) -> [CGPoint] {
        var kept: [CGPoint] = []
        for (index, point) in outline.enumerated() {
            let next = outline[(index + 1) % outline.count]
            let (here, there) = (side(point), side(next))
            if here >= 0 { kept.append(point) }
            if (here < 0) != (there < 0) {
                let share = here / (here - there)
                kept.append(CGPoint(x: point.x + (next.x - point.x) * share, y: point.y + (next.y - point.y) * share))
            }
        }
        return kept
    }

    private static func smooth(_ value: CGFloat) -> CGFloat {
        let value = min(max(value, 0), 1)
        return value * value * (3 - 2 * value)
    }

    private func onScreen(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: size.width / 2 + (point.x - Self.middle.x) * scale,
            y: size.height / 2 + (point.y - Self.middle.y) * scale)
    }
}
