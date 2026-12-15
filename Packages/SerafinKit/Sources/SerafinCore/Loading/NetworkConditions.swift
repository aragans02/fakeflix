import Foundation
import Synchronization

/// When Serafin may load things nobody has asked for yet.
public enum BackgroundLoading: String, CaseIterable, Sendable {
    /// On Wi-Fi only.
    case wifiOnly
    /// On Wi-Fi, and on mobile data within a small daily allowance.
    case always
    /// Never: only what's on screen loads.
    case off

    static let key = "app.getserafin.serafin.backgroundLoading"

    /// The user's choice, Wi-Fi only until they make one.
    public static var current: BackgroundLoading {
        get { UserDefaults.standard.string(forKey: key).flatMap(BackgroundLoading.init) ?? .wifiOnly }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

/// What the network is like right now, as everything that decides how much to load reads it: whether the server is
/// at home, whether the connection costs by the byte, and whether Low Data Mode is on.
///
/// The app's network watcher and session keep it up to date.
public final class NetworkConditions: Sendable {
    /// The conditions the app shares.
    public static let shared = NetworkConditions()

    /// The kinds of connection the loading rules tell apart.
    public enum Kind: String, Sendable {
        /// Wi-Fi or a wired network, with the server at a home address.
        case home
        /// Wi-Fi or a wired network elsewhere, with the server reached over the internet.
        case otherWiFi
        /// A connection that costs by the byte: mobile data or a personal hotspot.
        case mobile
        /// No connection.
        case offline
    }

    private struct State {
        var isOnline = true
        var isExpensive = false
        var isConstrained = false
        var serverIsHome = false
        var isStreamingVideo = false
    }

    private let state = Mutex(State())

    public init() {}

    /// Updates what the network is like.
    public func update(isOnline: Bool, isExpensive: Bool, isConstrained: Bool) {
        state.withLock {
            $0.isOnline = isOnline
            $0.isExpensive = isExpensive
            $0.isConstrained = isConstrained
        }
    }

    /// Records the address the server is being reached at, which says whether it's at home.
    public func serverAddress(_ url: URL?) {
        state.withLock { $0.serverIsHome = url.map { ServerAddressKind($0) == .local } ?? false }
    }

    /// Records whether a video is streaming, which needs the connection more than anything loading behind it.
    public func streamingVideo(_ streaming: Bool) {
        state.withLock { $0.isStreamingVideo = streaming }
    }

    /// The kind of connection now.
    public var kind: Kind {
        state.withLock { s in
            if !s.isOnline { return .offline }
            if s.isExpensive { return .mobile }
            return s.serverIsHome ? .home : .otherWiFi
        }
    }

    /// Whether the server is at a home address.
    public var isHome: Bool { kind == .home }

    /// Whether the user has turned on Low Data Mode.
    public var isConstrained: Bool { state.withLock(\.isConstrained) }

    /// Whether a video is streaming.
    public var isStreamingVideo: Bool { state.withLock(\.isStreamingVideo) }

    /// Whether images are asked for at full quality: at home, where the connection is quick.
    public var wantsFullQualityImages: Bool { kind == .home && !isConstrained }

    /// Whether loading things nobody asked for is allowed at all on this connection, whatever the budget says.
    public var allowsBackgroundLoading: Bool {
        if isConstrained || isStreamingVideo { return false }
        switch (kind, BackgroundLoading.current) {
        case (.offline, _), (_, .off): return false
        case (.home, _), (.otherWiFi, _): return true
        case (.mobile, .always): return BackgroundBudget.shared.hasRoom
        case (.mobile, .wifiOnly): return false
        }
    }
}

/// The mobile data that loading in the background may use each day.
public final class BackgroundBudget: Sendable {
    public static let shared = BackgroundBudget()

    /// How much background loading may use on mobile data in a day.
    public static let dailyMobileAllowance: Int64 = 25 * 1024 * 1024

    private struct State {
        var day = ""
        var used: Int64 = 0
    }

    private static let usedKey = "app.getserafin.serafin.backgroundBudget.used"
    private static let dayKey = "app.getserafin.serafin.backgroundBudget.day"
    private let state: Mutex<State>

    init() {
        let defaults = UserDefaults.standard
        state = Mutex(
            State(
                day: defaults.string(forKey: Self.dayKey) ?? "",
                used: Int64(defaults.integer(forKey: Self.usedKey))))
    }

    /// The mobile data used in the background today.
    public var usedToday: Int64 {
        state.withLock { s in s.day == Self.today ? s.used : 0 }
    }

    /// Whether there's still some of today's allowance left.
    var hasRoom: Bool { usedToday < Self.dailyMobileAllowance }

    /// Counts bytes that loading in the background brought over mobile data.
    func record(bytes: Int64) {
        guard NetworkConditions.shared.kind == .mobile, bytes > 0 else { return }
        let (day, used) = state.withLock { s -> (String, Int64) in
            let today = Self.today
            if s.day != today {
                s.day = today
                s.used = 0
            }
            s.used += bytes
            return (s.day, s.used)
        }
        UserDefaults.standard.set(day, forKey: Self.dayKey)
        UserDefaults.standard.set(Int(used), forKey: Self.usedKey)
    }

    private static var today: String {
        Date().formatted(.iso8601.year().month().day())
    }
}
