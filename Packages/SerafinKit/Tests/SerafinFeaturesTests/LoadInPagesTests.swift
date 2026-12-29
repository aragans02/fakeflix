import Foundation
import JellyfinAPI
import Testing

@testable import SerafinFeatures

@Suite @MainActor struct LoadInPagesTests {
    private nonisolated static let page = [BaseItemDto(id: "1")]
    private nonisolated static let whole = [BaseItemDto(id: "1"), BaseItemDto(id: "2")]

    @Test func theFirstPageShowsWhileTheWholeListIsOnItsWay() async throws {
        var shown: [Int] = []
        try await loadInPages(
            first: { Self.page },
            all: {
                try await Task.sleep(for: .seconds(1))
                return Self.whole
            }, patience: .milliseconds(20)
        ) { shown.append($0.count) }
        #expect(shown == [1, 2])
    }

    @Test func aListAlreadyOnTheDeviceShowsAtOnce() async throws {
        var shown: [Int] = []
        try await loadInPages(first: { Self.page }, all: { Self.whole }, patience: .seconds(5)) {
            shown.append($0.count)
        }
        #expect(shown == [2])
    }

    @Test func aListOnScreenIsNotCutToItsFirstPage() async throws {
        var shown: [Int] = []
        try await loadInPages(
            first: { Self.page },
            all: {
                try await Task.sleep(for: .milliseconds(100))
                return Self.whole
            }, hasList: true, patience: .milliseconds(10)
        ) { shown.append($0.count) }
        #expect(shown == [2])
    }
}
