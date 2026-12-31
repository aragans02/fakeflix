#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import Observation
    import SerafinDesign
    import SwiftUI
    import WebKit

    extension BaseItemDto {
        /// The YouTube video of the title's first trailer there, from what the server knows of it.
        var youTubeTrailer: String? {
            for address in (remoteTrailers ?? []).compactMap(\.url) {
                guard let parts = URLComponents(string: address), let host = parts.host?.lowercased() else {
                    continue
                }
                let id: String?
                if host == "youtu.be" {
                    id = parts.path.split(separator: "/").first.map(String.init)
                } else if host == "youtube.com" || host.hasSuffix(".youtube.com") {
                    id =
                        parts.queryItems?.first { $0.name == "v" }?.value
                        ?? parts.path.split(separator: "/").last.map(String.init)
                } else {
                    id = nil
                }
                // It goes into a page, so only what an ID can hold gets there.
                if let id, id.wholeMatch(of: #/[A-Za-z0-9_-]{11}/#) != nil { return id }
            }
            return nil
        }
    }

    /// Plays a title's trailer from YouTube, in a page of its own that keeps nothing.
    @Observable @MainActor final class MacTrailer {
        /// Settings' switch for trailers on Home.
        static let playsKey = "macPlaysTrailers"
        /// Whether trailers on Home play without sound.
        static let mutedKey = "macMutesTrailers"

        /// The title whose trailer is loaded.
        private(set) var itemID: String?
        /// Whether the trailer has begun and hasn't ended, paused or not.
        private(set) var isPlaying = false
        /// How far through it is, from 0 to 1.
        private(set) var progress: CGFloat = 0
        @ObservationIgnored private var hasFailed = false
        @ObservationIgnored fileprivate private(set) lazy var web = makeWeb()
        @ObservationIgnored private lazy var listener = Listener(trailer: self)

        /// Loads `video`, which starts by itself.
        ///
        /// - Parameter hasControls: Whether YouTube's own controls show, as for a trailer opened on its own.
        func play(_ video: String, for itemID: String, muted: Bool, hasControls: Bool = false) {
            stop()
            self.itemID = itemID
            MacMemoryLog.trailer = itemID.prefix(6).description
            web.isUserInteractionEnabled = hasControls
            web.loadHTMLString(
                Self.page(video: video, muted: muted, hasControls: hasControls), baseURL: Self.address)
        }

        /// Waits for the picture, and says whether it came. A trailer that's been taken down, or can't be shown outside
        /// YouTube, never does.
        ///
        /// - Parameter patience: How long to wait. YouTube's player can take ten seconds or more to arrive the first
        ///   time, which is worth it for a trailer that was asked for.
        func starts(within patience: Duration = .seconds(8)) async -> Bool {
            let deadline = ContinuousClock.now + patience
            while ContinuousClock.now < deadline {
                if isPlaying { return true }
                if hasFailed || Task.isCancelled { break }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if !Task.isCancelled { stop() }
            return false
        }

        /// Carries on a paused trailer, if it's `itemID`'s.
        func resume(for itemID: String?) -> Bool {
            guard isPlaying, let itemID, itemID == self.itemID else { return false }
            run("play()")
            return true
        }

        func pause() { run("pause()") }

        func setMuted(_ isMuted: Bool) { run("mute(\(isMuted))") }

        /// Takes the trailer away.
        func stop() {
            guard itemID != nil else { return }
            itemID = nil
            isPlaying = false
            hasFailed = false
            progress = 0
            web.loadHTMLString("", baseURL: nil)
        }

        private func run(_ script: String) {
            guard itemID != nil else { return }
            web.evaluateJavaScript("window.trailer && trailer.\(script)", completionHandler: nil)
        }

        /// Shows the picture once YouTube's own play button, drawn over the first moment, has gone.
        private func reveal() {
            guard !isPlaying, let itemID else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(1400))
                if self.itemID == itemID, !hasFailed { isPlaying = true }
            }
        }

        fileprivate func heard(_ message: String) {
            guard itemID != nil else { return }
            switch message {
            case "playing": reveal()
            case "ended": isPlaying = false
            case let text where text.hasPrefix("quality"): MacMemoryLog.trailer += " " + text
            case "error":
                hasFailed = true
                isPlaying = false
            default:
                if let share = Double(message), share.isFinite { progress = min(max(share, 0), 1) }
            }
        }

        private func makeWeb() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            configuration.mediaTypesRequiringUserActionForPlayback = []
            // As a phone, the page would only get YouTube's one small file.
            configuration.defaultWebpagePreferences.preferredContentMode = .desktop
            configuration.userContentController.add(listener, name: "trailer")
            let web = WKWebView(frame: .zero, configuration: configuration)
            web.customUserAgent = Self.browser
            web.isOpaque = false
            web.backgroundColor = .clear
            web.scrollView.isScrollEnabled = false
            web.scrollView.contentInsetAdjustmentBehavior = .never
            return web
        }

        /// Safari on this Mac, which is what draws the page.
        private static let browser =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + "Version/26.0 Safari/605.1.15"

        /// How wide the trailer behind Home's words is laid out, for a picture in 1440p where there is one.
        private static let pictureWidth = 2560

        /// YouTube asks an app to say who it is with an address made of its bundle ID.
        private static let address = URL(string: "https://\(Bundle.main.bundleIdentifier?.lowercased() ?? "fakeflix")")

        private static func page(video: String, muted: Bool, hasControls: Bool) -> String {
            // Behind Home's words the video fills the bar, cropped as the still picture is.
            let size =
                hasControls
                ? "width:100%;height:100%;left:0;top:0"
                : "width:\(Self.pictureWidth)px;height:\(Self.pictureWidth * 9 / 16)px;left:50%;top:50%"
            return """
                <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width">
                <meta name="referrer" content="strict-origin-when-cross-origin">
                <style>html,body{margin:0;height:100%;overflow:hidden;background:#000}
                #p{position:absolute;border:0;\(size)}</style></head><body><div id="p"></div><script>
                var player, frame, started = 0, shown = false, covers = \(hasControls ? "false" : "true");
                function say(x) { webkit.messageHandlers.trailer.postMessage(String(x)); }
                window.trailer = {
                    play: function () { if (player) player.playVideo(); },
                    pause: function () { if (player) player.pauseVideo(); },
                    mute: function (on) { if (!player) return; if (on) player.mute(); else { player.unMute(); player.setVolume(60); } }
                };
                // YouTube picks the picture's quality by the player's size, so it's laid out large and drawn at the
                // size of the window.
                function fit() {
                    if (!covers) return;
                    frame = document.getElementById('p');
                    var scale = Math.max(innerWidth / frame.offsetWidth, innerHeight / frame.offsetHeight) * 1.05;
                    frame.style.transform = 'translate(-50%,-50%) scale(' + scale + ')';
                }
                addEventListener('resize', fit);
                // It starts in low quality and sharpens within seconds. Behind Home's words it shows once it's sharp;
                // one that never gets there leaves the still picture, which is.
                function look() {
                    if (shown || !started) return;
                    var quality = player.getPlaybackQuality ? player.getPlaybackQuality() : '';
                    if (!covers || /^(hd|highres)/.test(quality)) { shown = true; say('playing'); say('quality ' + quality); }
                    else if (Date.now() - started > 9000) { shown = true; say('quality ' + quality + ' levels=' + player.getAvailableQualityLevels().join('/')); say('error'); }
                }
                function onYouTubeIframeAPIReady() {
                    player = new YT.Player('p', {
                        width: '100%', height: '100%', videoId: '\(video)',
                        playerVars: { autoplay: 1, mute: \(muted ? 1 : 0), controls: \(hasControls ? 1 : 0), disablekb: 1,
                            fs: 0, rel: 0, playsinline: 1, iv_load_policy: 3, origin: location.origin },
                        events: {
                            onReady: function (e) { say('quality env mse=' + ('MediaSource' in window) + ' mms=' + ('ManagedMediaSource' in window) + ' dpr=' + devicePixelRatio + ' w=' + innerWidth + ' levels=' + (e.target.getAvailableQualityLevels ? e.target.getAvailableQualityLevels().join('/') : '')); fit(); e.target.playVideo(); },
                            onPlaybackQualityChange: look,
                            onStateChange: function (e) {
                                if (e.data === 1) { started = started || Date.now(); look(); }
                                if (e.data === 0) say('ended');
                            },
                            onError: function () { say('error'); }
                        }
                    });
                }
                setInterval(function () {
                    look();
                    if (player && player.getDuration && player.getDuration() > 0)
                        say(player.getCurrentTime() / player.getDuration());
                }, 500);
                var s = document.createElement('script');
                s.src = 'https://www.youtube.com/iframe_api';
                s.onerror = function () { say('error'); };
                document.head.appendChild(s);
                </script></body></html>
                """
        }

        /// Hears the page without holding on to the trailer, as the page's own list of listeners would.
        private final class Listener: NSObject, WKScriptMessageHandler {
            weak var trailer: MacTrailer?

            init(trailer: MacTrailer) { self.trailer = trailer }

            func userContentController(
                _ controller: WKUserContentController, didReceive message: WKScriptMessage
            ) {
                if let text = message.body as? String { trailer?.heard(text) }
            }
        }
    }

    /// Shows a ``MacTrailer``.
    struct MacTrailerView: UIViewRepresentable {
        let trailer: MacTrailer

        func makeUIView(context: Context) -> WKWebView { trailer.web }

        func updateUIView(_ view: WKWebView, context: Context) {}
    }

    /// A trailer on its own, with sound and YouTube's controls.
    struct MacTrailerScreen: View {
        let video: String
        let itemID: String
        @State private var trailer = MacTrailer()
        @State private var hasFailed = false
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            ZStack {
                Color.black.ignoresSafeArea()
                if hasFailed {
                    ContentUnavailableView {
                        Label(
                            String(
                                localized: "This Trailer Can't Play Here", bundle: .module,
                                comment: "Shown when YouTube won't play a trailer in the app."),
                            systemImage: "film")
                    } description: {
                        if let page = URL(string: "https://www.youtube.com/watch?v=\(video)") {
                            Link(
                                String(localized: "Open in YouTube", bundle: .module, comment: "Link to a trailer."),
                                destination: page)
                        }
                    }
                } else {
                    MacTrailerView(trailer: trailer).ignoresSafeArea()
                    if !trailer.isPlaying, trailer.progress == 0 {
                        ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
                    }
                }
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .padding(Spacing.large)
                .accessibilityLabel(
                    String(localized: "Close", bundle: .module, comment: "Button that closes a screen."))
            }
            .environment(\.colorScheme, .dark)
            .task {
                trailer.play(video, for: itemID, muted: false, hasControls: true)
                if await !trailer.starts(within: .seconds(40)), !Task.isCancelled { hasFailed = true }
            }
            .onDisappear { trailer.stop() }
        }
    }
#endif
