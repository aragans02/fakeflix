import Foundation

/// How books play, as chosen in Settings: how far the skip buttons go, whether the scrubber spans the whole book, and
/// which sleep timers are offered. Kept in `UserDefaults`, read when needed, so a change applies straight away.
public enum BookPreferences {
    public static let skipBackKey = "app.getserafin.serafin.books.skipBack"
    public static let skipForwardKey = "app.getserafin.serafin.books.skipForward"
    public static let wholeBookScrubberKey = "app.getserafin.serafin.books.wholeBookScrubber"
    public static let sleepTimersKey = "app.getserafin.serafin.books.sleepTimers"
    public static let keepAwakeKey = "app.getserafin.serafin.books.keepAwake"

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

    private static func seconds(_ key: String, default value: Int) -> Int {
        let stored = UserDefaults.standard.integer(forKey: key)
        return stored > 0 ? stored : value
    }
}
