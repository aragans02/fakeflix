#if targetEnvironment(macCatalyst)
    import SerafinDesign
    import SwiftUI

    /// A title's scores, and when a film started now would end, under its page's logo.
    struct MacHeroRatings: View {
        let item: MediaItem

        var body: some View {
            HStack(spacing: Spacing.medium) {
                if let score = item.source?.communityRating, score > 0 {
                    Label {
                        Text(Double(score), format: .number.precision(.fractionLength(1)))
                    } icon: {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                    }
                }
                if let critics = item.source?.criticRating, critics > 0 {
                    Text(verbatim: "🍅 \(Int(critics))%")
                        .accessibilityLabel(
                            String(
                                localized: "\(Int(critics)) per cent from critics", bundle: .module,
                                comment: "Spoken critics' score."))
                }
                if item.card.kind == .movie, let runtime = item.card.runtime {
                    let end = Date.now.addingTimeInterval(Double(runtime.components.seconds) * (1 - item.card.progress))
                    Text(
                        "Ends at \(end, format: .dateTime.hour().minute())", bundle: .module,
                        comment: "When a film started now would finish.")
                }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white.opacity(0.9))
        }
    }

    /// The buttons beside Play on a title's page: its trailer, marking it watched, and favouriting it.
    struct MacHeroActions: View {
        let item: MediaItem
        @State private var showsTrailer = false
        @Environment(\.media) private var media
        @Environment(MediaActions.self) private var actions

        var body: some View {
            HStack(spacing: Spacing.small) {
                if let trailer = item.source?.youTubeTrailer {
                    MacRoundButton(
                        symbol: "film", label: String(localized: "Trailer", bundle: .module, comment: "Button.")
                    ) { showsTrailer = true }
                    .fullScreenCover(isPresented: $showsTrailer) {
                        MacTrailerScreen(video: trailer, itemID: item.id)
                    }
                }
                MacRoundButton(
                    symbol: "checkmark",
                    label: item.card.isWatched
                        ? String(
                            localized: "Mark as Unwatched", bundle: .module,
                            comment: "Button and menu item that marks an item not watched.")
                        : String(
                            localized: "Mark as Watched", bundle: .module,
                            comment: "Button and menu item that marks an item watched."),
                    isOn: item.card.isWatched
                ) { Task { await actions.setPlayed(!item.card.isWatched, for: item, in: media) } }
                if !item.isSaved {
                    MacRoundButton(
                        symbol: item.card.isFavourite ? "heart.fill" : "heart",
                        label: LibraryShortcut.favourites.title, isOn: item.card.isFavourite
                    ) { Task { await actions.setFavourite(!item.card.isFavourite, for: item, in: media) } }
                }
            }
        }
    }

    /// A round glass button over artwork, red while what it does is done.
    struct MacRoundButton: View {
        let symbol: String
        let label: String
        var isOn = false
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.red) : AnyShapeStyle(.white))
                    .frame(width: 46, height: 46)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .pointerLift()
            .help(label)
            .accessibilityLabel(label)
        }
    }
#endif
