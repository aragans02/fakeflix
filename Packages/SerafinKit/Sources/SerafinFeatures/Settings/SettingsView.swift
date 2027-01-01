import AVFoundation
import Foundation
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

/// The Settings tab: accounts first, then a page each for the look, video, music, books, downloads and data, and the
/// lock and the app's details, which are short enough to stay here.
struct SettingsView: View {
    @Environment(AppSession.self) private var session
    @AppStorage(Accent.storageKey) private var accent = Accent.standard
    @AppStorage(OpeningIntro.key) private var playsIntro = true

    var body: some View {
        Form {
            AccountsSection()
            Section {
                NavigationLink(value: Route.accentColour) {
                    LabeledContent {
                        Text(accent.name)
                    } label: {
                        Label(AccentColourView.title, systemImage: "paintpalette")
                    }
                }
                Toggle(isOn: $playsIntro) {
                    Label(
                        String(
                            localized: "Opening Animation", bundle: .module,
                            comment: "Settings toggle: the animated F and its sound when Fakeflix opens."),
                        systemImage: "sparkles.tv")
                }
            }
            Section {
                ForEach(SettingsPage.allCases) { page in
                    NavigationLink(value: Route.settings(page)) {
                        LabeledContent {
                            Text(value(of: page))
                        } label: {
                            Label(page.title, systemImage: page.systemImage)
                        }
                    }
                }
            }
            LockSection()
            OutsideSearchSection()
            AboutSection()
            #if DEBUG
                DesignSection()
            #endif
        }
        .readableWidth()
        .navigationTitle(String(localized: "Settings", bundle: .module, comment: "Title of the settings screen."))
        .task {
            await session.refreshServerNames()
        }
    }

    /// What a page's row says at its end: the room downloads take, and nothing for the others.
    private func value(of page: SettingsPage) -> String {
        guard page == .downloads else { return "" }
        let used = (session.downloads?.usedBytes ?? 0) + (session.audioDownloads?.usedBytes ?? 0)
        return used > 0 ? used.formatted(.byteCount(style: .file)) : ""
    }
}

/// The pages Settings' choices are grouped into.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case video, music, books, downloads, data

    var id: Self { self }

    var title: String {
        switch self {
        case .video:
            String(localized: "Films and Shows", bundle: .module, comment: "Settings page: how video plays.")
        case .music: String(localized: "Music", bundle: .module, comment: "Settings section header.")
        case .books: String(localized: "Books", bundle: .module, comment: "Settings section header.")
        case .downloads: DownloadsView.title
        case .data:
            String(
                localized: "Data and Storage", bundle: .module,
                comment: "Settings page: loading ahead, diagnostics and the cache.")
        }
    }

    var systemImage: String {
        switch self {
        case .video: "play.rectangle"
        case .music: "music.note"
        case .books: "headphones"
        case .downloads: "arrow.down.circle"
        case .data: "internaldrive"
        }
    }
}

/// One page of Settings.
struct SettingsPageView: View {
    let page: SettingsPage
    @Environment(AppSession.self) private var session

    var body: some View {
        Form {
            switch page {
            case .video:
                PlaybackSection(server: session.account?.server, isOneOfSeveral: session.servers.count > 1)
                    // Each server keeps its own caps, so another server's section starts afresh.
                    .id(session.account?.server.id)
                DeliverySection()
            case .music:
                MusicSettingsSection()
            case .books:
                BooksSection()
            case .downloads:
                if let downloads = session.downloads {
                    DownloadsSection(downloads: downloads)
                }
                if let audioDownloads = session.audioDownloads {
                    AudioDownloadsSection(downloads: audioDownloads)
                }
            case .data:
                DataLoadingSection()
                LearningSection()
                StorageSection()
            }
        }
        .readableWidth()
        .navigationTitle(page.title)
    }
}

