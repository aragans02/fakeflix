import SwiftUI

/// One tile's part of a beam of light that crosses the whole row, widening as it goes.
public struct BeamTile: View {
    private let start: BeamColours.Start
    private let theme: Color
    private let column: Int
    private let columns: Int
    private let spacing: CGFloat
    @Environment(\.self) private var environment

    /// Creates a tile's part.
    ///
    /// - Parameters:
    ///   - start: Where the beam's colours begin.
    ///   - theme: The theme colour, which they end in.
    ///   - column: Which tile of the row it is, from 0.
    ///   - columns: How many tiles the row has.
    ///   - spacing: The space between tiles.
    public init(
        _ start: BeamColours.Start, theme: Color, column: Int = 0, of columns: Int = 1, spacing: CGFloat = 0
    ) {
        self.start = start
        self.theme = theme
        self.column = column
        self.columns = columns
        self.spacing = spacing
    }

    public var body: some View {
        let isDark = environment.colorScheme == .dark
        let colours = BeamColours(start, theme: theme.resolve(in: environment)).colours
        Canvas { context, size in
            let row = size.width * CGFloat(columns) + spacing * CGFloat(columns - 1)
            context.translateBy(x: -(size.width + spacing) * CGFloat(column), y: 0)
            let light = GraphicsContext.Shading.linearGradient(
                Gradient(colors: colours), startPoint: .zero, endPoint: CGPoint(x: row, y: 0))
            let whole = Path(CGRect(x: 0, y: 0, width: row, height: size.height))
            context.fill(whole, with: isDark ? .color(Color(white: 0.05)) : light)
            context.opacity = isDark ? 0.3 : 0.42
            context.fill(whole, with: isDark ? light : .color(.black))
            // From dim and wide to bright and narrow, all from one point to the left of the row.
            for (top, bottom, strength) in [(-0.7, 2.6, isDark ? 0.34 : 0.3), (-0.15, 1.7, 0.5), (0.34, 0.9, 1)] {
                context.opacity = strength
                var beam = Path()
                beam.move(to: CGPoint(x: -0.68 * row, y: 1.03 * size.height))
                beam.addLine(to: CGPoint(x: row, y: top * size.height))
                beam.addLine(to: CGPoint(x: row, y: bottom * size.height))
                beam.closeSubpath()
                context.fill(beam, with: light)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview("Dark") {
    BeamPreview().preferredColorScheme(.dark)
}

#Preview("Light") {
    BeamPreview().preferredColorScheme(.light)
}

private struct BeamPreview: View {
    var body: some View {
        VStack {
            ForEach(Accent.allCases) { accent in
                HStack(spacing: Spacing.small) {
                    ForEach(0..<6, id: \.self) {
                        BeamTile(.logo, theme: accent.color, column: $0, of: 6, spacing: Spacing.small)
                    }
                }
                .frame(height: 44)
            }
        }
        .padding()
    }
}
