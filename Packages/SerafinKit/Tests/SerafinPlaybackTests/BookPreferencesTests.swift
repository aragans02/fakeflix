import Foundation
import JellyfinAPI
import SerafinCore
import Testing

@testable import SerafinPlayback

/// How far a book goes back after a pause, and which speeds are offered. One at a time: they share the settings.
@Suite(.serialized) struct BookPreferencesTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    /// Runs `body` with these settings, then puts back what was there.
    private func with(_ settings: [String: Any?], _ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let before = settings.keys.map { ($0, defaults.object(forKey: $0)) }
        for (key, value) in settings { defaults.set(value, forKey: key) }
        defer { for (key, value) in before { defaults.set(value, forKey: key) } }
        try body()
    }

    @Test func aBookGoesBackAfterALongPauseOrAnInterruption() {
        with([BookPreferences.smartRewindKey: 30, BookPreferences.interruptionRewindKey: 10]) {
            let short = now.addingTimeInterval(-599)
            let long = now.addingTimeInterval(-600)
            #expect(BookPreferences.rewind(pausedAt: short, interrupted: false, now: now) == .zero)
            #expect(BookPreferences.rewind(pausedAt: long, interrupted: false, now: now) == .seconds(30))
            #expect(BookPreferences.rewind(pausedAt: short, interrupted: true, now: now) == .seconds(10))
            #expect(BookPreferences.rewind(pausedAt: long, interrupted: true, now: now) == .seconds(30))
            #expect(BookPreferences.rewind(pausedAt: nil, interrupted: false, now: now) == .zero)
        }
    }

    @Test func offMeansNotAtAll() {
        with([BookPreferences.smartRewindKey: 0, BookPreferences.interruptionRewindKey: 0]) {
            #expect(BookPreferences.rewind(pausedAt: .distantPast, interrupted: true, now: now) == .zero)
        }
        with([BookPreferences.smartRewindKey: nil, BookPreferences.interruptionRewindKey: nil]) {
            #expect(BookPreferences.smartRewindSeconds == 15 && BookPreferences.interruptionRewindSeconds == 15)
        }
    }

    @Test @MainActor func goingBackCarriesIntoThePartBefore() {
        let parts = (1...2).map { BaseItemDto(id: "\($0)", runTimeTicks: 1000 * Ticks.perSecond) }
        let within = AudioEngine.back(.seconds(15), from: .seconds(40), inPart: 1, of: parts)
        #expect(within.part == 1 && within.position == .seconds(25))
        let before = AudioEngine.back(.seconds(15), from: .seconds(5), inPart: 1, of: parts)
        #expect(before.part == 0 && before.position == .seconds(990))
        let first = AudioEngine.back(.seconds(15), from: .seconds(5), inPart: 0, of: parts)
        #expect(first.part == 0 && first.position == .zero)
    }

    @Test func speedsAreKeptInOrderWithoutRepeats() {
        with([BookPreferences.ratesKey: nil]) {
            #expect(BookPreferences.rates == BookPreferences.defaultRates)
            BookPreferences.rates = [2, 1, 1.35, 1]
            #expect(BookPreferences.rates == [1, 1.35, 2])
        }
        with([BookPreferences.ratesKey: "nonsense,99"]) {
            #expect(BookPreferences.rates == BookPreferences.defaultRates)
        }
    }

    @Test func aTypedSpeedIsReadWithAPointOrAComma() {
        #expect(BookPreferences.rate(from: "1.35") == 1.35)
        #expect(BookPreferences.rate(from: " 1,1 ") == 1.1)
        #expect(BookPreferences.rate(from: "0.2") == nil)
        #expect(BookPreferences.rate(from: "fast") == nil)
        #expect(BookPreferences.rate(from: "nan") == nil)
    }

    @Test func aPlaceSavedBeforeThisStillReads() throws {
        let old = Data(#"{"itemID":"a","ticks":5,"saved":0}"#.utf8)
        #expect(try JSONDecoder().decode(BookPositions.Position.self, from: old).heard == nil)
    }
}
