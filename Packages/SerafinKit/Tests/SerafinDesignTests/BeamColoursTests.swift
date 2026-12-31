import Testing

@testable import SerafinDesign

struct BeamColoursTests {
    private static let blue = RGB(red: 0.075, green: 0.443, blue: 0.918)

    @Test func theLogosBeamGoesFromRedThroughPurpleToTheTheme() {
        let beam = BeamColours(.logo, theme: Self.blue)
        #expect(beam.start.hue < 0.03 || beam.start.hue > 0.97)
        #expect((0.7...0.9).contains(beam.middle.hue))
        #expect(abs(beam.end.hue - Self.blue.hue) < 0.01)
    }

    @Test func aRedThemeStillGetsTwoColours() {
        let red = RGB(red: 0.8, green: 0.2, blue: 0.16)
        let beam = BeamColours(.logo, theme: red)
        #expect((0.7...0.78).contains(beam.start.hue))
    }

    @Test func theThemesBeamStartsBesideIt() {
        let beam = BeamColours(.neighbour, theme: Self.blue)
        #expect((0.7...0.78).contains(beam.start.hue))
    }

    @Test func aVioletThemesBeamStartsInBlue() {
        let beam = BeamColours(.neighbour, theme: RGB(red: 0.47, green: 0.36, blue: 0.9))
        #expect((0.52...0.62).contains(beam.start.hue))
    }

    @Test func aGreyThemeStaysGrey() {
        let beam = BeamColours(.neighbour, theme: RGB(red: 0.45, green: 0.45, blue: 0.45))
        #expect(beam.start.saturation < 0.01)
        #expect(beam.start.brightness < beam.end.brightness)
    }

    @Test(arguments: [BeamColours.Start.logo, .neighbour])
    func whiteWordsAreReadableOnEveryColour(start: BeamColours.Start) {
        for step in 0..<36 {
            let theme = RGB(hue: Double(step) / 36, saturation: 0.9, brightness: 0.9)
            let beam = BeamColours(start, theme: theme)
            for colour in [beam.start, beam.middle, beam.end] {
                #expect(colour.contrastRatio(with: RGB(red: 1, green: 1, blue: 1)) >= 4)
            }
        }
    }
}