/// The privacy policy and support pages, the licenses, and the version.
private struct AboutSection: View {
    var body: some View {
        Section(String(localized: "About", bundle: .module, comment: "Settings section header.")) {
            if let privacyPolicy = Website.privacyPolicy {
                Link(destination: privacyPolicy) {
                    Text(
                        String(
                            localized: "Privacy Policy", bundle: .module,
                            comment: "Settings row that opens Fakeflix's privacy policy on its website."))
                }
            }
            if let support = Website.support {
                Link(destination: support) {
                    Text(
                        String(
                            localized: "Support", bundle: .module,
                            comment: "Settings row that opens Fakeflix's support page on its website."))
                }
            }
            NavigationLink(value: Route.licences) {
                Text(
                    String(
                        localized: "Licenses", bundle: .module,
                        comment: "Title of the licenses screen, and its row in Settings."))
            }
            LabeledContent(
                String(
                    localized: "Version", bundle: .module,
                    comment:
                        "Settings row showing a version: the app's in Settings, or a package's on the licences screen."
                ),
                value: Self.version
            )
        }
    }

    /// The app version and build, such as "0.1.0 (1)".
    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }
}

/// Fakeflix's own pages on its website.
enum Website {
    /// What Fakeflix keeps, where, and what reaches anyone else: nothing reaches the developer.
    static let privacyPolicy: URL? = nil
    /// Help with Fakeflix, and how to reach the developer.
    static let support = URL(string: "https://github.com/timsullivan2019/serafin")
}

/// Audio and subtitles, which marked stretches skip by themselves, the current server's streaming caps on Wi-Fi and
/// cellular, and whether putting the player away carries a playing video on in Picture in Picture.
private struct PlaybackSection: View {
    let server: Server?
    let isOneOfSeveral: Bool
    @AppStorage private var wifiQuality: PlaybackQuality
    @AppStorage private var cellularQuality: PlaybackQuality
    @AppStorage private var minimizesToPictureInPicture: Bool

    /// Creates the section for `server`'s caps, or for the caps every server shares when there's no server, as in
    /// previews.
    init(server: Server?, isOneOfSeveral: Bool, defaults: UserDefaults = .standard) {
        self.server = server
        self.isOneOfSeveral = isOneOfSeveral
        func storage(onCellular: Bool) -> AppStorage<PlaybackQuality> {
            let saved = PlaybackQuality.saved(onCellular: onCellular, server: server?.id, in: defaults)
            let key =
                server.map { PlaybackQuality.key(onCellular: onCellular, server: $0.id) }
                ?? (onCellular ? PlaybackQuality.cellularKey : PlaybackQuality.wifiKey)
            return AppStorage(wrappedValue: saved, key, store: defaults)
        }
        _wifiQuality = storage(onCellular: false)
        _cellularQuality = storage(onCellular: true)
        _minimizesToPictureInPicture = AppStorage(
            wrappedValue: PlaybackCoordinator.minimizesToPictureInPicture(in: defaults),
            PlaybackCoordinator.minimizesToPictureInPictureKey, store: defaults)
    }

    var body: some View {
        Section {
            NavigationLink(value: Route.audioAndSubtitles) {
                Text(AudioAndSubtitlesView.title)
            }
            NavigationLink(value: Route.skipSegments) {
                Text(SkipSegmentsView.title)
            }
            Picker(
                String(localized: "Quality at Home", bundle: .module, comment: "Settings row: streaming cap when the server is reached at home."),
                selection: $wifiQuality
            ) {
                ForEach(PlaybackQuality.allCases) { Text($0.title).tag($0) }
            }
            .rebuiltForAccent()
            Picker(
                String(localized: "Quality Away from Home", bundle: .module, comment: "Settings row: streaming cap on mobile data or when the server is reached over the internet."),
                selection: $cellularQuality
            ) {
                ForEach(PlaybackQuality.allCases) { Text($0.title).tag($0) }
            }
            .rebuiltForAccent()
            Toggle(
                String(
                    localized: "Minimize to Picture in Picture", bundle: .module,
                    comment:
                        "Settings switch: putting the player away while a video plays or is paused carries it on in Picture in Picture."
                ),
                isOn: $minimizesToPictureInPicture
            )
        } header: {
            Text(String(localized: "Playback", bundle: .module, comment: "Settings section header."))
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        let caps = String(
            localized: "Lower caps use less data. The server converts anything above the cap.",
            bundle: .module,
            comment: "Settings footer under the streaming quality caps."
        )
        guard isOneOfSeveral, let server else { return caps }
        return String(
            localized: "\(caps) These caps are for \(server.displayName); each server keeps its own.",
            bundle: .module,
            comment: "Settings footer under the streaming quality caps with more than one server: the caps, then whose."
        )
    }
}

/// The optional lock: Face ID, Touch ID or the passcode when Fakeflix opens, and how long it may sit in the background
/// before it asks again. Changing either needs the owner to confirm.
private struct LockSection: View {
    @Environment(AppLock.self) private var lock: AppLock?

