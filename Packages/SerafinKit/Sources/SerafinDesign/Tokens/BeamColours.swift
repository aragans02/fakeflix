import SwiftUI

/// The colours of a beam of light that crosses a row of tiles and ends in the theme colour.
///
/// The way between them goes round the colour wheel rather than through grey, and each is dark enough for white words.
public struct BeamColours: Equatable, Sendable {
    /// Where a beam begins.
    public enum Start: Sendable {
        /// The red of Fakeflix's logo.
        case logo
        /// A colour beside the theme colour on the colour wheel.
        case neighbour
    }

    /// The most light a colour gives off, so white words stay readable on it.
    static let maximumLuminance = 0.2

    let start: RGB
    let middle: RGB
    let end: RGB

    /// The colours, from the first tile to the last.
    var colours: [Color] {
        [start, middle, end].map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) }
    }

    /// Chooses the colours for a theme colour, resolved for the appearance it's shown in.
    init(_ start: Start, theme: Color.Resolved) {
        self.init(start, theme: RGB(theme))
    }

    init(_ start: Start, theme: RGB) {
        let logo = RGB(red: 0.898, green: 0.204, blue: 0.169)
        let first: RGB
        if start == .logo, theme.saturation < 0.15 || Self.distance(logo.hue, theme.hue) > 0.09 {
            first = logo
        } else if start == .logo {
            // A theme that's red already would make the whole row one colour.
            first = RGB(hue: 0.735, saturation: 0.72, brightness: 0.92)
        } else if theme.saturation < 0.15 {
            first = theme.scaled(by: 0.55)
        } else {
            // Blue and violet pair with each other, and reds and oranges with pink. The rest turn away from yellow,
            // which looks muddy when it's dark.
            let turn = theme.hue < 0.2 || theme.hue > 0.66 ? -0.13 : 0.14
            first = RGB(
                hue: theme.hue + turn, saturation: max(theme.saturation, 0.7),
                brightness: max(theme.brightness, 0.75))
        }
        self.start = Self.readable(first)
        middle = Self.readable(Self.between(first, theme))
        end = Self.readable(theme)
    }

    /// The colour halfway round the shorter side of the colour wheel.
    private static func between(_ first: RGB, _ second: RGB) -> RGB {
        guard first.saturation >= 0.15, second.saturation >= 0.15 else {
            return RGB(
                red: (first.red + second.red) / 2, green: (first.green + second.green) / 2,
                blue: (first.blue + second.blue) / 2)
        }
        var step = second.hue - first.hue
        if step > 0.5 { step -= 1 }
        if step < -0.5 { step += 1 }
        return RGB(
            hue: first.hue + step / 2, saturation: (first.saturation + second.saturation) / 2,
            brightness: (first.brightness + second.brightness) / 2)
    }

    private static func distance(_ first: Double, _ second: Double) -> Double {
        let gap = abs(first - second)
        return min(gap, 1 - gap)
    }

    private static func readable(_ colour: RGB) -> RGB {
        colour.clampingLuminance(to: 0...maximumLuminance)
    }
}

extension RGB {
    fileprivate init(_ colour: Color.Resolved) {
        func component(_ value: Float) -> Double { min(max(Double(value), 0), 1) }
        self.init(red: component(colour.red), green: component(colour.green), blue: component(colour.blue))
    }
}
