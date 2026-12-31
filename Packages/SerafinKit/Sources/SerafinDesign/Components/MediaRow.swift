import SwiftUI

/// How wide the cards in a ``MediaRow`` are.
///
/// A row shows as many whole cards as fit at about the style's comfortable width, with the next one peeking in, so a
/// resized iPad window gains or loses cards instead of stretching or squeezing them.
public enum MediaRowStyle: Sendable {
    /// Posters: a little over three across on iPhone, six on an 11-inch iPad in portrait.
    case posters
    /// Posters at the size library grids use on iPad, for the Library tab: the same as ``posters`` on iPhone, four and
    /// a bit across an 11-inch iPad in portrait.
    case largePosters
    /// Landscape thumbnails: one large card with the next peeking in on iPhone, three on an 11-inch iPad in portrait.
    /// On a phone every style shows the same slice of the next card.
    case landscape
    /// Cast and crew: a little over three across on iPhone, seven on an 11-inch iPad in portrait.
    case people
}

/// A titled row of cards that scrolls sideways and settles on card edges, for the home screen, the Library tab and
/// detail pages.
///
/// When `seeAll` is given, the title becomes a button with a chevron, the pattern Apple's TV and Music apps use
/// for opening the whole collection. See ``RowHeader``.
public struct MediaRow<Item: Identifiable, Card: View>: View {
    private let title: String
    private let style: MediaRowStyle
    private let items: [Item]
    private let seeAll: (() -> Void)?
    private let card: (Item) -> Card
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #if targetEnvironment(macCatalyst)
        @State private var position = ScrollPosition()
        @State private var place = RowPlace()
    #endif

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - title: The row's title, already localized.
    ///   - style: How wide the cards are.
    ///   - items: The items to show.
    ///   - seeAll: Called when the title is tapped. Pass nil for a plain title.
    ///   - card: Builds the card for one item, usually a ``PosterCard`` or ``LandscapeCard`` in a button.
    public init(
        _ title: String,
        style: MediaRowStyle,
        items: [Item],
        seeAll: (() -> Void)? = nil,
        @ViewBuilder card: @escaping (Item) -> Card
    ) {
        self.title = title
        self.style = style
        self.items = items
        self.seeAll = seeAll
        self.card = card
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack {
                RowHeader(title, seeAll: seeAll)
                #if targetEnvironment(macCatalyst)
                    Spacer()
                    if place.overflows {
                        RowArrows(place: place) { position.scrollTo(x: $0) }
                    }
                #endif
            }
            .padding(.horizontal, Spacing.page)
            ScrollView(.horizontal) {
                // An eager stack: rows hold tens of cards, and a lazy stack would size the row from the first few
                // cards and clip a taller title further along.
                HStack(alignment: .top, spacing: Spacing.small) {
                    ForEach(items) { item in
                        card(item)
                            .containerRelativeFrame(.horizontal) { length, _ in cardWidth(in: length) }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Spacing.page, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.never)
            #if targetEnvironment(macCatalyst)
                // A card grows a little under the pointer.
                .scrollClipDisabled()
                .scrollPosition($position)
                .onScrollGeometryChange(for: RowPlace.self) {
                    RowPlace($0)
                } action: {
                    place = $1
                }
            #endif
        }
    }

    private func cardWidth(in length: CGFloat) -> CGFloat {
        RowSizing(style: style, isRegular: sizeClass == .regular, isLarge: dynamicTypeSize.isAccessibilitySize)
            .cardWidth(in: length)
    }
}

/// A row's title, in `title2` bold.
///
/// With `seeAll`, the title is a button with a chevron that opens everything in the row, the pattern Apple's TV and
/// Music apps use, and VoiceOver reads it as one button named for what it does, such as "Movies, see all".
public struct RowHeader: View {
    private let title: String
    private let seeAll: (() -> Void)?

    /// Creates a row's title.
    ///
    /// - Parameters:
    ///   - title: The title, already localized.
    ///   - seeAll: Called when the title is tapped. Pass nil for a plain title.
    public init(_ title: String, seeAll: (() -> Void)? = nil) {
        self.title = title
        self.seeAll = seeAll
    }

