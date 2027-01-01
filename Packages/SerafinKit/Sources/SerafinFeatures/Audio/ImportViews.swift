import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

    /// Imported playlists: each link read so far, how much of it is in the library, and a way to import another.
    struct ImportsView: View {
        @Environment(\.audioLibrary) private var library
        @State private var imports: Loadable<[PlaylistImport]> = .loading
        @State private var importing = false
        @State private var opened: PlaylistImport?

        var body: some View {
            content
                .navigationTitle(String(localized: "Imported Playlists", bundle: .module, comment: "Screen title."))
                .macInlineTitle()
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            importing = true
                        } label: {
                            Label(
                                String(localized: "Import Playlist", bundle: .module, comment: "Button."),
                                systemImage: "plus")
                        }
                    }
                }
                .sheet(isPresented: $importing) {
                    ImportSheet { made in
                        opened = made
                        Task { await load() }
                    }
                }
                .navigationDestination(item: $opened) { ImportDetailView(saved: $0) }
                .task { await load() }
                .refreshable {
                    _ = try? await library?.syncImports()
                    await load()
                }
        }

        @ViewBuilder private var content: some View {
            switch imports {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                AudioUnavailable(
                    title: String(localized: "Couldn't Load Imports", bundle: .module, comment: "Failure title."),
                    symbol: "exclamationmark.triangle", message: message
                ) { Task { await load() } }
            case .loaded(let imports) where imports.isEmpty:
                ImportsEmpty { importing = true }
            case .loaded(let imports):
                List(imports) { saved in
                    AudioLink(AudioRoute.importDetail(saved)) {
                        ImportRow(saved: saved)
                    }
                }
                .listStyle(.plain)
            }
        }

        private func load() async {
            guard let library else { return }
            do {
                imports = .loaded(try await library.imports())
            } catch is CancellationError {
            } catch {
                imports = .failed(UserMessage(error).message)
            }
        }
    }

    /// The empty Imports screen: what importing does, and the button to start.
    private struct ImportsEmpty: View {
        let start: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text(String(localized: "Bring Your Playlists Over", bundle: .module, comment: "Empty imports title."))
                    .font(.title2.bold())
                Text(
                    String(
                        localized:
                            "Paste a Spotify or Apple Music playlist or album link, yours or one someone shared. Fakeflix makes it here from the songs you already have, requests the rest, and adds them as they download.",
                        bundle: .module, comment: "Empty imports explanation."))
                    .foregroundStyle(.secondary)
                Button(action: start) {
                    Label(
                        String(localized: "Import Playlist", bundle: .module, comment: "Button."),
                        systemImage: "plus")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// An import in the list: name, where from, and how much is in the library.
    private struct ImportRow: View {
        let saved: PlaylistImport

        var body: some View {
            HStack(spacing: 12) {
                SourceBadge(source: saved.source)
                VStack(alignment: .leading, spacing: 3) {
                    Text(saved.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(progress(of: saved))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(saved.matchedCount), total: Double(max(saved.tracks.count, 1)))
                        .tint(saved.matchedCount == saved.tracks.count ? .green : .accentColor)
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// "38 of 50 songs in your library".
    private func progress(of saved: PlaylistImport) -> String {
        String(
            localized: "\(saved.matchedCount) of \(saved.tracks.count) songs in your library", bundle: .module,
            comment: "How much of an imported playlist is in the library.")
    }

    /// A small square in the service's colour with its initial, so no logo is used.
    private struct SourceBadge: View {
        let source: ImportSource

        var body: some View {
            Text(source == .spotify ? "S" : "A")
                .font(.headline.weight(.heavy))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(
                    source == .spotify
                        ? Color(red: 0.11, green: 0.73, blue: 0.33) : Color(red: 0.98, green: 0.24, blue: 0.33),
                    in: .rect(cornerRadius: 10, style: .continuous))
                .accessibilityLabel(source.name)
        }
    }

    // MARK: - Importing

    /// Paste a link, see what's in the library and what will be requested, then make the playlist.
    struct ImportSheet: View {
        let created: (PlaylistImport) -> Void
        @Environment(\.audioLibrary) private var library
        @Environment(\.dismiss) private var dismiss
        @State private var link = ""
        @State private var name = ""
        @State private var phase = Phase.idle
        @State private var service = RequestService.unavailable

        enum Phase {
            case idle, reading, creating
            case preview(PlaylistImport)
            case failed(String)
        }

        var body: some View {
            NavigationStack {
                List {
                    linkSection
                    switch phase {
                    case .idle:
                        EmptyView()
                    case .reading, .creating:
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(readingText).foregroundStyle(.secondary)
                        }
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    case .preview(let found):
                        preview(found)
                    }
                }
                .navigationTitle(String(localized: "Import Playlist", bundle: .module, comment: "Sheet title."))
                .navigationBarTitleDisplayMode(.inline)
                .task { service = await library?.requestService() ?? .unavailable }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                    if case .preview(let found) = phase {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(String(localized: "Create", bundle: .module, comment: "Makes the playlist.")) {
                                Task { await create(found) }
                            }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
            }
        }

        private var readingText: String {
            if case .creating = phase {
                return String(localized: "Making the playlist…", bundle: .module, comment: "Import progress.")
            }
            return String(localized: "Reading the playlist…", bundle: .module, comment: "Import progress.")
        }

        private var linkSection: some View {
            Section {
                TextField(
                    String(localized: "Spotify or Apple Music link", bundle: .module, comment: "Link field."),
                    text: $link
                )
                .keyboardType(.URL)
                .textContentType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                .onSubmit { Task { await read() } }
                HStack {
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in
                            link = text
                            await read()
                        }
                    }
                    .buttonBorderShape(.capsule)
                    Spacer()
                    Button(String(localized: "Look Up", bundle: .module, comment: "Reads the pasted link.")) {
                        Task { await read() }
                    }
                    .buttonStyle(.glass)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text(
                    String(
                        localized:
                            "Any public playlist or album link works, including one someone shared with you. Private libraries such as Liked Songs can't be read.",
                        bundle: .module, comment: "Footer under the link field."))
            }
        }

        @ViewBuilder private func preview(_ found: PlaylistImport) -> some View {
            Section {
                TextField(String(localized: "Name", bundle: .module, comment: "Playlist name field."), text: $name)
                    .font(.headline)
                VStack(alignment: .leading, spacing: 4) {
                    Text(progress(of: found))
                        .font(.subheadline.weight(.medium))
                    let missing = found.tracks.count - found.matchedCount
                    if missing > 0 {
                        Text(missingText(missing))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(found.source.name)
            }
            Section {
                ForEach(Array(found.tracks.enumerated()), id: \.offset) { _, track in
                    TrackStatusRow(track: track, status: nil)
                }
            }
        }

        private func missingText(_ missing: Int) -> String {
            switch service {
            case .available:
                String(
                    localized: "The other \(missing) will be requested and added to the playlist as they download.",
                    bundle: .module, comment: "What happens to missing songs.")
            case .denied:
                String(
                    localized:
                        "Your Seerr account can't make requests, so the other \(missing) won't be fetched. They're added if they arrive another way.",
                    bundle: .module, comment: "Missing songs when the user can't request.")
            case .unavailable:
                String(
                    localized:
                        "This server isn't set up to fetch music, so the other \(missing) are listed and added if they arrive.",
                    bundle: .module, comment: "Missing songs when the server has no request helper.")
            }
        }

        private func read() async {
            guard let library else { return }
            guard let url = PlaylistLinkReader.link(in: link) else {
                phase = .failed(
                    String(
                        localized: "That isn't a Spotify or Apple Music playlist or album link.", bundle: .module,
                        comment: "Import error."))
                return
            }
            phase = .reading
            do {
                let found = try await library.previewImport(url)
                name = found.name
                phase = .preview(found)
            } catch PlaylistImportError.unsupportedLink {
                phase = .failed(
                    String(
                        localized: "That isn't a Spotify or Apple Music playlist or album link.", bundle: .module,
                        comment: "Import error."))
            } catch PlaylistImportError.unreadable {
                phase = .failed(
                    String(
                        localized: "Couldn't read that playlist. It may be private or deleted.", bundle: .module,
                        comment: "Import error."))
            } catch {
                phase = .failed(UserMessage(error).message)
            }
        }

        private func create(_ found: PlaylistImport) async {
            guard let library else { return }
            phase = .creating
            do {
                let made = try await library.createImport(
                    found, named: name.trimmingCharacters(in: .whitespaces))
                dismiss()
                created(made)
            } catch {
                phase = .failed(UserMessage(error).message)
            }
        }
    }

    /// A song from an import, with whether it's here, requested, or not found.
    private struct TrackStatusRow: View {
        let track: ImportedTrack
        let status: RequestStatus?

        var body: some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: symbol)
                    .foregroundStyle(colour)
                    .accessibilityLabel(statusText)
            }
        }

        private var detail: String {
            guard track.songID == nil, status != nil else { return track.artistLine }
            return "\(track.artistLine) · \(statusText)"
        }

        private var statusText: String {
            if track.songID != nil {
                return String(localized: "In your library", bundle: .module, comment: "Import song status.")
            }
            switch status {
            case .requested(let album):
                return album.isEmpty
                    ? String(localized: "Requested", bundle: .module, comment: "Import song status.")
                    : String(localized: "Requested: \(album)", bundle: .module, comment: "Import song status.")
            case .notFound:
                return String(localized: "No release found", bundle: .module, comment: "Import song status.")
            case .denied:
                return String(localized: "Not requested", bundle: .module, comment: "Import song status.")
            case .waiting, nil:
                return String(localized: "Waiting to be requested", bundle: .module, comment: "Import song status.")
            }
        }

        private var symbol: String {
            if track.songID != nil { return "checkmark.circle.fill" }
            switch status {
            case .requested: return "arrow.down.circle"
            case .notFound: return "exclamationmark.circle"
            case .denied: return "minus.circle"
            case .waiting, nil: return "clock"
            }
        }

        private var colour: Color {
            if track.songID != nil { return .green }
            if case .notFound = status { return .orange }
            return .secondary
        }
    }

    // MARK: - One import

    /// An import's songs and what's happened to each, with its playlist and the original link.
    struct ImportDetailView: View {
        @State var saved: PlaylistImport
        @Environment(\.audioLibrary) private var library
        @Environment(\.dismiss) private var dismiss
        @State private var statuses: [Int: RequestStatus] = [:]
        @State private var service = RequestService.available
        @State private var isWorking = false
        @State private var confirmingDelete = false

        var body: some View {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            SourceBadge(source: saved.source)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(saved.name).font(.title3.bold())
                                Text(progress(of: saved)).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(value: Double(saved.matchedCount), total: Double(max(saved.tracks.count, 1)))
                        if saved.matchedCount < saved.tracks.count, service != .available {
                            Label(
                                service == .denied
                                    ? String(
                                        localized: "Your Seerr account can't request, so missing songs aren't fetched.",
                                        bundle: .module, comment: "Import notice.")
                                    : String(
                                        localized: "This server isn't set up to fetch music. Missing songs are added if they arrive.",
                                        bundle: .module, comment: "Import notice."),
                                systemImage: "info.circle"
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    if let id = saved.playlistID {
                        AudioLink(AudioRoute.playlist(BaseItemDto(id: id, name: saved.name, type: .playlist))) {
                            Label(
                                String(localized: "Open Playlist", bundle: .module, comment: "Button."),
                                systemImage: "music.note.list")
                        }
                    }
                    if let url = URL(string: saved.url) {
                        Link(destination: url) {
                            Label(
                                String(localized: "Open in \(saved.source.name)", bundle: .module, comment: "Button."),
                                systemImage: "arrow.up.forward.app")
                        }
                    }
                }
                Section {
                    ForEach(Array(saved.tracks.enumerated()), id: \.offset) { index, track in
                        // Without a helper to ask for it, a missing song isn't waiting for anything.
                        TrackStatusRow(track: track, status: statuses[index] ?? (service == .available ? .waiting : .denied))
                    }
                } header: {
                    Text(String(localized: "Songs", bundle: .module, comment: "Section header."))
                }
            }
            .navigationTitle(saved.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            Task { await reread() }
                        } label: {
                            Label(
                                String(localized: "Update from \(saved.source.name)", bundle: .module, comment: "Menu item."),
                                systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            confirmingDelete = true
                        } label: {
                            Label(
                                String(localized: "Stop Tracking", bundle: .module, comment: "Menu item."),
                                systemImage: "xmark.circle")
                        }
                    } label: {
                        if isWorking {
                            ProgressView()
                        } else {
                            Image(systemName: "ellipsis")
                                .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
                        }
                    }
                }
            }
            .confirmationDialog(
                String(localized: "Stop tracking this import?", bundle: .module, comment: "Confirmation title."),
                isPresented: $confirmingDelete, titleVisibility: .visible
            ) {
                Button(
                    String(localized: "Stop Tracking", bundle: .module, comment: "Confirmation button."),
                    role: .destructive
                ) {
                    Task { await stopTracking() }
                }
            } message: {
                Text(
                    String(
                        localized: "The playlist stays. Songs still missing won't be added to it when they arrive.",
                        bundle: .module, comment: "Confirmation message."))
            }
            .task { await refresh() }
            .refreshable { await refresh(sync: true) }
        }

        private func refresh(sync: Bool = false) async {
            guard let library else { return }
            if sync { try? await library.syncImports() }
            if let fresh = try? await library.imports().first(where: { $0.id == saved.id }) { saved = fresh }
            statuses = (try? await library.requestStatuses(of: saved.id)) ?? [:]
            service = await library.requestService()
        }

        private func reread() async {
            guard let library else { return }
            isWorking = true
            defer { isWorking = false }
            if let updated = try? await library.rereadImport(saved) { saved = updated }
            statuses = (try? await library.requestStatuses(of: saved.id)) ?? [:]
        }

        private func stopTracking() async {
            guard let library else { return }
            try? await library.deleteImport(saved.id)
            dismiss()
        }
    }
#endif
