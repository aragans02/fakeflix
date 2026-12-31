import SwiftUI

/// The press effect for cards: a gentle scale down while pressed.
///
/// Apply it to the `Button` or `NavigationLink` that wraps a ``PosterCard`` or ``LandscapeCard``. The scale is
/// small, so it stays under Reduce Motion, but the spring gives way to ``Motion/reduced``.
public struct CardButtonStyle: ButtonStyle {
    /// Creates the card button style.
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .serafinAnimation(value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == CardButtonStyle {
    /// Fakeflix's card press effect: a gentle scale down while pressed.
    public static var card: CardButtonStyle { CardButtonStyle() }
}

/// Where the player grows from when a card starts playback, rather than opening the item's screen: an episode on its
/// show's page, or in Continue Watching and Next Up.
public enum CardPlayZoom {
    /// The ID under which the artwork of the card showing `cardID` is the source of the player's zoom.
    public static func id(for cardID: String) -> String {
        "card-play-\(cardID)"
    }
}

/// A card's artwork at a fixed aspect ratio, with the progress bar and played badge drawn over it.
struct CardArtwork: View {
    let card: MediaCard
    let image: Image?
    let aspectRatio: CGFloat
    var showsPlayedBadge = true

    var body: some View {
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let image {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    ArtworkPlaceholder(kind: card.kind)
                }
            }
            .overlay(alignment: .bottom) {
                if card.isInProgress {
                    CardProgressBar(progress: card.progress)
                        .padding(.horizontal, Spacing.xSmall)
                        .padding(.bottom, Spacing.xSmall)
                        .padding(.top, Spacing.large)
                        .background {
                            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                        }
                }
            }
            .overlay(alignment: .topTrailing) {
                if card.isWatched, showsPlayedBadge {
                    PlayedBadge()
                        .padding(Spacing.xSmall)
                }
            }
            .clipShape(.rounded(.small))
    }
}

/// What a card shows while its artwork loads, or when there is none.
struct ArtworkPlaceholder: View {
    let kind: MediaCard.Kind

    var body: some View {
        Rectangle()
            .fill(.surface)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: 24))
                    .foregroundStyle(.textSecondary)
            }
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch kind {
        case .movie: "film"
        case .collection: "rectangle.stack"
        case .series, .season, .episode: "tv"
        }
    }
}

/// The thin bar along the bottom of a card's artwork that shows how much has been watched.
struct CardProgressBar: View {
    let progress: Double

    var body: some View {
        Capsule()
            .fill(.white.opacity(0.35))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(.white)
                        .frame(width: max(proxy.size.height, proxy.size.width * progress))
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
    }
}

/// The checkmark in the corner of a played item's artwork.
struct PlayedBadge: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(.black.opacity(0.55), in: .circle)
            .accessibilityHidden(true)
    }
}

/// The mark for a download, as tall as a caption: an arrow in a filled circle once it's saved, or while it's on its
/// way, a ring that fills as it arrives, dashed while how much has arrived isn't known, as while it waits its turn.
struct DownloadGlyph: View {
    let mark: DownloadMark
    @ScaledMetric(relativeTo: .caption) private var side = 12.0

    var body: some View {
        Group {
            switch mark {
            case .downloaded:
                Image(systemName: "arrow.down.circle.fill")
                    .resizable()
                    .scaledToFit()
            case .downloading(let fraction?):
                ZStack {
                    Circle()
                        .stroke(.textSecondary.opacity(0.35), lineWidth: 1.5)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(.textSecondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(0.75)
            case .downloading(nil):
                Circle()
                    .stroke(.textSecondary, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
                    .padding(0.75)
            }
        }
        .frame(width: side, height: side)
        .foregroundStyle(.textSecondary)
        .accessibilityHidden(true)
    }
}

/// Highlights a plain button under an iPad pointer, the way system buttons respond. Other platforms have no hover
/// effect.
struct PointerHighlight: ViewModifier {
    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
            content.modifier(PointerShade())
        #elseif os(iOS)
            content.hoverEffect(.highlight)
        #else
            content
        #endif
    }
}

/// Lets a card's title run to more lines at accessibility text sizes, where a long word no longer fits on one line
/// and two lines would cut the title off.
struct CardTitleLines: ViewModifier {
    let standard: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.lineLimit(dynamicTypeSize.isAccessibilitySize ? standard + 2 : standard)
    }
}

extension View {
    /// Lifts something that opens or plays under a pointer, on iPad and the Mac.
    public func pointerLift() -> some View {
        #if targetEnvironment(macCatalyst)
            modifier(PointerGrowth())
        #elseif os(iOS)
            hoverEffect(.lift)
        #else
            self
        #endif
    }

