#if targetEnvironment(macCatalyst)
    import Foundation
    import JellyfinAPI
    import Observation
    import SerafinCore
    import SwiftUI

    /// A few silent moments of a film or episode, for a card the pointer rests on.
    ///
    /// It reads the original file and tells the server nothing about playing it, so it converts nothing there and
    /// leaves no place to resume from or play count.
    @Observable @MainActor public final class MacPreview {
        /// Whether its first picture is ready to show.
        public private(set) var isReady = false
        @ObservationIgnored let host = MacPlayerHostView()
        @ObservationIgnored private var core: MPVCore?
        @ObservationIgnored private var listening: Task<Void, Never>?

        init?(url: URL, authorization: String?, start: Double) {
            guard let core = MPVCore(authorization: authorization, isPreview: true) else { return nil }
            self.core = core
            host.show(core.layer)
            host.isUserInteractionEnabled = false
            listening = Task { [weak self] in
                for await event in core.events {
                    switch event {
                    case .restarted: self?.isReady = true
                    case .failed, .ended: self?.stop()
                    default: break
                    }
                }
            }
            core.load(url, start: start)
        }

        /// Stops it and lets go of the file.
        public func stop() {
            isReady = false
            listening?.cancel()
            listening = nil
            core?.shutDown()
            core = nil
        }
    }

    /// Shows a ``MacPreview``, filling the space it's given.
    public struct MacPreviewView: UIViewRepresentable {
        private let preview: MacPreview

        /// Creates the view.
        public init(_ preview: MacPreview) { self.preview = preview }

        public func makeUIView(context: Context) -> UIView { preview.host }

        public func updateUIView(_ view: UIView, context: Context) {}
    }

    extension MacPlayer {
        /// A silent preview of a film or episode: from where it was left, or else from a little way in, past the
        /// opening titles. Nil when it can't play.
        public func preview(of item: BaseItemDto) -> MacPreview? {
            guard let id = item.id, item.type == .movie || item.type == .episode, state == .idle else { return nil }
            var parameters = Paths.GetVideoStreamParameters()
            parameters.isStatic = true
            parameters.deviceID = client.configuration.deviceID
            guard
                let url = client.url(
                    with: Paths.getVideoStream(itemID: id, parameters: parameters), queryAPIKey: authorization == nil)
            else { return nil }
            let length = item.runTimeTicks.map { Ticks.duration($0).seconds } ?? 0
            let left = item.userData?.playbackPositionTicks.map { Ticks.duration($0).seconds } ?? 0
            return MacPreview(url: url, authorization: authorization, start: left > 0 ? left : length * 0.15)
        }
    }
#endif
