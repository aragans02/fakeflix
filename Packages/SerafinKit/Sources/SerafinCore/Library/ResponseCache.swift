import Foundation

/// Answers kept so going back to a screen does not wait for the server. Each is fresh for a short time; after that it
/// is still shown for up to a day while a fresh answer loads behind it.
struct ResponseCache {
    /// The most answers kept. Beyond this, the ones closest to expiring go first.
    static let capacity = 500
    /// How long an answer is still shown once it is no longer fresh.
    static let staleLifetime: Duration = .seconds(24 * 3600)

    private struct Entry {
        let expires: ContinuousClock.Instant
        let keepUntil: ContinuousClock.Instant
        let value: any Sendable
    }

    private let lifetime: Duration
    private var entries: [String: Entry] = [:]

    /// Creates a cache that keeps each answer for `lifetime`.
    init(lifetime: Duration) {
        self.lifetime = lifetime
    }

    /// The answer saved under `key`, if it is still fresh.
    func value<Value: Sendable>(for key: String) -> Value? {
        guard let entry = entries[key], entry.expires > .now else { return nil }
        return entry.value as? Value
    }

    /// The answer saved under `key` once no longer fresh, while it may still be shown.
    func staleValue<Value: Sendable>(for key: String) -> Value? {
        guard let entry = entries[key], entry.keepUntil > .now else { return nil }
        return entry.value as? Value
    }

    /// Keeps an answer from an earlier launch: shown, but already due a fresh one.
    mutating func storeStale(_ value: some Sendable, for key: String) {
        let now = ContinuousClock.now
        entries[key] = Entry(expires: now, keepUntil: now.advanced(by: Self.staleLifetime), value: value)
    }

    /// Saves an answer under `key`.
    mutating func store(_ value: some Sendable, for key: String) {
        guard lifetime > .zero else { return }
        let now = ContinuousClock.now
        entries = entries.filter { $0.value.keepUntil > now }
        if entries.count >= Self.capacity, let soonest = entries.min(by: { $0.value.keepUntil < $1.value.keepUntil }) {
            entries[soonest.key] = nil
        }
        entries[key] = Entry(
            expires: now.advanced(by: lifetime), keepUntil: now.advanced(by: lifetime + Self.staleLifetime), value: value)
    }

    /// Marks every answer as no longer fresh: each is still shown while a fresh one loads behind it.
    mutating func expireAll() {
        let now = ContinuousClock.now
        entries = entries.mapValues { Entry(expires: min($0.expires, now), keepUntil: $0.keepUntil, value: $0.value) }
    }

    /// Forgets every answer.
    mutating func removeAll() {
        entries.removeAll()
    }

    /// The key for a request: its path and query, which together say exactly what was asked.
    static func key(_ url: URL?, _ query: [(String, String?)]?) -> String {
        let items = (query ?? []).map { "\($0)=\($1 ?? "")" }.joined(separator: "&")
        return "\(url?.absoluteString ?? "")?\(items)"
    }
}
