// Without CoreGraphics, `#expect` can't match the CGFloat argument, and drops the answer it should be checking.
import CoreGraphics
import JellyfinAPI
import Testing

@testable import SerafinFeatures

@Suite struct AudioCoverTests {
    @Test(arguments: [BaseItemKind.audio, .musicAlbum, .playlist, .musicArtist])
    func musicFillsTheSquareWhateverThePicturesShape(_ type: BaseItemKind) {
        for shape in [CoverShape.square, .own, .filled] {
            #expect(!shape.fitting(BaseItemDto(type: type)).showsWhole(aspectRatio: 16 / 9))
        }
    }

    @Test func aBooksCoverKeepsItsShape() {
        let book = BaseItemDto(type: .audioBook)
        #expect(CoverShape.own.fitting(book).showsWhole(aspectRatio: 2 / 3))
        #expect(CoverShape.square.fitting(book).showsWhole(aspectRatio: 2 / 3))
        #expect(!CoverShape.square.fitting(book).showsWhole(aspectRatio: 1))
    }
}
