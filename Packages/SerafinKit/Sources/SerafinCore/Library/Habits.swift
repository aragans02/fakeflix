import Foundation

/// When something was played, as habits see it: the time of day, and the kind of day.
///
/// Days turn over at 4 in the morning, so a song at one on Saturday morning belongs to Friday night.
public struct HabitMoment: Hashable, Sendable {
    /// A stretch of the day, for naming what's suggested in it.
    public enum Part: Int, Codable, Sendable, CaseIterable {
        case morning, afternoon, evening, night
    }

    /// Minutes since midnight.
    let minute: Int
    /// The day, counted from 1 January 1970, turning over at 4 in the morning.
    let day: Int

    /// The hour habits turn over to another day.
    private static let dayStart = 4 * 60

    /// - Parameters:
    ///   - minutes: Minutes since 1970, GMT.
    ///   - offset: How many minutes local time was ahead of GMT.
    init(minutes: Int, offset: Int) {
        let local = minutes + offset
        minute = local.modulo(24 * 60)
        day = (local - Self.dayStart).floorDivided(by: 24 * 60)
    }

    /// The moment `date` is, where the device is.
    public init(_ date: Date, timeZone: TimeZone = .current) {
        self.init(
            minutes: Int((date.timeIntervalSince1970 / 60).rounded(.down)),
            offset: timeZone.secondsFromGMT(for: date) / 60)
    }

    /// The day of the week, 0 for Sunday.
    public var weekday: Int { (day + 4).modulo(7) }
    var isWeekend: Bool { weekday == 0 || weekday == 6 }

    public var part: Part {
        switch minute {
        case 4 * 60..<12 * 60: .morning
        case 12 * 60..<17 * 60: .afternoon
        case 17 * 60..<22 * 60: .evening
        default: .night
        }
    }

    /// The same for a whole stretch of one day, so what's made for it stays put until the next one.
    public var stretch: Int { day * Part.allCases.count + part.rawValue }

    /// How much something at `other` says about this moment, from 0 to 1: most at the same time on the same day of
    /// the week, less on another day of its kind, least between a weekday and the weekend, and nothing hours away.
    func closeness(to other: HabitMoment) -> Double {
        let apart = abs(minute - other.minute)
        let distance = Double(min(apart, 24 * 60 - apart)) / 90
        let days = weekday == other.weekday ? 1 : isWeekend == other.isWeekend ? 0.8 : 0.35
        return exp(-distance * distance / 2) * days
    }

    /// How much something at `other` still counts, from 0 to 1: half after 45 days, so habits can change.
    func freshness(of other: HabitMoment) -> Double {
        pow(0.5, Double(max(0, day - other.day)) / 45)
    }
}

/// What share of the listening or watching each of some things has had, at this time of day and at any time.
///
/// Little is known about a time of day at first, so the usual shares stand in, and give way as more is.
struct HabitShares: Sendable {
    private var now: [String: Double] = [:]
    private var usual: [String: Double] = [:]

    mutating func add(_ key: String, now nearby: Double, usual always: Double) {
        now[key, default: 0] += nearby
        usual[key, default: 0] += always
    }

    /// Each thing's share, as a part of the biggest one's: 1 for the favourite. Nothing disliked is in it.
    ///
    /// - Parameter trust: How far the time of day is known, from 0 to 1.
    func settled(trust: Double) -> [String: Double] {
        func scaled(_ shares: [String: Double]) -> [String: Double] {
            guard let top = shares.values.max(), top > 0 else { return [:] }
            return shares.compactMapValues { $0 > 0 ? $0 / top : nil }
        }
        let now = scaled(now)
        let usual = scaled(usual)
        let mixed = Dictionary(
            uniqueKeysWithValues: Set(now.keys).union(usual.keys).map { key in
                (key, trust * (now[key] ?? 0) + (1 - trust) * (usual[key] ?? 0))
            })
        return scaled(mixed)
    }
}

/// Random numbers that come out the same for the same seed, so a mix made for this evening is the same one each time
/// it's made.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: Int) {
        state = UInt64(bitPattern: Int64(seed))
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

extension Int {
    fileprivate func modulo(_ divisor: Int) -> Int {
        let rest = self % divisor
        return rest < 0 ? rest + divisor : rest
    }

    fileprivate func floorDivided(by divisor: Int) -> Int {
        (self - modulo(divisor)) / divisor
    }
}
