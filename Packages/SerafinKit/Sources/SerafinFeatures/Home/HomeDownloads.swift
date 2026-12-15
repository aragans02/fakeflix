import SerafinCore
import SerafinDesign
import SwiftUI

/// Home while the server can't be reached: the same rows as usual, made from the downloads, which play without the
/// server, under a small marker saying why. Each opens its page, drawn from what was saved with it.
struct HomeDownloads: View {
    /// Why the server can't be reached.
    let reason: UserMessage
    /// The downloads, each show's episodes together and in order, and the group with the newest download first.
    let items: [MediaItem]
    /// Whether Home is asking the server again, which shows on the marker's button.
    let isRetrying: Bool
    let retry: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.large) {
                OfflineChip(title: reason.title, systemImage: reason.systemImage, isRetrying: isRetrying, retry: retry)
                    .padding(.horizontal, Spacing.medium)
                let watching = items.filter { $0.card.progress > 0 && $0.card.progress < 1 }
                if !watching.isEmpty {
                    MediaRow(HomeView.continueWatchingTitle, style: .landscape, items: watching) {
                        LandscapeLink(item: $0, showsPlayedBadge: false)
                    }
                }
                let movies = items.filter { $0.card.kind == .movie }
                if !movies.isEmpty {
                    MediaRow(Self.moviesTitle, style: .posters, items: movies) { PosterLink(item: $0, zoomScope: "movies") }
                }
                // A row for each show, its episodes in order.
                ForEach(Self.shows(in: items), id: \.id) { show in
                    MediaRow(show.title, style: .landscape, items: show.episodes) { LandscapeLink(item: $0) }
                }
            }
            .padding(.vertical, Spacing.medium)
        }
    }

    /// The downloaded episodes by show, in the order the shows first appear.
    private static func shows(in items: [MediaItem]) -> [(id: String, title: String, episodes: [MediaItem])] {
        var order: [String] = []
        var groups: [String: (title: String, episodes: [MediaItem])] = [:]
        for item in items where item.card.kind == .episode {
            guard let episode = item.card.episode else { continue }
            if groups[episode.seriesID] == nil {
                order.append(episode.seriesID)
                groups[episode.seriesID] = (episode.seriesTitle, [])
            }
            groups[episode.seriesID]?.episodes.append(item)
        }
        return order.compactMap { id in groups[id].map { (id, $0.title, $0.episodes) } }
    }

    private static var moviesTitle: String {
        String(localized: "Movies", bundle: .module, comment: "Row of downloaded movies on Home with no server.")
    }

    /// The line under the banner's title.
    static var detail: String {
        String(
            localized: "Your downloads still play.", bundle: .module,
            comment: "Under the banner on Home when the server can't be reached, such as under You're Offline.")
    }
}

#if DEBUG
    private enum HomeDownloadsPreview {
        static let items = (MockMedia.movies.prefix(4) + MockMedia.episodes.prefix(3)).map {
            MediaItem(card: $0, source: nil)
        }

        @MainActor static func screen() -> some View {
            TabStack {
                HomeDownloads(reason: UserMessage(SerafinError.offline), items: items, isRetrying: false) {}
                    .navigationTitle(String(localized: "Home", bundle: .module, comment: "Title of the home tab."))
                    .toolbarTitleDisplayMode(.inline)
            }
            .previewEnvironment()
        }
    }

    #Preview("Offline") {
        HomeDownloadsPreview.screen()
    }

    #Preview("Offline, dark") {
        HomeDownloadsPreview.screen()
            .preferredColorScheme(.dark)
    }

    #Preview("Offline, largest text") {
        HomeDownloadsPreview.screen()
            .dynamicTypeSize(.accessibility5)
    }
#endif
