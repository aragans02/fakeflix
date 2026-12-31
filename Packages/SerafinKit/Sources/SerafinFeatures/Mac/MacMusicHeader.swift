#if targetEnvironment(macCatalyst)
    import SerafinDesign
    import SwiftUI

    /// The top of an album's, playlist's or mix's page on the Mac: the cover beside its name in large type, over the
    /// buttons that play it.
    struct MacMusicHeader<Cover: View, Details: View, Buttons: View>: View {
        /// What it is, such as Album.
        let kind: String
        let title: String
        @ViewBuilder let cover: Cover
        @ViewBuilder let details: Details
        @ViewBuilder let buttons: Buttons

        var body: some View {
            VStack(alignment: .leading, spacing: Spacing.large) {
                HStack(alignment: .bottom, spacing: Spacing.large) {
                    cover
                        .frame(width: 208, height: 208)
                        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                    VStack(alignment: .leading, spacing: Spacing.xSmall) {
                        Text(kind).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                        Text(title)
                            .font(.system(size: 52, weight: .heavy))
                            .lineLimit(2)
                            .minimumScaleFactor(0.45)
                            .accessibilityAddTraits(.isHeader)
                        details
                            .font(.system(size: 14, weight: .medium))
                    }
                }
                buttons
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Spacing.medium)
            .macListRow(margin: Spacing.panel)
        }
    }

    extension View {
        /// A list's row without its line or background, inset by `margin`.
        func macListRow(margin: CGFloat) -> some View {
            listRowInsets(EdgeInsets(top: 0, leading: margin, bottom: 0, trailing: margin))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
    }

    /// Shades a song's row under the pointer, and says whether the pointer is there.
    struct MacSongRowStyle: ViewModifier {
        @Binding var isPointerInside: Bool

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, Spacing.xSmall)
                .background(
                    .primary.opacity(isPointerInside ? 0.08 : 0), in: .rect(cornerRadius: 8, style: .continuous)
                )
                .contentShape(.rect)
                .onHover { isPointerInside = $0 }
        }
    }
#endif