    var body: some View {
        if let lock {
            let check = lock.check
            Section {
                Toggle(
                    check.settingTitle,
                    isOn: Binding(get: { lock.isEnabled }, set: { on in Task { await lock.setEnabled(on) } })
                )
                .disabled(check == .unavailable || lock.isConfirming)
                if lock.isEnabled {
                    Picker(
                        String(
                            localized: "Lock Again", bundle: .module, comment: "Settings row: the lock's grace period."),
                        selection: Binding(get: { lock.grace }, set: { lock.setGrace($0) })
                    ) {
                        ForEach(LockGrace.allCases) { Text($0.title).tag($0) }
                    }
                    .rebuiltForAccent()
                }
            } header: {
                Text(String(localized: "Privacy", bundle: .module, comment: "Settings section header."))
            } footer: {
                Text(footer(lock: lock, check: check))
            }
        }
    }
}

extension LockSection {
    private func footer(lock: AppLock, check: OwnerCheck) -> String {
        if check == .unavailable {
            String(
                localized: "Set a passcode in the Settings app to lock Fakeflix.", bundle: .module,
                comment: "Settings footer when the device has no passcode.")
        } else if lock.isEnabled {
            String(
                localized:
                    "Fakeflix locks when it opens, and again once it has been in the background for this long. Spotlight and Siri don't show your library while the lock is on.",
                bundle: .module, comment: "Settings footer under the lock while it's on.")
        } else {
            String(
                localized:
                    "Keeps your library private when someone else picks up this device, and out of Spotlight and Siri.",
                bundle: .module, comment: "Settings footer under the lock while it's off.")
        }
    }
}

/// Whether search may ask services outside the user's own server.
private struct OutsideSearchSection: View {
    @AppStorage(OutsideSearch.key) private var isOn = true

    var body: some View {
        Section {
            Toggle(
                String(
                    localized: "Search Outside Services", bundle: .module,
                    comment: "Settings switch: whether search also asks Apple, Deezer, Lidarr and Wikipedia."),
                isOn: $isOn)
        } header: {
            Text(String(localized: "Search", bundle: .module, comment: "Title of the search tab."))
        } footer: {
            Text(
                String(
                    localized:
                        "Sends what you type in search to Apple, Deezer and Lidarr to find music you don't have, and sometimes to Wikipedia to check a spelling. When it's off, search only uses your own server.",
                    bundle: .module, comment: "Settings footer under Search Outside Services."))
        }
    }
}

/// Every server with its signed-in accounts: switch between them, add one, sign out, or remove a server.
private struct AccountsSection: View {
    @Environment(AppSession.self) private var session
    @State private var serverToRemove: Server?
    @State private var failure: UserMessage?

    var body: some View {
        ForEach(session.servers) { server in
            Section {
                ForEach(server.users) { user in
                    accountRow(user, on: server)
                }
                NavigationLink(value: Route.signIn(server)) {
                    Label(
                        String(
                            localized: "Add Account", bundle: .module, comment: "Settings row: sign in another user."),
                        systemImage: "person.crop.circle.badge.plus"
                    )
                }
                NavigationLink(value: Route.serverAddresses(serverID: server.id)) {
                    LabeledContent {
                        Text(AddressKindText.kind(ServerAddressKind(server.url)))
                    } label: {
                        Label(ServerAddressesView.title, systemImage: "network")
                    }
                }
                Button(role: .destructive) {
                    serverToRemove = server
                } label: {
                    Label(
                        String(localized: "Remove Server", bundle: .module, comment: "Settings row."),
                        systemImage: "trash"
                    )
                }
                .tint(.red)
                // On the row itself, so the dialog's popover points at the button that asked.
                .confirmationDialog(
                    String(
                        localized: "Remove this server?", bundle: .module, comment: "Title of the remove server dialog."
                    ),
                    isPresented: Binding(
                        get: { serverToRemove?.id == server.id },
                        set: { if !$0 { serverToRemove = nil } }),
                    titleVisibility: .visible
                ) {
                    Button(
                        String(
                            localized: "Remove \(server.displayName)", bundle: .module,
                            comment: "Button that removes a server."
                        ),
                        role: .destructive
                    ) {
                        Task { await run { try await session.remove(server) } }
                    }
                } message: {
                    Text(
                        String(
                            localized: "Everyone signed in to it on this device is signed out.",
                            bundle: .module,
                            comment: "Message in the remove server dialog."
                        )
                    )
                }
            } header: {
                Text(server.displayName)
            } footer: {
                ServerAddressLine(url: server.url)
            }
        }
        Section {
            NavigationLink(value: Route.addServer) {
                Label(
                    String(
                        localized: "Add Server", bundle: .module,
                        comment: "Title of the add server screen, and its row in Settings."),
                    systemImage: "plus"
                )
            }
        } footer: {
            if let failure {
                FailureMessage(message: failure)
            }
        }
    }

