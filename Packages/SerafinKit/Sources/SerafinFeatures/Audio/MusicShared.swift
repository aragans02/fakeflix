import JellyfinAPI
import Observation
import SerafinCore
import SerafinPlayback
import SerafinDesign
import SwiftUI

/// Which songs, albums and artists are favourites, as the user changes them, on top of what the server last said, so
/// every screen shows a change at once.
@Observable @MainActor final class MusicFavourites {
    private var changed: [String: Bool] = [:]

    /// Whether `item` is a favourite.
    func isFavourite(_ item: BaseItemDto?) -> Bool {
        guard let item, let id = item.id else { return false }
        return changed[id] ?? item.userData?.isFavorite ?? false
    }

    /// Takes a change already made on the server, as by a guest in a Jam.
    func note(_ id: String, _ favourite: Bool) {
        changed[id] = favourite
    }

    /// Makes `item` a favourite, or stops it being one, on the server too.
    func toggle(_ item: BaseItemDto, library: LibraryRepository?) {
        guard let id = item.id, let library else { return }
        let favourite = !isFavourite(item)
        changed[id] = favourite
        Task {
            do {
                changed[id] = try await library.setFavourite(id, favourite)
            } catch {
                changed[id] = !favourite
            }
        }
    }
}

// The rest uses iOS-only presentation; the package's macOS build, for tests, leaves it out.
#if os(iOS)

/// A heart that makes an item a favourite.
struct FavouriteButton: View {
    let item: BaseItemDto
    @Environment(MusicFavourites.self) private var favourites: MusicFavourites?
    @Environment(\.audioLibrary) private var library
    @State private var taps = 0

    var body: some View {
        let on = favourites?.isFavourite(item) ?? false
        Button {
            taps += 1
            favourites?.toggle(item, library: library)
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .foregroundStyle(on ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: taps)
        .accessibilityLabel(
            on
                ? String(localized: "Remove from Favourites", bundle: .module, comment: "Button.")
                : String(localized: "Add to Favourites", bundle: .module, comment: "Button."))
    }
}

/// The codec and resolution of what's playing, such as FLAC 24/96, and whether it's the file itself.
struct QualityBadge: View {
    let quality: AudioQuality

    var body: some View {
        HStack(spacing: 4) {
            if quality.isLossless {
                Image(systemName: "waveform")
            }
            Text(quality.summary)
            if !quality.isOriginal {
                Text(String(localized: "Converted", bundle: .module, comment: "Badge for a stream the server converts."))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption2.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.white.opacity(0.14), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// Songs to add to a playlist, for presenting the sheet.
struct SongIDs: Identifiable {
    let ids: [String]
    var id: String { ids.joined(separator: ",") }
}

/// Picks a playlist to add songs to, or makes a new one with them.
struct AddToPlaylistSheet: View {
    let songIDs: [String]
    @Environment(\.audioLibrary) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: Loadable<[BaseItemDto]> = .loading
    @State private var naming = false
    @State private var name = ""
    @State private var added = 0

    var body: some View {
        NavigationStack {
            Group {
                switch playlists {
                case .loading:
                    Skeleton(.list())
                case .failed(let message):
                    AudioUnavailable(
                        title: String(
                            localized: "Couldn't Load Playlists", bundle: .module, comment: "Playlist failure title."),
                        symbol: "exclamationmark.triangle", message: message
                    ) { Task { await load() } }
                case .loaded(let playlists):
                    List {
                        Button {
                            naming = true
                        } label: {
                            Label(
                                String(localized: "New Playlist…", bundle: .module, comment: "Button."),
                                systemImage: "plus")
                        }
                        ForEach(playlists, id: \.id) { playlist in
                            Button {
                                Task { await add(to: playlist) }
                            } label: {
                                HStack(spacing: 12) {
                                    AudioCover(item: playlist, cornerRadius: 6, symbol: "music.note.list")
                                        .frame(width: 44)
                                    Text(playlist.name ?? "")
                                        .foregroundStyle(.primary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(String(localized: "Add to Playlist", bundle: .module, comment: "Sheet title."))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
            .alert(
                String(localized: "New Playlist", bundle: .module, comment: "Alert title."), isPresented: $naming
            ) {
                TextField(String(localized: "Name", bundle: .module, comment: "Playlist name field."), text: $name)
                Button(String(localized: "Create", bundle: .module, comment: "Button that makes a playlist.")) {
                    Task { await create() }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(String(localized: "Cancel", bundle: .module, comment: "Button."), role: .cancel) {}
            }
            .sensoryFeedback(.success, trigger: added)
        }
        .presentationDetents([.medium, .large])
        .task { await load() }
    }

    private func load() async {
        guard let library else { return }
        do {
            playlists = .loaded(try await library.musicPlaylists())
        } catch {
            playlists = .failed(UserMessage(error).message)
        }
    }

    private func add(to playlist: BaseItemDto) async {
        guard let library, let id = playlist.id else { return }
        try? await library.addToPlaylist(id, songIDs: songIDs)
        added += 1
        dismiss()
    }

    private func create() async {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard let library, !name.isEmpty else { return }
        _ = try? await library.createPlaylist(named: name, songIDs: songIDs)
        added += 1
        dismiss()
    }
}
#endif
