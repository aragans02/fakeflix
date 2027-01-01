#if canImport(UIKit)
    import SwiftUI
    import UIKit

    /// Plays ``RibbonIntro`` over black, which clears at the end to show what's behind the view.
    ///
    /// Every frame is worked out before it starts and handed to Core Animation, which plays them outside the app. The
    /// app is busiest just as it opens, and a ribbon drawn by the app itself would stutter with it.
    public final class RibbonIntroView: UIView {
        private static let framesPerSecond = 120.0

        private let backdrop = CALayer()
        private let parts = RibbonIntro.Part.allCases.map { ($0, CAShapeLayer()) }
        /// What's playing, when it started, and the size it was worked out for.
        private var playing: (isStill: Bool, start: CFTimeInterval, size: CGSize)?

        /// Creates the view, showing only black until ``play()``.
        public override init(frame: CGRect) {
            super.init(frame: frame)
            isOpaque = false
            backdrop.backgroundColor = UIColor.black.cgColor
            layer.addSublayer(backdrop)
            for (part, shape) in parts {
                shape.fillColor = part.colour.cgColor
                layer.addSublayer(shape)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            backdrop.frame = bounds
            for (_, shape) in parts {
                shape.frame = bounds
            }
            CATransaction.commit()
            // Resized or turned part of the way through: the same moment, worked out again for the new size.
            if let playing, playing.size != bounds.size {
                self.playing?.size = bounds.size
                playing.isStill ? addStill(from: playing.start) : addMovement(from: playing.start)
            }
        }

        /// Pulls the F in, holds it, and pulls it out, over ``RibbonIntro/Beat/end`` seconds.
        public func play() {
            layoutIfNeeded()
            addMovement(from: nil)
            playing = (false, CACurrentMediaTime(), bounds.size)
        }

        /// Shows the F without moving it, fading in and out over the same time, for Reduce Motion.
        public func playStill() {
            layoutIfNeeded()
            addStill(from: nil)
            playing = (true, CACurrentMediaTime(), bounds.size)
        }

        /// - Parameter start: When it began, or `nil` to begin now.
        private func addMovement(from start: CFTimeInterval?) {
            let intro = RibbonIntro(size: bounds.size)
            let times = Self.frameTimes
            let frames = times.map { intro.outlines(at: $0) }
            // Each discrete frame lasts until the next one's time, and the last until the end.
            let starts = times.map { NSNumber(value: $0 / RibbonIntro.Beat.end) } + [1]
            let sheen = times.map { NSNumber(value: Double(intro.sheen(at: $0))) }

            for (part, shape) in parts {
                let movement = CAKeyframeAnimation(keyPath: "path")
                movement.values = frames.map { Self.path($0[part] ?? []) }
                movement.keyTimes = starts
                movement.calculationMode = .discrete
                add(movement, to: shape, from: start)
                if part.isSheen {
                    let light = CAKeyframeAnimation(keyPath: "opacity")
                    light.values = sheen
                    light.keyTimes = starts
                    light.calculationMode = .discrete
                    add(light, to: shape, from: start)
                }
            }
            let clearing = CAKeyframeAnimation(keyPath: "opacity")
            clearing.values = times.map { NSNumber(value: Double(RibbonIntro.backdrop(at: $0))) }
            clearing.keyTimes = starts
            clearing.calculationMode = .discrete
            add(clearing, to: backdrop, from: start)
        }

        /// - Parameter start: When it began, or `nil` to begin now.
        private func addStill(from start: CFTimeInterval?) {
            let outlines = RibbonIntro(size: bounds.size).outlines(at: RibbonIntro.Beat.leave)
            let end = RibbonIntro.Beat.end
            for (part, shape) in parts where !part.isSheen {
                shape.path = Self.path(outlines[part] ?? [])
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 1, 1, 0]
                fade.keyTimes = [
                    0, NSNumber(value: RibbonIntro.Beat.first / end), NSNumber(value: RibbonIntro.Beat.leave / end),
                    NSNumber(value: RibbonIntro.Beat.reveal / end),
                ]
                add(fade, to: shape, from: start)
            }
            let clearing = CAKeyframeAnimation(keyPath: "opacity")
            clearing.values = [1, 1, 0]
            clearing.keyTimes = [0, NSNumber(value: RibbonIntro.Beat.reveal / end), 1]
            add(clearing, to: backdrop, from: start)
        }

        private func add(_ animation: CAKeyframeAnimation, to layer: CALayer, from start: CFTimeInterval?) {
            if let start {
                animation.beginTime = layer.convertTime(start, from: nil)
            }
            animation.duration = RibbonIntro.Beat.end
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            layer.add(animation, forKey: animation.keyPath)
        }

        /// The moments to draw: every frame while the ribbon moves, and none while it's held still.
        private static var frameTimes: [Double] {
            let settled = RibbonIntro.Beat.second + 0.5
            return (0..<Int(RibbonIntro.Beat.end * framesPerSecond))
                .map { Double($0) / framesPerSecond }
                .filter { $0 <= settled || $0 >= RibbonIntro.Beat.leave }
        }

        private static func path(_ outlines: [[CGPoint]]) -> CGPath {
            let path = CGMutablePath()
            for outline in outlines {
                path.addLines(between: outline)
                path.closeSubpath()
            }
            return path
        }
    }

    extension RibbonIntro.Part {
        /// The logo's own colours, and the light and shade that cross the ribbon as it moves.
        fileprivate var colour: UIColor {
            switch self {
            case .shade, .middleBarFold: UIColor(red: 115 / 255, green: 5 / 255, blue: 12 / 255, alpha: 1)
            case .topBar: UIColor(red: 158 / 255, green: 10 / 255, blue: 17 / 255, alpha: 1)
            case .stem, .middleBar: UIColor(red: 230 / 255, green: 25 / 255, blue: 30 / 255, alpha: 1)
            case .stemCrease, .middleBarCrease: UIColor(red: 213 / 255, green: 108 / 255, blue: 110 / 255, alpha: 1)
            case .topBarLight, .middleBarLight, .stemLight: UIColor(white: 1, alpha: 0.13)
            case .topBarDark, .stemDark: UIColor(white: 0, alpha: 0.22)
            }
        }

        fileprivate var isSheen: Bool {
            switch self {
            case .topBarLight, .topBarDark, .middleBarLight, .stemLight, .stemDark: true
            default: false
            }
        }
    }

    #if DEBUG
        private struct IntroPreview: UIViewRepresentable {
            let isStill: Bool

            func makeUIView(context: Context) -> RibbonIntroView { RibbonIntroView() }

            func updateUIView(_ view: RibbonIntroView, context: Context) {
                Task {
                    try? await Task.sleep(for: .seconds(0.5))
                    isStill ? view.playStill() : view.play()
                }
            }
        }

        #Preview("Ribbon") {
            IntroPreview(isStill: false).ignoresSafeArea()
        }

        #Preview("Reduce Motion") {
            IntroPreview(isStill: true).ignoresSafeArea()
        }
    #endif
#endif
