import CryptoKit
import Foundation

/// Answers kept on the device between launches, so a screen opens with what it showed last time while a fresh answer
/// loads. One folder per account, in the app's Caches folder, which iOS may empty when space runs low and Clear Cache
/// in Settings empties too. Nothing here is secret: the same lists the screens show, never a token.
struct DiskResponseCache: Sendable {
    /// How long a saved answer is still worth showing. Screens refresh behind what they show, so an old list is only
    /// ever on screen for a moment, and a month keeps every list instant even after time away.
    static let maximumAge: TimeInterval = 30 * 24 * 3600

    let directory: URL

    /// The folder for an account's answers.
    static func directory(forAccount key: String) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches.appending(path: "Responses", directoryHint: .isDirectory)
            .appending(path: hashed(key), directoryHint: .isDirectory)
    }

    /// The saved answer for `key`, if there is one young enough and it still reads as `Value`.
    func value<Value: Decodable>(for key: String) -> Value? {
        let file = file(for: key)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false)),
            let modified = attributes[.modificationDate] as? Date,
            Date().timeIntervalSince(modified) < Self.maximumAge,
            let data = try? Data(contentsOf: file)
        else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    /// Saves an answer under `key`. A failure only means the next launch asks the server first.
    func store<Value: Encodable>(_ value: Value, for key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file(for: key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Forgets every saved answer.
    func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(for key: String) -> URL {
        directory.appending(path: Self.hashed(key) + ".json", directoryHint: .notDirectory)
    }

    private static func hashed(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
