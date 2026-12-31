import Foundation
import Synchronization
import Testing

@testable import SerafinCore

@Suite struct OutsideSearchTests {
    /// Answers every request itself, and counts them.
    private final class Counter: URLProtocol {
        static let count = Mutex(0)

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            Self.count.withLock { $0 += 1 }
            if let url = request.url,
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
            {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            client?.urlProtocol(self, didLoad: Data("[]".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func nothingIsAskedWhileItsOff() async throws {
        let suite = "OutsideSearchTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Counter.self]
        let session = URLSession(configuration: configuration)
        let url = try #require(URL(string: "https://example.com/search"))

        // On until it's turned off.
        #expect(OutsideSearch.isOn(in: defaults))
        _ = try await OutsideSearch.data(from: url, using: session, defaults: defaults)
        #expect(Counter.count.withLock { $0 } == 1)

        defaults.set(false, forKey: OutsideSearch.key)
        await #expect(throws: OutsideSearch.TurnedOff.self) {
            _ = try await OutsideSearch.data(from: url, using: session, defaults: defaults)
        }
        #expect(Counter.count.withLock { $0 } == 1)
    }
}
