import JellyfinAPI
import SerafinDesign
import SerafinPlayback
import SwiftUI

#if os(iOS)

    extension View {
        /// Keeps a music or book page's name, and its Play button, in reach on a long page: once the big heading has
        /// scrolled away, the name shows in the navigation bar with Play beside it, as streaming apps do.
        ///
        /// - Parameters:
        ///   - title: The page's name, which the back button's menu uses too.
        ///   - distance: How far the page scrolls before its own heading is out of sight.
        ///   - isScrolled: Set to whether the heading is out of sight, for pages that make room in the bar.
        ///   - play: Plays the page's songs, or nil to show no button.
        func pageBar(
            _ title: String, after distance: CGFloat, isScrolled: Binding<Bool>, play: (() -> Void)? = nil
        ) -> some View {
            modifier(PageBar(title: title, distance: distance, isScrolled: isScrolled, play: play))
        }
    }

    private struct PageBar: ViewModifier {
        let title: String
        let distance: CGFloat
        @Binding var isScrolled: Bool
        let play: (() -> Void)?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            content
                .onScrollGeometryChange(for: Bool.self) { [distance] geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > distance
                } action: { _, isPast in
                    withAnimation(Motion.animation(reduceMotion: reduceMotion)) { isScrolled = isPast }
                }
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(1)
                            .opacity(isScrolled ? 1 : 0)
                            .accessibilityHidden(!isScrolled)
                    }
                    if isScrolled, let play {
                        ToolbarItem(placement: .primaryAction) {
                            Button(action: play) {
                                Label(
                                    String(
                                        localized: "Play", bundle: .module, comment: "Button that starts playback."),
                                    systemImage: "play.fill")
                            }
                        }
                    }
                }
        }
    }

    /// A list narrowed by its search field, saying so when nothing matches instead of showing a blank page.
    struct FilteredItems<Content: View>: View {
        let items: [BaseItemDto]
        let term: String
        @ViewBuilder let content: ([BaseItemDto]) -> Content

        var body: some View {
            let found = items.filtered(by: term)
            if found.isEmpty, !term.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView.search(text: term)
            } else {
                content(found)
            }
        }
    }

    /// What the player's "Playing from" says for songs that come from no one album or playlist.
    enum MusicSource {
        /// A mix made from a song, an album or an artist.
        static func mix(of item: BaseItemDto) -> String {
            String(
                localized: "\(item.name ?? "") Mix", bundle: .module,
                comment: "The name of a mix made from a song, album or artist, such as Clair de Lune Mix.")
        }

        /// The whole library, shuffled.
        static var surprise: String {
            String(localized: "Surprise Me", bundle: .module, comment: "Card that shuffles everything.")
        }

        /// What a search found.
        static var search: String {
            String(localized: "Search", bundle: .module, comment: "Title of the search tab.")
        }
    }
#endif
