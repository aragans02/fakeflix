import SerafinCore
import SerafinDesign
import SwiftUI

/// The card press effect, which also starts loading the card's item the moment a finger lands on it, before it lifts.
///
/// A tap takes a tenth of a second or two from touch to lift. Asking the server at touch rather than at lift gives the
/// item's page that much of a head start, which is most of a round trip over the remote connection. The item's page
/// then joins the request already on its way, or finds the answer already kept. A finger that lands to scroll loads
/// one item's details, which the page would have loaded anyway if opened.
struct PrefetchingCardStyle: ButtonStyle {
    let item: MediaItem

    func makeBody(configuration: Configuration) -> some View {
        PressWatcher(item: item, isPressed: configuration.isPressed) {
            CardButtonStyle().makeBody(configuration: configuration)
        }
    }

    private struct PressWatcher<Content: View>: View {
        let item: MediaItem
        let isPressed: Bool
        @ViewBuilder let content: Content
        @Environment(\.media) private var media
        @Environment(AppSession.self) private var session: AppSession?

        var body: some View {
            content.onChange(of: isPressed) { _, pressed in
                guard pressed else { return }
                TouchPrefetch.shared.load(item, from: media, artwork: session?.artwork)
            }
        }
    }
}

extension ButtonStyle where Self == PrefetchingCardStyle {
    /// The card press effect, loading `item`'s page as soon as the card is touched.
    static func card(prefetching item: MediaItem) -> PrefetchingCardStyle { PrefetchingCardStyle(item: item) }
}

/// Loads an item's details and backdrop when its card is touched, at most once a minute for each item.
@MainActor final class TouchPrefetch {
    static let shared = TouchPrefetch()

    private var recent: [String: ContinuousClock.Instant] = [:]

    func load(_ item: MediaItem, from media: any MediaSource, artwork: Artwork?) {
        let now = ContinuousClock.now
        if let last = recent[item.id], now - last < .seconds(60) { return }
        recent = recent.filter { now - $0.value < .seconds(60) }
        recent[item.id] = now
        let id = item.id
        let source = item.source
        // Not tied to the card: the page that opens joins this request, so it must outlive the press.
        Task {
            _ = try? await media.details(of: id)
        }
        if let artwork, let source, let request = artwork.prefetchRequest(.backdrop, of: source) {
            Task(priority: .utility) { await artwork.prefetch([request]) }
        }
    }
}
