import Foundation
import Synchronization

/// One request the app made to the server, as the connection diagnostics show it.
public struct RequestRecord: Sendable, Identifiable, Hashable {
    public let id: Int
    /// When it finished.
    public let date: Date
    /// The path asked for, without the query, which can carry IDs and never needs showing.
    public let path: String
    /// Whether it went to a home address rather than the remote one.
    public let isHome: Bool
    /// From the request starting to the last byte arriving.
    public let duration: TimeInterval
    /// How long the first byte took to arrive after the request was sent: the round trip, mostly.
    public let waiting: TimeInterval
    /// The bytes that came over the network for the body.
    public let bytes: Int64
    /// The body's size once unpacked, which is larger than `bytes` when the server compressed it.
    public let decodedBytes: Int64
    /// The HTTP status, or nil when no answer came.
    public let status: Int?
    /// The protocol the answer came over, such as `h2` or `http/1.1`.
    public let protocolName: String?
    /// Whether the request went over a connection already open, rather than opening one.
    public let reusedConnection: Bool
    /// Whether it was a picture.
    public let isImage: Bool
    /// Whether it was answered from the app's own cache rather than over the network.
    public let fromCache: Bool

    /// Whether it failed to get an answer at all.
    public var failed: Bool { status == nil }
}

/// What the app asks of the server, recorded as it happens: for the connection diagnostics in Settings, and for knowing
/// when the connection is quiet enough to load things in the background.
///
/// Every request the app's own sessions make passes through here: the library's and the images'. Playback streams and
/// downloads don't, since AVPlayer and the download session have their own.
public final class RequestLog: Sendable {
    /// The log the app shares.
    public static let shared = RequestLog()

    /// Posted when a request to a home address couldn't reach it, so the app can look for a better address at once
    /// rather than waiting for the network to change.
    public static let homeAddressUnreachable = Notification.Name("app.getserafin.serafin.homeAddressUnreachable")

    /// How many records are kept.
    static let capacity = 500

    private struct State {
        var records: [RequestRecord] = []
        var nextID = 0
        var inFlight: Set<ObjectIdentifier> = []
        var lastActivity = ContinuousClock.now
        var bytesReceived: Int64 = 0
    }

    private let state = Mutex(State())

    public init() {}

    /// How many requests are on their way now.
    public var inFlight: Int {
        state.withLock { $0.inFlight.count }
    }

    /// How long since a request last started or finished.
    public var quietFor: Duration {
        state.withLock { ContinuousClock.now - $0.lastActivity }
    }

    /// All the bytes that have come over the network since the app started.
    public var bytesReceived: Int64 {
        state.withLock { $0.bytesReceived }
    }

    /// The requests recorded, newest first.
    public func records() -> [RequestRecord] {
        state.withLock { $0.records.reversed() }
    }

    /// Forgets the records, to measure afresh.
    public func clear() {
        state.withLock { $0.records.removeAll() }
    }

    // MARK: - From the sessions' delegate

    func started(_ task: URLSessionTask) {
        // Only plain requests: a web socket stays open for as long as the app runs.
        guard task is URLSessionDataTask else { return }
        state.withLock {
            $0.inFlight.insert(ObjectIdentifier(task))
            $0.lastActivity = .now
        }
    }

    func finished(_ task: URLSessionTask, metrics: URLSessionTaskMetrics) {
        let transaction = metrics.transactionMetrics.last
        let url = task.originalRequest?.url ?? task.currentRequest?.url
        let status = (task.response as? HTTPURLResponse)?.statusCode
        let start = transaction?.fetchStartDate ?? metrics.taskInterval.start
        let end = transaction?.responseEndDate ?? metrics.taskInterval.end
        let waiting =
            transaction.flatMap { t in
                t.responseStartDate.flatMap { first in t.requestEndDate.map { first.timeIntervalSince($0) } }
            } ?? 0
        let fromCache = transaction?.resourceFetchType == .localCache
        let bytes = transaction?.countOfResponseBodyBytesReceived ?? 0
        let record = { (id: Int) in
            RequestRecord(
                id: id,
                date: end,
                path: Self.shortPath(of: url),
                isHome: url.map { ServerAddressKind($0) == .local } ?? false,
                duration: max(0, end.timeIntervalSince(start)),
                waiting: max(0, waiting),
                bytes: bytes,
                decodedBytes: transaction?.countOfResponseBodyBytesAfterDecoding ?? bytes,
                status: status,
                protocolName: transaction?.networkProtocolName,
                reusedConnection: transaction?.isReusedConnection ?? false,
                isImage: url?.path().contains("/Images/") ?? false,
                fromCache: fromCache
            )
        }
        if let url, bytes > 0, status == 200, url.path().contains("/Images/") {
            ImageUpgrades.shared.noteLowQuality(url)
        }
        state.withLock {
            $0.inFlight.remove(ObjectIdentifier(task))
            $0.lastActivity = .now
            $0.bytesReceived += bytes
            $0.records.append(record($0.nextID))
            $0.nextID += 1
            if $0.records.count > Self.capacity {
                $0.records.removeFirst($0.records.count - Self.capacity)
            }
        }
    }

