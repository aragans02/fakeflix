import SwiftUI

extension EnvironmentValues {
    /// The colour under the theme's wash: the page's own, or a panel's.
    @Entry public var themeBase = Color.background
}

/// A page background with a faint wash of the theme colour from the top, when Settings asks for one.
public struct ThemeBackground: View {
    @Environment(\.accent) private var accent
    @Environment(\.themeBackgrounds) private var isOn
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeBase) private var base

    public init() {}

    /// How strong the wash is at the very top: a little stronger in dark appearance, where it's harder to see.
    var strength: Double { scheme == .dark ? 0.28 : 0.18 }

    public var body: some View {
        ZStack {
            base
            if isOn {
                LinearGradient(
                    stops: [
                        .init(color: accent.opacity(strength), location: 0),
                        .init(color: accent.opacity(strength * 0.35), location: 0.35),
                        .init(color: .clear, location: 0.7),
                    ], startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
    }
}

/// The colour of the theme background's top edge, for bars that sit there and should blend in.
public struct ThemeTopColour: View {
    @Environment(\.accent) private var accent
    @Environment(\.themeBackgrounds) private var isOn
    @Environment(\.colorScheme) private var scheme
    @Environment(\.themeBase) private var base

    public init() {}

    public var body: some View {
        ZStack {
            base
            if isOn { accent.opacity(scheme == .dark ? 0.26 : 0.17) }
        }
        .ignoresSafeArea(edges: .top)
    }
}

extension View {
    /// Puts the theme background behind a page, lists and forms included.
    public func themeBackground() -> some View {
        modifier(ThemeBackgroundModifier())
    }
}

private struct ThemeBackgroundModifier: ViewModifier {
    @Environment(\.themeBackgrounds) private var isOn

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(isOn ? .hidden : .automatic)
            .background { if isOn { ThemeBackground() } }
    }
}

#Preview("Light") {
    List { Text("Row") }.themeBackground().environment(\.accent, .orange)
}

#Preview("Dark") {
    List { Text("Row") }.themeBackground().environment(\.accent, .orange).preferredColorScheme(.dark)
}
