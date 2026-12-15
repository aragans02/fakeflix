import JellyfinAPI
import SerafinCore
import SerafinPlayback
import SwiftUI

#if os(iOS)

    /// Whether Fakeflix downloads what's likely to be watched or listened to next while on home Wi-Fi.
    enum SmartDownloads {
        private static let key = "smartDownloads"
        /// How many shows from Next Up get episodes downloaded.
        static let shows = 3
        /// How many episodes of each.
        static let episodesPerShow = 2

        /// On unless turned off in Settings.
        static var isOn: Bool {
            get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
            set { UserDefaults.standard.set(newValue, forKey: key) }
        }
    }

    extension AppSession {
        /// On home Wi-Fi without Low Data Mode, downloads the next two unwatched episodes of the first three shows in
        /// Next Up, and the part being listened to of the most recent audiobook with the part after it, so they play
        /// at once, and without a connection, once out of the house. Runs in the background lane, at most once an hour.
        func runSmartDownloads() async {
            guard SmartDownloads.isOn else { return }
            await LoadScheduler.shared.run(.later, key: "smart-downloads", cooldown: .seconds(3600)) {
                await self.smartDownloadsNow()
            }
        }

        private func smartDownloadsNow() async {
            let conditions = NetworkConditions.shared
            guard conditions.kind == .home, !conditions.isConstrained, let library else { return }

            if let downloads {
                let nextUp = (try? await library.nextUp(limit: 12)) ?? []
                var seen = Set<String>()
                let shows = nextUp.compactMap(\.seriesID).filter { seen.insert($0).inserted }.prefix(SmartDownloads.shows)
                // A show that can't be downloaded isn't worth an alert the user didn't ask for.
                let earlier = downloads.failure
                for show in shows {
                    guard conditions.kind == .home else { break }
                    await downloads.downloadNextUnwatched(SmartDownloads.episodesPerShow, of: show)
                }
                downloads.failure = earlier
            }

            if let audioDownloads {
                var books: [Audiobook] = []
                for view in (try? await library.audioViews(.books)) ?? [] {
                    books += (try? await library.audiobooks(in: view.id)) ?? []
                }
                let current = books.filter { BookProgress($0).isInProgress($0) }
                    .max { (BookProgress($0).lastPlayed ?? .distantPast) < (BookProgress($1).lastPlayed ?? .distantPast) }
                if let current {
                    let parts = Self.partsAhead(of: current)
                    if !parts.isEmpty, !audioDownloads.areDownloaded(parts) {
                        audioDownloads.download(parts.filter { !audioDownloads.isDownloaded($0.id) })
                    }
                }
            }
        }

        /// The part of `book` the listener is in and the one after it. A long book in many parts doesn't fill the
        /// phone this way.
        static func partsAhead(of book: Audiobook) -> [BaseItemDto] {
            var remaining = BookProgress(book).listenedTicks
            var index = 0
            for (offset, part) in book.parts.enumerated() {
                let length = part.runTimeTicks ?? 0
                if remaining < length || offset == book.parts.count - 1 {
                    index = offset
                    break
                }
                remaining -= length
            }
            return Array(book.parts[index..<min(index + 2, book.parts.count)])
        }
    }

#endif