    private func accountRow(_ user: ServerUser, on server: Server) -> some View {
        let key = SessionKey(serverID: server.id, userID: user.id)
        let isCurrent = session.account?.key == key
        return Button {
            Task { await run { try await session.switchTo(key) } }
        } label: {
            HStack {
                Label(user.name, systemImage: "person.crop.circle")
                    .foregroundStyle(.textPrimary)
                Spacer()
                if isCurrent {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
        }
        .disabled(isCurrent)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .swipeActions {
            Button(role: .destructive) {
                Task { await run { try await session.signOut(key) } }
            } label: {
                Label(
                    String(
                        localized: "Sign Out", bundle: .module, comment: "Button that signs a user out on this device."),
                    systemImage: "rectangle.portrait.and.arrow.right"
                )
            }
            .tint(.red)
        }
        .contextMenu {
            Button(role: .destructive) {
                Task { await run { try await session.signOut(key) } }
            } label: {
                Label(
                    String(
                        localized: "Sign Out", bundle: .module, comment: "Button that signs a user out on this device."),
                    systemImage: "rectangle.portrait.and.arrow.right"
                )
            }
        }
    }

    private func run(_ change: () async throws -> Void) async {
        do {
            failure = nil
            try await change()
        } catch {
            failure = UserMessage(error)
        }
    }
}

/// A server's address under its section: a lock for HTTPS, or "Local network" for plain HTTP, which Fakeflix allows
/// only on the user's own network and only after a warning, so it's plain why the server was accepted.
private struct ServerAddressLine: View {
    let url: URL

    var body: some View {
        switch try? TransportPolicy.security(of: url) {
        case .encrypted:
            Label {
                Text(address)
            } icon: {
                Image(systemName: "lock.fill")
                    .accessibilityLabel(
                        String(
                            localized: "Encrypted", bundle: .module,
                            comment: "Spoken for the lock beside an HTTPS server's address in Settings."))
            }
            .accessibilityElement(children: .combine)
        case .unencryptedOnPrivateNetwork:
            VStack(alignment: .leading, spacing: 2) {
                Text(address)
                Text(
                    String(
                        localized: "Local network", bundle: .module,
                        comment:
                            "Under a plain HTTP server's address in Settings: it's allowed because it's on the user's own network."
                    )
                )
                .font(.caption)
            }
            .accessibilityElement(children: .combine)
        case nil:
            Text(address)
        }
    }

    /// The address without its scheme, which the lock or the caption already gives, such as "media.example.com" or
    /// "192.168.1.20:8096".
    private var address: String {
        var text = url.absoluteString
        if let scheme = url.scheme, text.hasPrefix("\(scheme)://") {
            text.removeFirst(scheme.count + 3)
        }
        if text.hasSuffix("/") {
            text.removeLast()
        }
        return text
    }
}

/// The three ways a video can reach the player, in the words the player's audio and subtitle sheet uses.
private struct DeliverySection: View {
    var body: some View {
        Section {
            ForEach(PlaybackDelivery.allCases, id: \.self) { delivery in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(delivery.title)
                        Text(delivery.explanation)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: delivery.systemImage)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text(String(localized: "How Videos Play", bundle: .module, comment: "Settings section header."))
        } footer: {
            Text(
                String(
                    localized: "The player's Audio and Subtitles sheet shows which one is happening.",
                    bundle: .module,
                    comment: "Settings footer under the ways a video can play."
                )
            )
        }
    }
}

/// The downloads, as a row that opens them with the space they take, the quality they're made at, and whether they
/// may use cellular data.
private struct DownloadsSection: View {
    let downloads: DownloadCenter
    @AppStorage(DownloadCenter.cellularKey) private var usesCellular = false
    @AppStorage(DownloadCenter.qualityKey) private var quality = PlaybackQuality.maximum

    var body: some View {
        Section {
            NavigationLink(value: Route.downloads) {
                LabeledContent(DownloadsView.title, value: DownloadRow.size(downloads.usedBytes))
            }
            Picker(
                String(
                    localized: "Download Quality", bundle: .module,
                    comment: "Settings row: the most bandwidth a downloaded video may take."),
                selection: $quality
            ) {
                ForEach(PlaybackQuality.allCases) { Text($0.title).tag($0) }
            }
            .rebuiltForAccent()
            Toggle(
                String(
                    localized: "Download over Cellular", bundle: .module,
                    comment: "Settings switch that lets downloads use cellular data."),
                isOn: $usesCellular)
        } footer: {
            Text(
                String(
                    localized:
                        "Below Maximum, your server converts videos above the download quality, so they take less space. Downloads are kept on this device only, not in your backups, and are removed when you sign out.",
                    bundle: .module,
                    comment: "Settings footer under the download quality and the downloads row."))
        }
    }
}

/// Clearing the cached artwork, saved Home and library answers.
/// Whether Fakeflix learns what the user likes, and starting again.
private struct LearningSection: View {
    @Environment(AppSession.self) private var session
    @AppStorage(HabitStore.learningKey) private var isLearning = true
    @State private var isConfirming = false
    @State private var startCount = 0

    var body: some View {
        Section {
            Toggle(
                String(localized: "Learn What I Like", bundle: .module, comment: "Setting toggle."), isOn: $isLearning)
            Button(role: .destructive) {
                isConfirming = true
            } label: {
                LabeledContent {
                    if startCount > 0 {
                        Text(
                            String(
                                localized: "Started Again", bundle: .module,
                                comment: "Shown after forgetting what was learnt about the user."))
                    }
                } label: {
                    Text(String(localized: "Start Again", bundle: .module, comment: "Settings button."))
                }
            }
            .confirmationDialog(
                String(
                    localized: "Forget what Fakeflix has learnt about you?", bundle: .module,
                    comment: "Asks before forgetting."),
                isPresented: $isConfirming, titleVisibility: .visible
            ) {
                Button(
                    String(localized: "Start Again", bundle: .module, comment: "Settings button."), role: .destructive
                ) {
                    Task { await startAgain() }
                }
            }
            .sensoryFeedback(.success, trigger: startCount)
        } header: {
            Text(String(localized: "Suggestions", bundle: .module, comment: "Settings section header."))
        } footer: {
            Text(
                String(
                    localized:
                        "Fakeflix notices what you play, skip and watch, and when, to choose your mixes, the DJ's songs, and movies and shows to suggest. What it learns stays on this iPhone.",
                    bundle: .module, comment: "Settings footer under Learn What I Like."))
        }
    }

    private func startAgain() async {
        guard let userID = session.account?.user.id else { return }
        await HabitStore.shared.startAgain(for: userID)
        await session.forgetSuggestedTitles()
        startCount += 1
    }
}

private struct StorageSection: View {
    @Environment(AppSession.self) private var session
    @State private var clearCount = 0

    var body: some View {
        Section {
            Button {
                Task {
                    await session.clearCaches()
                    await TallCovers.shared.clear()
                    clearCount += 1
                }
            } label: {
                LabeledContent {
                    if clearCount > 0 {
                        Text(String(localized: "Cleared", bundle: .module, comment: "Shown after clearing the cache."))
                    }
                } label: {
                    Text(String(localized: "Clear Cache", bundle: .module, comment: "Settings button."))
                }
            }
            .sensoryFeedback(.success, trigger: clearCount)
        } header: {
            Text(String(localized: "Storage", bundle: .module, comment: "Settings section header."))
        } footer: {
            Text(
                String(
                    localized:
                        "Removes saved artwork, and the copy of Home that shows when your server can't be reached. Both download again as you browse.",
                    bundle: .module,
                    comment: "Settings footer under Clear Cache."
                )
            )
        }
    }
}

#if DEBUG
    /// Links to the design module's galleries, in debug builds only.
    private struct DesignSection: View {
        var body: some View {
            Section {
                NavigationLink {
                    ComponentGallery()
                } label: {
                    Text(verbatim: "Component Gallery")
                }
                NavigationLink {
                    TokensPreview()
                } label: {
                    Text(verbatim: "Design Tokens")
                }
                NavigationLink {
                    MockMediaPreview()
                } label: {
                    Text(verbatim: "Sample Media")
                }
            } header: {
                Text(verbatim: "Design (debug builds only)")
            }
        }
    }
#endif

#if DEBUG
    #Preview("Light") {
        TabStack { SettingsView() }
            .environment(AppSession.preview())
    }

