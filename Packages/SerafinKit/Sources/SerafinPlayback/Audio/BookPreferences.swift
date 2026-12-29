import Foundation

/// How books play, as chosen in Settings: how far the skip buttons go, how far a book goes back after a pause, whether
/// the scrubber spans the whole book, and which speeds and sleep timers are offered. Kept in `UserDefaults`, read when needed, so a change applies straight away.
public enum BookPreferences {
    public static let skipBackKey = "uk.aragan.fakeflix.books.skipBack"
    public static let skipForwardKey = "uk.aragan.fakeflix.books.skipForward"
    public static let wholeBookScrubberKey = "uk.aragan.fakeflix.books.wholeBookScrubber"
    public static let sleepTimersKey = "uk.aragan.fakeflix.books.sleepTimers"
    public static let keepAwakeKey = "uk.aragan.fakeflix.books.keepAwake"

    public static let interruptionRewindKey = "uk.aragan.fakeflix.books.interruptionRewind"
    public static let smartRewindKey = "uk.aragan.fakeflix.books.smartRewind"
    public static let ratesKey = "uk.aragan.fakeflix.books.rates"

    /// How far a book goes back after an interruption or a long pause until the listener picks, in seconds.
    public static let defaultRewind = 15
    /// How long a pause has to be for Smart Rewind.
    static let longPause: TimeInterval = 10 * 60
    /// The speeds offered until the listener picks their own.
    public static let defaultRates: [Float] = [0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2]
    /// The speeds that can be offered: beyond these, speech is hard to follow.
    public static let rateLimits: ClosedRange<Float> = 0.5...3.5

    /// The skip lengths offered, in seconds.
    public static let skipChoices = [5, 10, 15, 20, 30, 45, 60, 90]
    /// The sleep timers that can be offered, in minutes.
    public static let sleepTimerChoices = [1, 5, 10, 15, 20, 30, 45, 60, 90, 120]
    /// The sleep timers offered until the listener picks their own.
    public static let defaultSleepTimers = [5, 10, 15, 30, 45, 60]

    /// How far Back goes, in seconds.
    public static var skipBackSeconds: Int { seconds(skipBackKey, default: 15) }
    /// How far Forward goes, in seconds.
    public static var skipForwardSeconds: Int { seconds(skipForwardKey, default: 30) }

    /// How far a book goes back after a call or spoken directions interrupt it, in seconds. Zero for not at all.
    public static var interruptionRewindSeconds: Int { rewind(interruptionRewindKey) }
    /// How far a book goes back after a pause of ten minutes or longer, in seconds. Zero for not at all.
    public static var smartRewindSeconds: Int { rewind(smartRewindKey) }

    /// How far a book goes back when it plays again after pausing at `paused`: the longer of what the pause and the
    /// interruption, if there was one, each ask for.
    static func rewind(pausedAt paused: Date?, interrupted: Bool, now: Date = .now) -> Duration {
        let isLong = paused.map { now.timeIntervalSince($0) >= longPause } ?? false
        return .seconds(max(isLong ? smartRewindSeconds : 0, interrupted ? interruptionRewindSeconds : 0))
    }

    /// The speeds offered, slowest first.
    public static var rates: [Float] {
        get {
            guard let stored = UserDefaults.standard.string(forKey: ratesKey) else { return defaultRates }
            let rates = stored.split(separator: ",").compactMap { Float($0) }.filter(rateLimits.contains).sorted()
            return rates.isEmpty ? defaultRates : rates
        }
        set {
            UserDefaults.standard.set(
                Set(newValue).sorted().map { String($0) }.joined(separator: ","), forKey: ratesKey)
        }
    }

    /// The speed typed as `text`, with a point or a comma, to two decimals. Nil when it isn't one that can be offered.
    public static func rate(from text: String) -> Float? {
        let plain = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let typed = Double(plain) else { return nil }
        let rate = Float((typed * 100).rounded() / 100)
        return rateLimits.contains(rate) ? rate : nil
    }

    /// Whether the scrubber spans the whole book rather than the chapter.
    public static var wholeBookScrubber: Bool { UserDefaults.standard.bool(forKey: wholeBookScrubberKey) }

    /// Whether the screen stays on while a book plays.
    public static var keepAwake: Bool { UserDefaults.standard.bool(forKey: keepAwakeKey) }

    /// The sleep timers offered, shortest first.
    public static var sleepTimers: [Int] {
        get {
            guard let stored = UserDefaults.standard.string(forKey: sleepTimersKey) else { return defaultSleepTimers }
            let minutes = stored.split(separator: ",").compactMap { Int($0) }.filter { $0 > 0 }.sorted()
            return minutes.isEmpty ? defaultSleepTimers : minutes
        }
        set {
            UserDefaults.standard.set(newValue.sorted().map(String.init).joined(separator: ","), forKey: sleepTimersKey)
        }
    }

    /// The SF Symbol for a skip of `seconds`, numbered where the system has one.
    public static func symbol(back: Bool, seconds: Int) -> String {
        let numbered: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]
        let base = back ? "gobackward" : "goforward"
        return numbered.contains(seconds) ? "\(base).\(seconds)" : base
    }

    private static func rewind(_ key: String) -> Int {
        max(0, UserDefaults.standard.object(forKey: key) as? Int ?? defaultRewind)
    }

    private static func seconds(_ key: String, default value: Int) -> Int {
        let stored = UserDefaults.standard.integer(forKey: key)
        return stored > 0 ? stored : value
    }
}