    public var body: some View {
        if let seeAll {
            Button(action: seeAll) {
                HStack(spacing: Spacing.xxSmall) {
                    Text(title)
                        .typography(.title)
                        .foregroundStyle(.textPrimary)
                    Image(systemName: "chevron.right")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.textSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .modifier(PointerHighlight())
            .accessibilityLabel(
                String(
                    localized: "\(title), see all", bundle: .module,
                    comment: "Spoken name of a row's title, which opens the whole row, such as Movies, see all.")
            )
            .accessibilityAddTraits(.isHeader)
        } else {
            Text(title)
                .typography(.title)
                .foregroundStyle(.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

#if targetEnvironment(macCatalyst)
    /// A row of any cards on the Mac: its heading, with arrows at the end when it runs past the page, over the cards.
    public struct MacScrollRow<Heading: View, Cards: View>: View {
        private let margin: CGFloat
        private let heading: Heading
        private let cards: Cards
        @State private var position = ScrollPosition()
        @State private var place = RowPlace()

        /// Creates a row.
        ///
        /// - Parameters:
        ///   - margin: The page's margin, which the heading and the first card line up with.
        ///   - heading: The row's title.
        ///   - cards: The cards, in a stack.
        public init(margin: CGFloat, @ViewBuilder heading: () -> Heading, @ViewBuilder cards: () -> Cards) {
            self.margin = margin
            self.heading = heading()
            self.cards = cards()
        }

        public var body: some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                HStack {
                    heading
                    Spacer()
                    if place.overflows { RowArrows(place: place) { position.scrollTo(x: $0) } }
                }
                .padding(.horizontal, margin)
                ScrollView(.horizontal) { cards }
                    .contentMargins(.horizontal, margin, for: .scrollContent)
                    .scrollIndicators(.never)
                    .scrollClipDisabled()
                    .scrollPosition($position)
                    .onScrollGeometryChange(for: RowPlace.self) {
                        RowPlace($0)
                    } action: {
                        place = $1
                    }
            }
        }
    }

    /// Where a row has been scrolled to, for its arrows.
    struct RowPlace: Equatable {
        var offset: CGFloat = 0
        var visible: CGFloat = 0
        var content: CGFloat = 0

        var end: CGFloat { max(content - visible, 0) }
        var overflows: Bool { end > 1 }

        init() {}

        init(_ geometry: ScrollGeometry) {
            offset = geometry.contentOffset.x + geometry.contentInsets.leading
            visible = geometry.containerSize.width
            content = geometry.contentSize.width + geometry.contentInsets.leading + geometry.contentInsets.trailing
        }
    }

    /// Moves a row by most of what shows, for a mouse without a sideways wheel.
    private struct RowArrows: View {
        let place: RowPlace
        let move: (CGFloat) -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            HStack(spacing: Spacing.xSmall) {
                arrow(
                    "chevron.left",
                    String(localized: "Scroll back", bundle: .module, comment: "Button that moves a row left."),
                    to: max(place.offset - step, 0), isOn: place.offset > 1)
                arrow(
                    "chevron.right",
                    String(localized: "Scroll on", bundle: .module, comment: "Button that moves a row right."),
                    to: min(place.offset + step, place.end), isOn: place.offset < place.end - 1)
            }
        }

        private var step: CGFloat { place.visible * 0.8 }

        private func arrow(_ symbol: String, _ label: String, to offset: CGFloat, isOn: Bool) -> some View {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { move(offset) }
            } label: {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .modifier(PointerHighlight())
            .foregroundStyle(isOn ? .primary : .quaternary)
            .disabled(!isOn)
            .accessibilityLabel(label)
        }
    }
#endif

/// How many cards a ``MediaRow`` fits across: as many whole cards as fit at about a comfortable width, at least one,
/// plus a slice of the next so the row reads as scrollable.
///
/// The comfortable widths keep the familiar counts on iPhone and on an 11-inch iPad in portrait, and let every other window
/// size, such as a Stage Manager window, follow from its width. Accessibility text sizes get fewer, wider cards so
/// titles wrap at word breaks instead of mid-word.
struct RowSizing: Equatable {
    /// The card width the row aims for, in points.
    let comfortableWidth: CGFloat
    /// How much of the next card shows, as a fraction of a card.
    let peek: CGFloat

    init(style: MediaRowStyle, isRegular: Bool, isLarge: Bool) {
        #if targetEnvironment(macCatalyst)
            (comfortableWidth, peek) =
                switch style {
                case .posters, .largePosters: (168, 0.3)
                case .landscape: (320, 0.2)
                case .people: (120, 0.3)
                }
        #else
            (comfortableWidth, peek) =
                switch (style, isRegular, isLarge) {
                case (.posters, false, false), (.largePosters, false, false): (92, 0.3)
                case (.posters, false, true), (.largePosters, false, true): (200, 0.6)
                case (.posters, true, false): (116, 0.3)
                // The artwork rules' poster for library grids on iPad, docs/PLAN-2.md 0.1.
                case (.largePosters, true, false): (160, 0.3)
                case (.posters, true, true), (.largePosters, true, true): (220, 0.3)
                // Every row on a phone shows the same slice of its next card, so no row looks unlike the others.
                case (.landscape, false, false): (240, 0.3)
                case (.landscape, false, true): (240, 0.05)
                case (.landscape, true, false): (230, 0.2)
                case (.landscape, true, true): (320, 0.2)
                case (.people, false, false): (92, 0.3)
                case (.people, false, true): (140, 0.1)
                case (.people, true, false): (96, 0.3)
                case (.people, true, true): (200, 0.6)
                }
        #endif
    }

    /// The number of cards across `length`, the row's visible width, counting the slice of the next card.
    func across(in length: CGFloat) -> CGFloat {
        let whole = ((length - Spacing.page) / (comfortableWidth + Spacing.small)).rounded(.down)
        return max(whole, 1) + peek
    }

    /// The card width that fits ``across(in:)`` cards, and the gaps between them, in `length`. Never negative: before
    /// the row has a width, as in the first layout pass, it's zero.
    func cardWidth(in length: CGFloat) -> CGFloat {
        let across = across(in: length)
        let gaps = Spacing.small * across.rounded(.down)
        return max((length - Spacing.page - gaps) / across, 0)
    }
}

#if DEBUG
    private struct MediaRowSample: View {
        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xLarge) {
                    MediaRow("Continue Watching", style: .landscape, items: MockLibrary.continueWatching) { card in
                        Button {
                        } label: {
                            LandscapeCard(card: card, artwork: MockMedia.backdropImage(for: card))
                        }
                        .buttonStyle(.card)
                    }
                    MediaRow("Movies", style: .posters, items: MockMedia.movies, seeAll: {}) { card in
                        Button {
                        } label: {
                            PosterCard(card: card, artwork: MockMedia.posterImage(for: card))
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.vertical, Spacing.medium)
            }
            .background(Color.background)
        }
    }

    #Preview("Light") {
        MediaRowSample()
    }

    #Preview("Dark") {
        MediaRowSample()
            .preferredColorScheme(.dark)
    }

    #Preview("Largest text") {
        MediaRowSample()
            .dynamicTypeSize(.accessibility5)
    }
#endif
