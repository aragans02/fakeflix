import SwiftUI

extension View {
    /// Keeps symbols and text white over a video, whatever the app's accent.
    ///
    /// On the Mac a tint fills a glass button instead of colouring its symbol, so white would hide the glass there.
    /// The symbols take their white from the foreground style, and the buttons go without a tint.
    @ViewBuilder func overVideoTint() -> some View {
        #if targetEnvironment(macCatalyst)
            foregroundStyle(.white)
                .tint(Color?.none)
        #else
            tint(.white)
        #endif
    }
}