    /// Rings a card's artwork in white under the Mac's pointer, and lifts it under an iPad's.
    public func cardHoverEffect() -> some View {
        #if targetEnvironment(macCatalyst)
            modifier(PointerRing())
        #elseif os(iOS)
            contentShape(.hoverEffect, .rounded(.small))
                .hoverEffect(.lift)
        #else
            self
        #endif
    }

    /// Marks the artwork as the source of a zoom navigation transition when a namespace is given.
    func cardZoomSource(id: String, in namespace: Namespace.ID?) -> some View {
        modifier(CardZoomSource(id: id, namespace: namespace))
    }

    /// Attaches `menu` as a context menu whose preview is a larger copy of the artwork, unless the menu is empty.
    func cardContextMenu<Menu: View, Preview: View>(
        _ menu: Menu,
        @ViewBuilder preview: () -> Preview
    ) -> some View {
        modifier(CardContextMenu(menu: menu, preview: preview()))
    }
}

extension EnvironmentValues {
    /// Whether a card's artwork grows and is ringed under the Mac's pointer. A screen that does that for the whole card
    /// turns it off.
    @Entry public var cardRaisesUnderPointer = true
}

#if targetEnvironment(macCatalyst)
    /// Shades a plain button under the pointer, as the buttons in a Mac's toolbar are.
    private struct PointerShade: ViewModifier {
        @State private var isPointerInside = false

        func body(content: Content) -> some View {
            content
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.primary.opacity(isPointerInside ? 0.12 : 0))
                        .padding(.horizontal, -8)
                        .padding(.vertical, -4)
                }
                .animation(.easeOut(duration: 0.12), value: isPointerInside)
                .onHover { isPointerInside = $0 }
        }
    }

    /// Grows and brightens a button or cover of any shape under the pointer.
    private struct PointerGrowth: ViewModifier {
        @State private var isPointerInside = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            content
                .brightness(isPointerInside ? 0.08 : 0)
                .scaleEffect(isPointerInside && !reduceMotion ? 1.04 : 1)
                .animation(
                    reduceMotion ? nil : .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.2), value: isPointerInside
                )
                .onHover { isPointerInside = $0 }
        }
    }

    /// Grows the artwork under the pointer and rings it in white, as focus does on Fakeflix for TV.
    private struct PointerRing: ViewModifier {
        @State private var isPointerInside = false
        @Environment(\.cardRaisesUnderPointer) private var isOn
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            let isRaised = isOn && isPointerInside
            content
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.small.rawValue, style: .continuous)
                        .strokeBorder(.primary, lineWidth: 3)
                        .opacity(isRaised ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .scaleEffect(isRaised && !reduceMotion ? 1.04 : 1)
                .shadow(color: .black.opacity(isRaised ? 0.6 : 0), radius: 18, y: 10)
                .animation(reduceMotion ? nil : .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.2), value: isRaised)
                .onHover { isPointerInside = $0 }
        }
    }
#endif

private struct CardZoomSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        // Whether a namespace is given never changes for a given card, so this branch keeps a stable identity.
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace) { source in
                source.clipShape(.rounded(.small))
            }
        } else {
            content
        }
    }
}

private struct CardContextMenu<Menu: View, Preview: View>: ViewModifier {
    let menu: Menu
    let preview: Preview

    func body(content: Content) -> some View {
        // The menu type never changes for a given card, so this branch keeps a stable identity.
        if Menu.self == EmptyView.self {
            content
        } else {
            content.contextMenu {
                menu
            } preview: {
                preview
            }
        }
    }
}