    #Preview("Dark") {
        TabStack { SettingsView() }
            .environment(AppSession.preview())
            .preferredColorScheme(.dark)
    }

    #Preview("Largest text") {
        TabStack { SettingsView() }
            .environment(AppSession.preview())
            .dynamicTypeSize(.accessibility5)
    }
#endif

/// How music plays: whether the DJ speaks.
private struct MusicSettingsSection: View {
    @AppStorage("uk.aragan.fakeflix.dj.voice") private var djVoice = true
    @AppStorage(AudioEngine.crossfadeKey) private var crossfade = 0

    var body: some View {
        Section {
            Picker(selection: $crossfade) {
                Text(String(localized: "Off", bundle: .module, comment: "Crossfade off: songs play back to back."))
                    .tag(0)
                ForEach([2, 4, 6, 8, 10, 12], id: \.self) { seconds in
                    Text(String(localized: "\(seconds) seconds", bundle: .module, comment: "Crossfade length."))
                        .tag(seconds)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Crossfade", bundle: .module, comment: "Setting: overlap between songs."))
                    Text(
                        String(
                            localized: "Songs fade into each other. Off, they still play back to back with no gap.",
                            bundle: .module, comment: "Explanation under the crossfade setting."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: $djVoice) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "DJ Voice", bundle: .module, comment: "Setting toggle."))
                    Text(
                        String(
                            localized: "The DJ introduces each set of songs. Off, it just plays them.", bundle: .module,
                            comment: "Explanation under the DJ voice toggle."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            #if os(iOS)
                NavigationLink {
                    EqualiserView()
                } label: {
                    LabeledContent(
                        String(localized: "Equaliser", bundle: .module, comment: "Settings row that opens the equaliser."),
                        value: Equaliser.shared.isOn
                            ? (Equaliser.shared.preset?.title
                                ?? String(localized: "Custom", bundle: .module, comment: "Equaliser set by hand."))
                            : String(localized: "Off", bundle: .module, comment: "Equaliser is off."))
                }
                if djVoice {
                    NavigationLink {
                        DJVoicePicker()
                    } label: {
                        LabeledContent(
                            String(localized: "DJ's Voice", bundle: .module, comment: "Setting: which voice the DJ uses."),
                            value: DJVoices.chosen?.name ?? "")
                    }
                }
            #endif
        }
    }
}

#if os(iOS)
    /// The voices the DJ can use, the most natural first, each with a preview; and where to get better ones.
    private struct DJVoicePicker: View {
        @AppStorage(DJVoices.key) private var chosenID = ""
        @State private var voices = DJVoices.all
        @State private var speaker = DJVoice()

        var body: some View {
            List {
                if !DJVoices.hasNaturalVoice {
                    Section {
                        Label(
                            String(
                                localized: "Only basic voices are on this iPhone, which sound robotic. For a natural voice, download a Premium or Enhanced English (UK) voice, then choose it here.",
                                bundle: .module, comment: "Advice when no natural voice is installed."),
                            systemImage: "waveform.badge.exclamationmark")
                    }
                }
                Section {
                    ForEach(voices, id: \.identifier) { voice in
                        HStack {
                            Button {
                                chosenID = voice.identifier
                                preview(voice)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(voice.name).foregroundStyle(.primary)
                                    Text("\(DJVoices.quality(voice)) · \(DJVoices.region(voice))")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            if voice.identifier == (DJVoices.chosen?.identifier ?? "") {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                            Button {
                                preview(voice)
                            } label: {
                                Image(systemName: "play.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(String(localized: "Preview", bundle: .module, comment: "Plays a sample of a voice."))
                        }
                    }
                } footer: {
                    Text(
                        String(
                            localized: "More voices: iOS Settings › Accessibility › Spoken Content › Voices › English. Premium voices sound the most natural. New ones show here once downloaded.",
                            bundle: .module, comment: "Where to download more voices."))
                }
            }
            .navigationTitle(String(localized: "DJ's Voice", bundle: .module, comment: "Screen title."))
            .onAppear { voices = DJVoices.all }
        }

        private func preview(_ voice: AVSpeechSynthesisVoice) {
            speaker.say("Hey, it's your DJ. Up next, some songs you've had on repeat lately.", voice: voice) {}
        }
    }
#endif

/// How books play: skip lengths, going back after a pause, speeds, sleep timers, the scrubber, and keeping the screen
/// on.
private struct BooksSection: View {
    @AppStorage(BookPreferences.skipBackKey) private var skipBack = 15
    @AppStorage(BookPreferences.skipForwardKey) private var skipForward = 30
    @AppStorage(BookPreferences.interruptionRewindKey) private var interruptionRewind = BookPreferences.defaultRewind
    @AppStorage(BookPreferences.smartRewindKey) private var smartRewind = BookPreferences.defaultRewind
    // Read so the row shows a change made on its page.
    @AppStorage(BookPreferences.ratesKey) private var rates = ""
    @AppStorage(BookPreferences.wholeBookScrubberKey) private var wholeBook = false
    @AppStorage(BookPreferences.keepAwakeKey) private var keepAwake = false

    var body: some View {
        Section {
            Picker(String(localized: "Skip Back", bundle: .module, comment: "Setting: how far Back goes."), selection: $skipBack) {
                ForEach(BookPreferences.skipChoices, id: \.self) { Text(seconds($0)).tag($0) }
            }
            Picker(
                String(localized: "Skip Forward", bundle: .module, comment: "Setting: how far Forward goes."),
                selection: $skipForward
            ) {
                ForEach(BookPreferences.skipChoices, id: \.self) { Text(seconds($0)).tag($0) }
            }
            rewindPicker(
                String(
                    localized: "Rewind After Interruptions", bundle: .module,
                    comment: "Setting: how far a book goes back after a call or directions."),
                String(
                    localized: "When a call or spoken directions pause a book.", bundle: .module,
                    comment: "Explanation under Rewind After Interruptions."),
                selection: $interruptionRewind)
            rewindPicker(
                String(
                    localized: "Smart Rewind", bundle: .module,
                    comment: "Setting: how far a book goes back after a long pause."),
                String(
                    localized: "When a book has been paused for 10 minutes or longer.", bundle: .module,
                    comment: "Explanation under Smart Rewind."),
                selection: $smartRewind)
            NavigationLink {
                BookSpeedsView()
            } label: {
                LabeledContent(
                    String(localized: "Speeds", bundle: .module, comment: "Setting: which playback speeds show."),
                    value: speeds)
            }
            NavigationLink {
                SleepTimersView()
            } label: {
                LabeledContent(
                    String(localized: "Sleep Timers", bundle: .module, comment: "Setting: which sleep timers show."),
                    value: BookPreferences.sleepTimers.map(String.init).joined(separator: ", ") + " min")
            }
            Toggle(isOn: $wholeBook) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Whole-Book Scrubber", bundle: .module, comment: "Setting toggle."))
                    Text(
                        String(
                            localized: "The scrubber spans the whole book instead of the chapter.", bundle: .module,
                            comment: "Explanation under the whole-book scrubber toggle."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: $keepAwake) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Keep Screen On", bundle: .module, comment: "Setting toggle."))
                    Text(
                        String(
                            localized: "The screen doesn't lock while a book plays.", bundle: .module,
                            comment: "Explanation under the keep screen on toggle."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var speeds: String {
        _ = rates
        return BookPreferences.rates.map(AudioTime.speed).joined(separator: ", ")
    }

    /// Off or a length, with a line saying when it applies.
    private func rewindPicker(_ title: String, _ explanation: String, selection: Binding<Int>) -> some View {
        Picker(selection: selection) {
            Text(String(localized: "Off", bundle: .module, comment: "A setting that's turned off.")).tag(0)
            ForEach(BookPreferences.skipChoices, id: \.self) { Text(seconds($0)).tag($0) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func seconds(_ value: Int) -> String {
        String(localized: "\(value) seconds", bundle: .module, comment: "A skip length.")
    }
}

/// Which speeds the book player offers: swipe or tap Edit to take one away, type one to add it.
private struct BookSpeedsView: View {
    @State private var rates = BookPreferences.rates
    @State private var typed = ""

    private var new: Float? { BookPreferences.rate(from: typed) }

    var body: some View {
        List {
            Section {
                ForEach(rates, id: \.self) { Text(AudioTime.speed($0)) }
                    .onDelete { offsets in
                        rates.remove(atOffsets: offsets)
                        BookPreferences.rates = rates
                    }
                    // One always stays.
                    .deleteDisabled(rates.count < 2)
            }
            Section {
                TextField(
                    String(localized: "New speed, such as 1.35", bundle: .module, comment: "Field for a playback speed."),
                    text: $typed
                )
                #if os(iOS)
                    .keyboardType(.decimalPad)
                #endif
                Button(String(localized: "Add", bundle: .module, comment: "Button that adds a playback speed.")) {
                    guard let new else { return }
                    withAnimation(.snappy) { rates = Set(rates + [new]).sorted() }
                    BookPreferences.rates = rates
                    typed = ""
                }
                .disabled(new == nil)
            } footer: {
                Text(
                    String(
                        localized: "From \(AudioTime.speed(BookPreferences.rateLimits.lowerBound)) to \(AudioTime.speed(BookPreferences.rateLimits.upperBound)).",
                        bundle: .module, comment: "The slowest and fastest playback speeds that can be added."))
            }
        }
        .navigationTitle(String(localized: "Speeds", bundle: .module, comment: "Setting: which playback speeds show."))
        #if os(iOS)
            .toolbar { EditButton() }
        #endif
    }
}

/// Which sleep timers the book player offers.
private struct SleepTimersView: View {
    @State private var chosen = Set(BookPreferences.sleepTimers)

    var body: some View {
        List {
            Section {
                ForEach(BookPreferences.sleepTimerChoices, id: \.self) { minutes in
                    Button {
                        if chosen.contains(minutes) {
                            if chosen.count > 1 { chosen.remove(minutes) }
                        } else {
                            chosen.insert(minutes)
                        }
                        BookPreferences.sleepTimers = Array(chosen)
                    } label: {
                        HStack {
                            Text(String(localized: "\(minutes) minutes", bundle: .module, comment: "A sleep timer."))
                                .foregroundStyle(.primary)
                            Spacer()
                            if chosen.contains(minutes) {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                }
            } footer: {
                Text(
                    String(
                        localized: "End of Chapter is always offered too.", bundle: .module,
                        comment: "Footer under the sleep timer choices."))
            }
            Section {
                Text(
                    String(
                        localized: "AirPods 4, AirPods Pro 2 and later can pause a book when you fall asleep. With them connected, open iOS Settings, tap their name, and turn on Pause Media When Falling Asleep.",
                        bundle: .module, comment: "How to have AirPods pause playback when the listener falls asleep.")
                )
                .font(.callout)
            } header: {
                Text(
                    String(localized: "Falling Asleep", bundle: .module, comment: "Heading over how AirPods notice sleep."))
            }
        }
        .navigationTitle(String(localized: "Sleep Timers", bundle: .module, comment: "Screen title."))
    }
}

/// The songs and books saved on this device: how much room they take, and deleting them.
private struct AudioDownloadsSection: View {
    let downloads: AudioDownloads
    @State private var confirming = false

    var body: some View {
        Section {
            LabeledContent(
                String(localized: "Downloaded Music and Books", bundle: .module, comment: "Settings row."),
                value: downloads.usedBytes.formatted(.byteCount(style: .file)))
            if !downloads.saved.isEmpty {
                Button(String(localized: "Delete All Music and Book Downloads", bundle: .module, comment: "Button."), role: .destructive) {
                    confirming = true
                }
                .confirmationDialog(
                    String(localized: "Delete every downloaded song and book?", bundle: .module, comment: "Confirmation title."),
                    isPresented: $confirming, titleVisibility: .visible
                ) {
                    Button(String(localized: "Delete All", bundle: .module, comment: "Confirmation button."), role: .destructive) {
                        downloads.deleteAll()
                    }
                }
            }
        } footer: {
            Text(
                String(
                    localized: "They use mobile data only if film and show downloads may.", bundle: .module,
                    comment: "Footer under the audio downloads."))
        }
    }
}