    func completed(_ task: URLSessionTask, error: (any Error)?) {
        state.withLock {
            $0.inFlight.remove(ObjectIdentifier(task))
            $0.lastActivity = .now
        }
        guard let error = error as? URLError, let url = task.originalRequest?.url,
            ServerAddressKind(url) == .local
        else { return }
        switch error.code {
        case .cannotConnectToHost, .cannotFindHost, .timedOut, .networkConnectionLost, .notConnectedToInternet:
            NotificationCenter.default.post(name: Self.homeAddressUnreachable, object: nil)
        default:
            break
        }
    }

    /// The path without the item IDs' detail: kept as it is, since Jellyfin's IDs are opaque and harmless, but cut
    /// short so the list stays readable.
    static func shortPath(of url: URL?) -> String {
        guard let url else { return "?" }
        let path = url.path(percentEncoded: false)
        return path.count > 70 ? String(path.prefix(70)) + "…" : path
    }
}

/// A summary of the records, for the diagnostics screen and for copying into a message.
public struct RequestSummary: Sendable {
    public let count: Int
    public let failures: Int
    public let medianDuration: TimeInterval
    public let slowestDuration: TimeInterval
    public let medianWaiting: TimeInterval
    public let bytes: Int64
    public let decodedBytes: Int64
    public let reusedShare: Double
    public let protocols: [String: Int]
    public let imageCount: Int
    public let imageBytes: Int64

    public init(_ records: [RequestRecord]) {
        let network = records.filter { !$0.fromCache }
        count = network.count
        failures = network.filter(\.failed).count
        let durations = network.map(\.duration).sorted()
        medianDuration = durations.isEmpty ? 0 : durations[durations.count / 2]
        slowestDuration = durations.last ?? 0
        let waits = network.map(\.waiting).sorted()
        medianWaiting = waits.isEmpty ? 0 : waits[waits.count / 2]
        bytes = network.reduce(0) { $0 + $1.bytes }
        decodedBytes = network.reduce(0) { $0 + $1.decodedBytes }
        reusedShare = network.isEmpty ? 0 : Double(network.filter(\.reusedConnection).count) / Double(network.count)
        var protocols: [String: Int] = [:]
        for record in network {
            protocols[record.protocolName ?? "none", default: 0] += 1
        }
        self.protocols = protocols
        imageCount = network.filter(\.isImage).count
        imageBytes = network.filter(\.isImage).reduce(0) { $0 + $1.bytes }
    }

    /// Plain text of the summary and the slowest requests, to paste into a message.
    public static func report(_ records: [RequestRecord], network: String) -> String {
        let summary = RequestSummary(records)
        let bytes = ByteCountFormatter.string(fromByteCount: summary.bytes, countStyle: .file)
        let decoded = ByteCountFormatter.string(fromByteCount: summary.decodedBytes, countStyle: .file)
        var lines = [
            "Serafin connection report, \(Date().formatted(date: .abbreviated, time: .shortened))",
            "Network: \(network)",
            "Requests: \(summary.count) (\(summary.failures) failed), images \(summary.imageCount)",
            String(
                format: "Median %.0f ms, waiting for first byte %.0f ms, slowest %.0f ms",
                summary.medianDuration * 1000, summary.medianWaiting * 1000, summary.slowestDuration * 1000),
            "Data: \(bytes) over the network, \(decoded) unpacked",
            String(format: "Reused connections: %.0f%%", summary.reusedShare * 100),
            "Protocols: " + summary.protocols.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", "),
            "",
            "Slowest:",
        ]
        for record in records.filter({ !$0.fromCache }).sorted(by: { $0.duration > $1.duration }).prefix(25) {
            lines.append(
                String(
                    format: "%5.0f ms %7@ %@ %@ %@", record.duration * 1000,
                    ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file),
                    record.isHome ? "home" : "away", record.status.map(String.init) ?? "fail", record.path))
        }
        return lines.joined(separator: "\n")
    }
}
