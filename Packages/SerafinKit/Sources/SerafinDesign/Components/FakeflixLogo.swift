import SwiftUI

/// Fakeflix's origami F, for the welcome screen and Home's toolbar.
public struct FakeflixLogo: View {
    private let height: CGFloat

    /// Creates the logo `height` points tall.
    public init(height: CGFloat) {
        self.height = height
    }

    public var body: some View {
        Image("FakeflixLogo", bundle: .module)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(height: height)
            .accessibilityLabel(Text(verbatim: "Fakeflix"))
    }
}

#if DEBUG
    #Preview("Light") {
        FakeflixLogo(height: 120)
    }

    #Preview("Dark") {
        FakeflixLogo(height: 120)
            .preferredColorScheme(.dark)
    }

    #Preview("Largest text") {
        FakeflixLogo(height: 120)
            .dynamicTypeSize(.accessibility5)
    }
#endif
