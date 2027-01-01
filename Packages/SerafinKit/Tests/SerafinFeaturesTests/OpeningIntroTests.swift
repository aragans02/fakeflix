import AVFAudio
import SerafinDesign
import Testing

@testable import SerafinFeatures

@Suite("Opening sound")
struct OpeningIntroTests {
    @Test("The sound comes with the app and ends with the animation")
    func soundIsThere() throws {
        let file = try AVAudioFile(forReading: #require(OpeningIntro.sound))
        let seconds = Double(file.length) / file.fileFormat.sampleRate
        #expect(seconds > RibbonIntro.Beat.leave && seconds <= RibbonIntro.Beat.end)
    }
}
