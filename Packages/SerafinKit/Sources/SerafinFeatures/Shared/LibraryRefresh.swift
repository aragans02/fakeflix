import SerafinCore
import SwiftUI

extension View {
    /// Runs `reload` when answers the screen opened with, from the cache, have been replaced by fresh ones from the
    /// server, so it shows them. Reading them again is instant: they're in the cache.
    func onLibraryRefresh(_ reload: @escaping @MainActor () async -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: LibraryRepository.didRefresh)) { _ in
            Task { await reload() }
        }
    }
}
