import Foundation
import SerafinDesign
import SwiftUI

#if canImport(UIKit)
    import AVFAudio
    import AudioToolbox
    import UIKit
#endif

/// The ribbon F and its two notes, played once each time Fakeflix starts. The app loads behind it, so it adds no work
/// to wait for, and a tap skips it.
enum OpeningIntro {
    /// The setting's key in user defaults. It's on until turned off in Settings.
    static let key = "intro.isOn"

    /// Whether it's on screen now, so Home's trailer can wait for it.
    @MainActor static var isShowing: Bool { endsBy.map { ContinuousClock.now < $0 } ?? false }

    /// When it's over at the latest, in case its window closes before it can say so.
    @MainActor fileprivate static var endsBy: ContinuousClock.Instant?

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// The swish and "tu-dum", made by `scripts/intro_sound.py` to match ``RibbonIntro/Beat``.
    static let sound = Bundle.module.url(forResource: "RibbonIntro", withExtension: "wav")
}

extension View {
    /// Plays the opening animation over the whole app the first time the app comes on screen.
    ///
    /// - Parameter isBusy: Whether the app is already playing something, as when Siri started it, so the animation
    ///   stays away.
    func openingIntro(unless isBusy: @escaping @MainActor () -> Bool) -> some View {
        #if canImport(UIKit)
            background { IntroHost(isBusy: isBusy) }
        #else
            self
        #endif
    }
}

#if canImport(UIKit)
    private struct IntroHost: UIViewRepresentable {
        let isBusy: @MainActor () -> Bool

        func makeUIView(context: Context) -> IntroStarter {
            IntroStarter(isBusy: isBusy)
        }

        func updateUIView(_ view: IntroStarter, context: Context) {}
    }

    /// An empty view that waits for its scene to come on screen, then plays the animation in a window of its own, above
    /// the lock's: Face ID can answer meanwhile, and the lock screen is there underneath if it hasn't.
    private final class IntroStarter: UIView {
        /// When the first window played it. Only windows that open along with that one play it too: the Mac app can
        /// open two as it starts and close either, and the one that stays has to have it.
        private static var firstStarted: ContinuousClock.Instant?
        /// Whether this window has had its turn, so it plays once for each time the app starts.
        private var hasStarted = false

        private let isBusy: @MainActor () -> Bool
        private var introWindow: UIWindow?
        /// Black over the app's own window too. As the launch screen goes, iOS can show that window for a moment
        /// without the one above it, which was a pale flash in light appearance.
        private var underlay: UIView?
        private var soundID: SystemSoundID?
        private var ending: Task<Void, Never>?

        init(isBusy: @escaping @MainActor () -> Bool) {
            self.isBusy = isBusy
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        private var isTooLate: Bool {
            hasStarted || Self.firstStarted.map { ContinuousClock.now - $0 > .seconds(1.5) } ?? false
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard !isTooLate, let scene = window?.windowScene else { return }
            let centre = NotificationCenter.default
            centre.removeObserver(self)
            centre.addObserver(
                self, selector: #selector(sceneDidActivate), name: UIScene.didActivateNotification, object: scene)
            centre.addObserver(
                self, selector: #selector(sceneDidEnterBackground), name: UIScene.didEnterBackgroundNotification,
                object: scene)
            switch scene.activationState {
            case .foregroundActive:
                cover(scene)
                start()
            case .foregroundInactive:
                cover(scene)
            default:
                // Started out of sight, by Siri or for a background refresh: it waits until someone opens the app.
                centre.addObserver(
                    self, selector: #selector(sceneWillEnterForeground), name: UIScene.willEnterForegroundNotification,
                    object: scene)
            }
        }

        @objc private func sceneWillEnterForeground(_ note: Notification) {
            guard let scene = note.object as? UIWindowScene else { return }
            cover(scene)
        }

        @objc private func sceneDidActivate(_ note: Notification) {
            guard let scene = note.object as? UIWindowScene else { return }
            cover(scene)
            start()
        }

        @objc private func sceneDidEnterBackground() {
            guard hasStarted else { return }
            finish()
        }

        /// Puts up the black the animation plays on, before the app's own first frame shows.
        private func cover(_ scene: UIWindowScene) {
            guard !isTooLate else { return }
            hasStarted = true
            let isFirst = Self.firstStarted == nil
            Self.firstStarted = Self.firstStarted ?? ContinuousClock.now
            guard OpeningIntro.isOn, !isBusy() else { return }
            let window = UIWindow(windowScene: scene)
            // The lock's window is at .alert + 1.
            window.windowLevel = .alert + 2
            window.backgroundColor = .clear
            window.accessibilityElementsHidden = true
            let controller = IntroController()
            controller.onTap = { [weak self] in self?.skip() }
            window.rootViewController = controller
            // Shown without becoming key, so the keyboard stays with the app.
            window.isHidden = false
            introWindow = window
            OpeningIntro.endsBy = ContinuousClock.now + .seconds(RibbonIntro.Beat.end + 2)
            coverApp()
            if isFirst { loadSound() }
        }

        private func coverApp() {
            guard let appWindow = self.window else { return }
            let black = UIView(frame: appWindow.bounds)
            black.backgroundColor = .black
            black.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            appWindow.addSubview(black)
            underlay = black
        }

        private func uncoverApp() {
            underlay?.removeFromSuperview()
            underlay = nil
        }

        private func start() {
            guard ending == nil, let controller = introWindow?.rootViewController as? IntroController else { return }
            if UIAccessibility.isReduceMotionEnabled {
                controller.intro.playStill()
            } else {
                controller.intro.play()
            }
            // Sent off now rather than after whatever else the app is doing, so picture and sound start together.
            CATransaction.flush()
            if let soundID {
                AudioServicesPlaySystemSound(soundID)
            }
            ending = Task { [weak self] in
                // While the F is held, so the app is there underneath by the time the black clears, even if it's busy.
                let uncover = RibbonIntro.Beat.leave - 1
                try? await Task.sleep(for: .seconds(uncover))
                guard !Task.isCancelled else { return }
                self?.uncoverApp()
                try? await Task.sleep(for: .seconds(RibbonIntro.Beat.end - uncover))
                guard !Task.isCancelled else { return }
                self?.finish()
            }
        }

        /// Loads the two notes as a system sound, which follows the silent switch and leaves the app's audio session,
        /// and so its music and films, alone. There's no sound over another app's music.
        private func loadSound() {
            guard !AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint, let url = OpeningIntro.sound
            else { return }
            var id: SystemSoundID = 0
            guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return }
            soundID = id
        }

        private func skip() {
            ending?.cancel()
            uncoverApp()
            UIView.animate(withDuration: 0.2) { [introWindow] in
                introWindow?.alpha = 0
            } completion: { [weak self] _ in
                self?.finish()
            }
        }

        private func finish() {
            NotificationCenter.default.removeObserver(self)
            ending?.cancel()
            introWindow?.isHidden = true
            introWindow = nil
            uncoverApp()
            OpeningIntro.endsBy = nil
            if let soundID {
                // Stops it too, if it's still sounding.
                AudioServicesDisposeSystemSoundID(soundID)
            }
            soundID = nil
        }
    }

    private final class IntroController: UIViewController {
        let intro = RibbonIntroView()
        var onTap: (() -> Void)?

        override var prefersStatusBarHidden: Bool { true }

        override func loadView() {
            view = intro
            intro.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        }

        @objc private func tapped() {
            onTap?()
        }
    }
#endif
