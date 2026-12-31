#if targetEnvironment(macCatalyst)
    import SwiftUI

    extension View {
        /// Draws a button's or menu's label as one of the Mac's capsules: grey, stronger under the pointer, and filled
        /// in the text's colour while it's chosen, as on Fakeflix for TV. The button itself takes the plain style.
        ///
        /// - Parameter isSelected: Whether what it turns on is on.
        public func macChip(isSelected: Bool = false) -> some View {
            modifier(MacChip(isSelected: isSelected))
        }
    }

    private struct MacChip: ViewModifier {
        let isSelected: Bool
        @State private var isPointerInside = false

        func body(content: Content) -> some View {
            content
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? Color.background : Color.primary)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(
                    .primary.opacity(isSelected ? (isPointerInside ? 0.85 : 1) : (isPointerInside ? 0.22 : 0.12)),
                    in: .capsule
                )
                .contentShape(.capsule)
                .animation(.easeOut(duration: 0.12), value: isPointerInside)
                .onHover { isPointerInside = $0 }
        }
    }
#endif
