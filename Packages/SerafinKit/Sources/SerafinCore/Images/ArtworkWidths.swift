import Foundation
import Synchronization

/// The widths screens ask for each kind of picture, so pictures loaded ahead of time are the size the screens will
/// ask for, and so come from the cache when they do.
final class ArtworkWidths: Sendable {
    static let shared = ArtworkWidths()

    private static let key = "app.getserafin.serafin.artworkWidths"
    private let counts: Mutex<[String: [Int: Int]]>

    init() {
        let saved = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String: Int]] ?? [:]
        counts = Mutex(saved.mapValues { Dictionary(uniqueKeysWithValues: $0.compactMap { k, v in Int(k).map { ($0, v) } }) })
    }

    /// Notes that a screen asked for a picture in `role` `pixels` wide.
    func note(_ pixels: Int, for role: ImageRole) {
        let snapshot: [String: [Int: Int]]? = counts.withLock { all in
            var widths = all[Self.name(role), default: [:]]
            widths[pixels, default: 0] += 1
            all[Self.name(role)] = widths
            // Saved now and then, which is enough to remember them between launches.
            return widths.values.reduce(0, +) % 25 == 1 ? all : nil
        }
        if let snapshot {
            UserDefaults.standard.set(
                snapshot.mapValues { Dictionary(uniqueKeysWithValues: $0.map { (String($0.key), $0.value) }) },
                forKey: Self.key)
        }
    }

    /// The width screens most often ask for in `role`, or nil when none has yet.
    func usual(for role: ImageRole) -> Int? {
        counts.withLock { $0[Self.name(role)]?.max { $0.value < $1.value }?.key }
    }

    private static func name(_ role: ImageRole) -> String {
        "\(role)"
    }
}

/// Pictures loaded at the lower quality used away from home, to load again sharply once back home.
final class ImageUpgrades: Sendable {
    static let shared = ImageUpgrades()

    private static let key = "app.getserafin.serafin.imageUpgrades"
    private static let capacity = 800
    private let paths: Mutex<[String]>

    init() {
        paths = Mutex(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
    }

    /// Notes a picture that came over the network below full quality, by its path and query on the server.
    func noteLowQuality(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let quality = components.queryItems?.first(where: { $0.name == "quality" })?.value.flatMap(Int.init),
            quality < ImageURLs.defaultQuality
        else { return }
        var relative = components.percentEncodedPath
        if let query = components.percentEncodedQuery { relative += "?" + query }
        update { list in
            if !list.contains(relative) { list.append(relative) }
            if list.count > Self.capacity { list.removeFirst(list.count - Self.capacity) }
        }
    }

    /// Takes up to `limit` pictures off the list to load again.
    func take(_ limit: Int) -> [String] {
        var taken: [String] = []
        update { list in
            taken = Array(list.prefix(limit))
            list.removeFirst(taken.count)
        }
        return taken
    }

    /// Puts back pictures that couldn't be loaded again.
    func putBack(_ list: [String]) {
        guard !list.isEmpty else { return }
        update { $0.insert(contentsOf: list, at: 0) }
    }

    /// How many pictures are waiting.
    var count: Int { paths.withLock(\.count) }

    private func update(_ change: (inout [String]) -> Void) {
        let saved = paths.withLock { list -> [String] in
            change(&list)
            return list
        }
        UserDefaults.standard.set(saved, forKey: Self.key)
    }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
