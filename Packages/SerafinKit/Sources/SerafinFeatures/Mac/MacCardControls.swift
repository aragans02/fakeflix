#if targetEnvironment(macCatalyst)
    import SerafinCore
    import SerafinDesign
    import SerafinPlayback
    import SwiftUI

    /// What the Mac adds to a film, show or episode's card. At rest, how many episodes are left to watch and what it's
    /// rated. Under the pointer, the card grows, ringed in white as focus is on Fakeflix for TV, with buttons to play
    /// it, mark it watched, favourite it and open the rest of its menu. When the pointer rests there, a silent preview
    /// plays in it.
    struct MacCardControls: ViewModifier {
        /// Settings' switch for the previews.
        static let previewsKey = "macPlaysPreviews"

        let item: MediaItem
        let aspectRatio: CGFloat
        /// Whether the card shows its rating, as posters do.
        var showsRating = true
        @State private var isPointerInside = false
        @State private var preview: MacPreview?
        @AppStorage(MacCardControls.previewsKey) private var playsPreviews = true
        @Environment(AppSession.self) private var session: AppSession?
        @Environment(PlaybackCoordinator.self) private var playback
        @Environment(MediaActions.self) private var actions
        @Environment(\.media) private var media
        @Environment(\.navigate) private var navigate
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var unwatched: Int {
            item.card.isWatched ? 0 : item.source?.userData?.unplayedItemCount ?? 0
        }

        private var rating: Float { showsRating ? item.source?.communityRating ?? 0 : 0 }

        private var canPlay: Bool { item.card.kind != .collection && item.card.kind != .season }

        private var showsPreview: Bool { preview?.isReady == true }

        func body(content: Content) -> some View {
            content
                .environment(\.cardRaisesUnderPointer, false)
                .overlay(alignment: .top) {
                    Color.clear
                        .aspectRatio(aspectRatio, contentMode: .fit)
                        .overlay { if isPointerInside { controls } }
                        .overlay(alignment: .topTrailing) {
                            if unwatched > 0, !isPointerInside { badge }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if rating > 0, !isPointerInside, !item.card.isInProgress { score }
                        }
                }
                .scaleEffect(isPointerInside && !reduceMotion ? 1.05 : 1)
                .shadow(color: .black.opacity(isPointerInside ? 0.6 : 0), radius: 18, y: 10)
                .zIndex(isPointerInside ? 1 : 0)
                .animation(
                    reduceMotion ? nil : .timingCurve(0.2, 0.7, 0.2, 1, duration: 0.2), value: isPointerInside
                )
                .onHover { isPointerInside = $0 }
                .task(id: isPointerInside) { await previewWhileResting() }
                .onChange(of: playback.isPlayerPresented) { _, isPresented in
                    if isPresented { endPreview() }
                }
                .onDisappear {
                    isPointerInside = false
                    endPreview()
                }
        }

        // MARK: - Preview

        /// Starts the preview once the pointer has stayed for a moment, so passing over a row starts nothing.
        private func previewWhileResting() async {
            endPreview()
            guard isPointerInside, canPlay, playsPreviews, !reduceMotion, !item.isSaved, !playback.isPlayerPresented
            else { return }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            var shown = item
            if item.card.kind == .series {
                guard let episode = try? await media.playable(ofSeries: item.id) else { return }
                shown = episode
            }
            guard !Task.isCancelled, let source = shown.source else { return }
            preview = session?.macPlayer?.preview(of: source)
        }

        private func endPreview() {
            preview?.stop()
            preview = nil
        }

        // MARK: - At rest

        private var badge: some View {
            Text(verbatim: unwatched > 99 ? "99+" : String(unwatched))
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .frame(minWidth: 26, minHeight: 24)
                .background(Color(white: 0.95), in: .rect(cornerRadius: 8, style: .continuous))
                .padding(Spacing.xSmall)
                .allowsHitTesting(false)
                .accessibilityLabel(
                    String(
                        localized: "\(unwatched) unwatched", bundle: .module,
                        comment: "Spoken count of a show's episodes left to watch."))
        }

        private var score: some View {
            HStack(spacing: 3) {
                Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow)
                Text(Double(rating), format: .number.precision(.fractionLength(1)))
                    .font(.system(size: 12, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 6)
            .frame(height: 22)
            .background(.black.opacity(0.78), in: .rect(cornerRadius: 6, style: .continuous))
            .padding(Spacing.xSmall)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
        }

        // MARK: - Under the pointer

        private var controls: some View {
            ZStack {
                // The picture still opens the title: only the buttons take clicks.
                ZStack {
                    if let preview {
                        MacPreviewView(preview).opacity(preview.isReady ? 1 : 0)
                    }
                    LinearGradient(
                        colors: [.black.opacity(showsPreview ? 0 : 0.35), .black.opacity(0.75)], startPoint: .center,
                        endPoint: .bottom)
                }
                .clipShape(.rounded(.small))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.small.rawValue, style: .continuous)
                        .strokeBorder(.primary, lineWidth: 3)
                }
                .allowsHitTesting(false)
                if canPlay, !showsPreview {
                    Button(action: play) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(.white, in: .circle)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.card)
                    .pointerLift()
                    .help(playLabel)
                    .accessibilityLabel(playLabel)
                }
                HStack(spacing: 0) {
                    if canPlay, showsPreview {
                        MacCardButton(symbol: "play.fill", label: playLabel, action: play)
                    }
                    MacCardButton(symbol: "checkmark", isOn: item.card.isWatched, label: watchedLabel) {
                        Task { await actions.setPlayed(!item.card.isWatched, for: item, in: media) }
                    }
                    MacCardButton(
                        symbol: item.card.isFavourite ? "heart.fill" : "heart", isOn: item.card.isFavourite,
                        label: LibraryShortcut.favourites.title
                    ) {
                        Task { await actions.setFavourite(!item.card.isFavourite, for: item, in: media) }
                    }
                    Spacer(minLength: 0)
                    Menu {
                        CardMenuItems(item: item, tapPlays: item.card.kind == .episode)
                    } label: {
                        MacCardButton.Symbol(name: "ellipsis", isOn: false)
                    }
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .accessibilityLabel(
                        String(localized: "More", bundle: .module, comment: "Button that shows more choices."))
                }
                .padding(6)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }

        private func play() {
            endPreview()
            MacPlay.start(item, playback: playback, media: media) { navigate(item.route) }
        }

        private var playLabel: String {
            String(localized: "Play", bundle: .module, comment: "Button that starts playback.")
        }

        private var watchedLabel: String {
            item.card.isWatched
                ? String(
                    localized: "Mark as Unwatched", bundle: .module,
                    comment: "Button and menu item that marks an item not watched.")
                : String(
                    localized: "Mark as Watched", bundle: .module,
                    comment: "Button and menu item that marks an item watched.")
        }
    }

    /// One of the small buttons along the bottom of a card under the pointer.
    private struct MacCardButton: View {
        let symbol: String
        var isOn = false
        let label: String
        let action: () -> Void

        var body: some View {
            Button(action: action) { Symbol(name: symbol, isOn: isOn) }
                .buttonStyle(.plain)
                .help(label)
                .accessibilityLabel(label)
        }

        /// The button's symbol, on a disc while the pointer is over it.
        struct Symbol: View {
            let name: String
            let isOn: Bool
            @State private var isPointerInside = false

            var body: some View {
                Image(systemName: name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.red) : AnyShapeStyle(.white))
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(isPointerInside ? 0.28 : 0), in: .circle)
                    .contentShape(.circle)
                    .onHover { isPointerInside = $0 }
            }
        }
    }

    extension View {
        /// Adds the Mac's badges, buttons and preview to a card.
        func macCardControls(_ item: MediaItem, aspectRatio: CGFloat, showsRating: Bool = true) -> some View {
            modifier(MacCardControls(item: item, aspectRatio: aspectRatio, showsRating: showsRating))
        }
    }
#endif
