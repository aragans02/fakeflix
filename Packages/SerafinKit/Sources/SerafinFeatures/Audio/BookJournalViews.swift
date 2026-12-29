import JellyfinAPI
import SerafinCore
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

    /// The lists a book has, on its page and in the player.
    enum BookList: CaseIterable, Hashable {
        case chapters
        case bookmarks
        case history

        var title: String {
            switch self {
            case .chapters: String(localized: "Chapters", bundle: .module, comment: "Title of the chapter list.")
            case .bookmarks: String(localized: "Bookmarks", bundle: .module, comment: "Title of a book's bookmarks.")
            case .history:
                String(localized: "History", bundle: .module, comment: "Title of a book's listening history.")
            }
        }
    }

    /// Switches between a book's lists.
    struct BookListPicker: View {
        @Binding var selection: BookList
        var lists = BookList.allCases

        var body: some View {
            Picker(selection: $selection) {
                ForEach(lists, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Text(String(localized: "Show", bundle: .module, comment: "Switches between a book's lists."))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    /// A book's bookmarks as rows, in the book's order, for a list or a stack.
    struct BookmarkRows: View {
        let journal: BookJournal
        let bookID: String
        let parts: [BaseItemDto]
        let chapters: [AudioChapter]
        /// Draws a line under each row, for a stack, which has none of its own.
        var isDivided = false
        let play: (BookPlace) -> Void

        var body: some View {
            let bookmarks = journal.records[bookID]?.bookmarks ?? []
            if bookmarks.isEmpty {
                BookListEmpty(
                    text: String(
                        localized: "Tap the bookmark in the player to mark a moment. It shows here.", bundle: .module,
                        comment: "A book has no bookmarks."))
            }
            ForEach(bookmarks) { bookmark in
                VStack(spacing: 0) {
                    BookmarkRow(
                        bookmark: bookmark,
                        chapter: AudioEngine.chapter(at: bookmark.place, in: chapters, of: parts)?.displayTitle,
                        play: { play(bookmark.place) },
                        rename: { journal.rename(bookmark, to: $0, in: bookID) },
                        remove: { withAnimation(.snappy) { journal.remove(bookmark, from: bookID) } })
                    if isDivided { Divider() }
                }
            }
        }
    }

    /// A bookmark: its name, or its chapter without one, and its time, with a menu to rename or delete it.
    private struct BookmarkRow: View {
        let bookmark: Bookmark
        let chapter: String?
        let play: () -> Void
        let rename: (String) -> Void
        let remove: () -> Void
        @State private var isRenaming = false
        @State private var name = ""

        private var title: String {
            if !bookmark.name.isEmpty { return bookmark.name }
            return chapter ?? String(localized: "Bookmark", bundle: .module, comment: "A bookmark without a name.")
        }

        var body: some View {
            HStack(spacing: 14) {
                Button(action: play) {
                    HStack(spacing: 14) {
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if let chapter, !bookmark.name.isEmpty {
                                Text(chapter)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(AudioTime.clock(Ticks.duration(bookmark.place.bookTicks)))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .accessibilityHint(
                    String(localized: "Plays from here", bundle: .module, comment: "Hint on a bookmark."))
                Menu {
                    Button {
                        name = bookmark.name
                        isRenaming = true
                    } label: {
                        Label(
                            String(localized: "Rename…", bundle: .module, comment: "Menu item that names a bookmark."),
                            systemImage: "pencil")
                    }
                    Button(role: .destructive, action: remove) {
                        Label(
                            String(localized: "Delete Bookmark", bundle: .module, comment: "Menu item."),
                            systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 32, height: 32)
                        .contentShape(.rect)
                        .accessibilityLabel(String(localized: "More", bundle: .module, comment: "Menu button."))
                }
                .foregroundStyle(.secondary)
            }
            // Each button takes its own taps, which a list would otherwise give to both.
            .buttonStyle(.plain)
            .padding(.vertical, 8)
            .alert(
                String(localized: "Rename Bookmark", bundle: .module, comment: "Title over a bookmark's name."),
                isPresented: $isRenaming
            ) {
                TextField(String(localized: "Name", bundle: .module, comment: "A bookmark's name."), text: $name)
                Button(String(localized: "Save", bundle: .module, comment: "Button that saves a name.")) {
                    rename(name)
                }
                Button(
                    String(localized: "Cancel", bundle: .module, comment: "Button that closes without a change."),
                    role: .cancel
                ) {}
            }
        }
    }

    /// A book's listening history as rows, newest first, for a list or a stack.
    struct BookHistoryRows: View {
        let journal: BookJournal
        let bookID: String
        /// Draws a line under each row, for a stack, which has none of its own.
        var isDivided = false
        let play: (BookPlace) -> Void

        var body: some View {
            let sessions = journal.records[bookID]?.sessions ?? []
            if sessions.isEmpty {
                BookListEmpty(
                    text: String(
                        localized: "Each time you listen to this book on this device, it shows here.", bundle: .module,
                        comment: "A book has no listening history."))
            }
            ForEach(sessions.reversed()) { session in
                VStack(spacing: 0) {
                    BookSessionRow(session: session, play: play)
                        .contextMenu {
                            Button(role: .destructive) {
                                withAnimation(.snappy) { journal.remove(session, from: bookID) }
                            } label: {
                                Label(
                                    String(
                                        localized: "Delete from History", bundle: .module,
                                        comment: "Menu item on a stretch of listening."),
                                    systemImage: "trash")
                            }
                        }
                    if isDivided { Divider() }
                }
            }
        }
    }

    /// A stretch of listening: when it was and how much was heard, then where it started and stopped, each of which plays
    /// from there.
    private struct BookSessionRow: View {
        let session: BookSession
        let play: (BookPlace) -> Void

        var body: some View {
            VStack(spacing: 2) {
                HStack {
                    Text(session.started.formatted(date: .abbreviated, time: .shortened))
                    Spacer(minLength: 8)
                    Text(AudioTime.clock(Ticks.duration(session.heardTicks)))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(
                            String(
                                localized: "\(AudioTime.clock(Ticks.duration(session.heardTicks))) heard",
                                bundle: .module,
                                comment: "How much of a book was heard in one go."))
                }
                HStack {
                    moment(
                        session.from, symbol: "play.fill",
                        label: String(
                            localized: "Play from the start", bundle: .module, comment: "Where listening started."))
                    Spacer(minLength: 8)
                    moment(
                        session.to, symbol: "stop.fill",
                        label: String(
                            localized: "Play from the stop", bundle: .module, comment: "Where listening stopped."))
                }
            }
            .padding(.vertical, 6)
        }

        private func moment(_ place: BookPlace, symbol: String, label: String) -> some View {
            let time = AudioTime.clock(Ticks.duration(place.bookTicks))
            return Button {
                play(place)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.footnote)
                    Text(time).monospacedDigit()
                }
                .foregroundStyle(.tint)
                .frame(minHeight: 36)
                .contentShape(.rect)
            }
            // Each button takes its own taps, which a list would otherwise give to both.
            .buttonStyle(.plain)
            .accessibilityLabel("\(label), \(time)")
        }
    }

    /// What a book's empty list says.
    private struct BookListEmpty: View {
        let text: String

        var body: some View {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
    }

    /// The player's bookmark button: marks the moment at once, then offers to name it.
    struct BookmarkButton: View {
        let audio: AudioEngine
        @State private var added: Bookmark?
        @State private var addedTo = ""
        @State private var isNaming = false
        @State private var name = ""
        @State private var taps = 0

        var body: some View {
            Button(action: add) {
                Image(systemName: "bookmark")
                    .font(.title3)
                    .symbolEffect(.bounce, value: taps)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .sensoryFeedback(.success, trigger: taps)
            .accessibilityLabel(
                String(localized: "Add Bookmark", bundle: .module, comment: "Button that marks this moment in a book.")
            )
            .alert(
                String(
                    localized: "Bookmark Added", bundle: .module, comment: "Title after marking a moment in a book."),
                isPresented: $isNaming, presenting: added
            ) { bookmark in
                TextField(
                    String(localized: "Name (optional)", bundle: .module, comment: "A new bookmark's name."),
                    text: $name)
                Button(String(localized: "Done", bundle: .module, comment: "Button that keeps a new bookmark.")) {
                    if !name.isEmpty { audio.journal.rename(bookmark, to: name, in: addedTo) }
                }
                Button(
                    String(localized: "Delete Bookmark", bundle: .module, comment: "Menu item."), role: .destructive
                ) {
                    audio.journal.remove(bookmark, from: addedTo)
                }
            } message: { bookmark in
                Text(AudioTime.clock(Ticks.duration(bookmark.place.bookTicks)))
            }
        }

        private func add() {
            guard let bookID = audio.bookID, let place = audio.bookPlace,
                let bookmark = audio.journal.addBookmark(at: place, in: bookID)
            else { return }
            added = bookmark
            addedTo = bookID
            name = ""
            taps += 1
            isNaming = true
        }
    }
#endif
