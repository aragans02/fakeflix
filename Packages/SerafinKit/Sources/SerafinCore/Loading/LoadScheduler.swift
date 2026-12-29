import Foundation

/// Decides when work that loads from the server may run, so what's on screen always comes first.
///
/// - **Now** is what the user is looking at. It runs at once, and is what the other lanes wait for.
/// - **Next** is what they're likely to open in a moment, such as the artwork further along a row. It waits until
///   nothing has been asked of the server for a moment.
/// - **Later** is quality of life: other tabs, sharper pictures, answers getting old. It waits until the connection
///   has been quiet for a couple of seconds, and only on a connection where loading in the background is allowed.
///
/// Work in Next and Later runs one piece at a time, so it never crowds out a screen the user opens meanwhile.
public actor LoadScheduler {
    /// The scheduler the app shares.
    public static let shared = LoadScheduler()

    /// How urgent a piece of work is.
    public enum Lane: Int, Comparable, Sendable {
        case now, next, later

        public static func < (a: Lane, b: Lane) -> Bool { a.rawValue < b.rawValue }
    }

    /// The lane the current task runs in.
    @TaskLocal public static var lane: Lane = .now

    /// How long the connection must be quiet before Next runs.
    static let nextQuiet = Duration.milliseconds(400)
    /// How long the connection must be quiet before Later runs.
    static let laterQuiet = Duration.seconds(2)
    /// How often a waiting piece of work looks again.
    static let poll = Duration.milliseconds(250)

    private let log: RequestLog
    private let conditions: NetworkConditions
    private var busy = false
    /// Keys of work done recently, so the same thing isn't loaded twice in a row.
    private var recent: [String: ContinuousClock.Instant] = [:]

    init(log: RequestLog = .shared, conditions: NetworkConditions = .shared) {
        self.log = log
        self.conditions = conditions
    }

    /// Runs `work` in `lane` once it's that lane's turn, or not at all when the lane isn't allowed on this connection
    /// or the task is cancelled while waiting. Returns whether it ran.
    ///
    /// - Parameter key: Says what the work loads. Work with the same key that ran in the last `cooldown` is skipped.
    @discardableResult
    public func run(
        _ lane: Lane, key: String? = nil, cooldown: Duration = .seconds(600),
        _ work: @escaping @Sendable () async -> Void
    ) async -> Bool {
        if lane == .now {
            await work()
            return true
        }
        if let key, let last = recent[key], ContinuousClock.now - last < cooldown { return false }
        while true {
            if Task.isCancelled { return false }
            if lane == .later, !conditions.allowsBackgroundLoading { return false }
            if lane == .next, conditions.kind == .offline || conditions.isConstrained { return false }
            // A video playing has the connection to itself: AVPlayer's own loading never shows in the request log.
            if !busy, !PlaybackActivity.shared.isVideoPlaying, log.inFlight == 0, log.quietFor >= (lane == .next ? Self.nextQuiet : Self.laterQuiet) { break }
            try? await Task.sleep(for: Self.poll)
        }
        // The same work, asked for twice while the connection was busy, runs once.
        if let key, let last = recent[key], ContinuousClock.now - last < cooldown { return false }
        busy = true
        if let key { recent[key] = .now }
        let before = log.bytesReceived
        await Self.$lane.withValue(lane) { await work() }
        BackgroundBudget.shared.record(bytes: log.bytesReceived - before)
        busy = false
        return true
    }

    /// Starts `work` in `lane` without waiting for it.
    public nonisolated func schedule(
        _ lane: Lane, key: String? = nil, cooldown: Duration = .seconds(600),
        _ work: @escaping @Sendable () async -> Void
    ) {
        Task(priority: lane == .next ? .utility : .background) {
            await self.run(lane, key: key, cooldown: cooldown, work)
        }
    }

    /// Forgets which work ran recently, so everything may load again, such as after the user pulls to refresh.
    public func forgetRecent() {
        recent.removeAll()
    }
}
