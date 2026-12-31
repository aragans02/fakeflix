import Foundation

/// Whether search may use services outside the user's own server: Apple's, Deezer's and Lidarr's catalogues, for music
/// the library doesn't have, and Wikipedia, for spelling. On unless the user turns it off in Settings.
///
/// Every request search makes to one of them goes through ``data(from:using:defaults:)``, so none can leave the
/// device while it's off.
public enum OutsideSearch {
    /// The key in `UserDefaults` for the setting.
    public static let key = "uk.aragan.fakeflix.search.outside"

    /// Whether outside services may be asked.
    public static var isOn: Bool { isOn(in: .standard) }

    static func isOn(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    /// Thrown instead of asking while the setting is off.
    struct TurnedOff: Error {}

    /// An outside service's answer.
    static func data(
        from url: URL, using session: URLSession, defaults: UserDefaults = .standard
    ) async throws -> (Data, URLResponse) {
        guard isOn(in: defaults) else { throw TurnedOff() }
        return try await session.data(from: url)
    }
}
