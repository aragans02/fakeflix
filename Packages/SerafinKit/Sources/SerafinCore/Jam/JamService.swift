import Foundation
import os

/// Reaches the Jam service that runs beside a Jellyfin server, at `/jam` on the same address.
///
/// The host's sign-in goes to the service in the same header every request to the server carries, over the same
/// protected connection, and only to an address of the server the account is signed in to.
public struct JamService: Sendable {
    /// Why a Jam couldn't start.
    public enum Failure: Error, Equatable, Sendable {
        /// None of the server's addresses has the service.
        case notInstalled
        /// The service answered, but no connection could be made.
        case unreachable
        /// The server didn't accept the sign-in.
        case notSignedIn
        /// The account has no music library.
        case noMusic
    }

    /// Where the service answers: the scheme, host and port of one of the server's addresses.
    public let root: URL

    private static let logger = Logger(serafinCategory: "jam")

    init(root: URL) {
        self.root = root
    }

    /// Finds the service at one of `addresses`, trying those that work from anywhere first, since guests may be on
    /// any network.
    public static func find(at addresses: [URL], pinning: PinningDelegate) async throws -> JamService {
        let session = session(pinning: pinning)
        defer { session.finishTasksAndInvalidate() }
        for address in ordered(addresses) {
            guard (try? TransportPolicy.security(of: address)) != nil, let root = root(of: address) else { continue }
            var request = URLRequest(url: root.appending(path: "jam/health"))
            request.timeoutInterval = 8
            guard let (data, response) = try? await session.data(for: request),
                (response as? HTTPURLResponse)?.statusCode == 200,
                let health = try? JSONDecoder().decode([String: Int].self, from: data), health["jam"] == 1
            else { continue }
            return JamService(root: root)
        }
        throw Failure.notInstalled
    }

    /// Remote addresses first, each group in its own order.
    static func ordered(_ addresses: [URL]) -> [URL] {
        addresses.filter { ServerAddressKind($0) == .remote } + addresses.filter { ServerAddressKind($0) != .remote }
    }

    /// The address without any path, since the service answers at the top of the host.
    static func root(of address: URL) -> URL? {
        var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
        parts?.path = ""
        parts?.query = nil
        parts?.fragment = nil
        return parts?.url
    }

    /// The link guests open.
    public func link(code: String) -> URL {
        root.appending(path: "jam").appending(path: code)
    }

    /// Whether guests can open the link from any network, rather than only the host's own.
    public var worksAnywhere: Bool { ServerAddressKind(root) == .remote }

    /// Opens a connection for the host.
    public func connect(authorization: String, pinning: PinningDelegate) -> JamConnection {
        var parts = URLComponents(url: root.appending(path: "jam/host"), resolvingAgainstBaseURL: false)
        parts?.scheme = root.scheme?.lowercased() == "https" ? "wss" : "ws"
        var request = URLRequest(url: parts?.url ?? root)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        // The connection is quiet between messages, and has its own check for whether it's still there.
        request.timeoutInterval = 24 * 60 * 60
        return JamConnection(session: Self.session(pinning: pinning), request: request)
    }

    private static func session(pinning: PinningDelegate) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: JamDelegate(pinning: pinning), delegateQueue: nil)
    }
}

/// Accepts the user's pinned certificates and refuses redirects, which could take the sign-in to another host. The
/// app's request log is left out: a connection that stays open for hours would make it look busy all along.
private final class JamDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private let pinning: PinningDelegate

    init(pinning: PinningDelegate) {
        self.pinning = pinning
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let (disposition, credential) = pinning.answer(to: challenge)
        completionHandler(disposition, credential)
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let (disposition, credential) = pinning.answer(to: challenge)
        completionHandler(disposition, credential)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// One open connection to the Jam service.
public final class JamConnection: Sendable {
    private static let logger = Logger(serafinCategory: "jam")
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(session: URLSession, request: URLRequest) {
        self.session = session
        task = session.webSocketTask(with: request)
        // A guest can play a thousand songs at once, each with its details.
        task.maximumMessageSize = 8 << 20
        task.resume()
    }

    /// Sends a message. A failure shows up as the end of ``next()``, so it isn't thrown.
    public func send(_ report: JamReport) async {
        guard let data = try? JSONEncoder().encode(report) else { return }
        do {
            try await task.send(.string(String(decoding: data, as: UTF8.self)))
        } catch {
            Self.logger.error("Could not send: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// The next message this version of the app knows.
    public func next() async throws -> JamEvent {
        while true {
            let event: JamEvent? =
                switch try await task.receive() {
                case .string(let text): JamEvent(Data(text.utf8))
                case .data(let data): JamEvent(data)
                @unknown default: nil
                }
            if let event { return event }
        }
    }

    /// Why the service turned the connection down, or nil when it's down for another reason.
    public var refusal: JamService.Failure? {
        switch (task.response as? HTTPURLResponse)?.statusCode {
        case 401: .notSignedIn
        case 409: .noMusic
        default: nil
        }
    }

    /// Whether the other end answers within `limit`. A phone that has changed network can hold a connection that no
    /// longer goes anywhere.
    public func isAlive(within limit: Duration) async -> Bool {
        await withCheckedContinuation { continuation in
            let answered = OSAllocatedUnfairLock(initialState: false)
            @Sendable func answer(_ alive: Bool) {
                let first = answered.withLock { done in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: alive) }
            }
            task.sendPing { error in answer(error == nil) }
            Task {
                try? await Task.sleep(for: limit)
                answer(false)
            }
        }
    }

    /// Closes the connection. Anything waiting on ``next()`` gets an error.
    public func close() {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}
