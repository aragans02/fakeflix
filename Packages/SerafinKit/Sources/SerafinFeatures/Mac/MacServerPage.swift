#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import Observation
    import SerafinCore
    import SerafinDesign
    import SerafinPlayback
    import SwiftUI

    /// The parts of the server's page.
    private enum ServerSection: String, CaseIterable, Identifiable {
        case overview, users, libraries, tasks, activity, devices, plugins, logs, web

        var id: Self { self }

        var title: String {
            switch self {
            case .overview: String(localized: "Overview", bundle: .module, comment: "Server page section.")
            case .users: String(localized: "Users", bundle: .module, comment: "Server page section.")
            case .libraries: String(localized: "Libraries", bundle: .module, comment: "Server page section.")
            case .tasks: String(localized: "Scheduled Tasks", bundle: .module, comment: "Server page section.")
            case .activity: String(localized: "Activity", bundle: .module, comment: "Server page section.")
            case .devices: String(localized: "Devices", bundle: .module, comment: "Server page section.")
            case .plugins: String(localized: "Plugins", bundle: .module, comment: "Server page section.")
            case .logs: String(localized: "Logs", bundle: .module, comment: "Server page section.")
            case .web:
                String(
                    localized: "All Settings", bundle: .module,
                    comment: "Server page section: the server's own web pages.")
            }
        }

        var symbol: String {
            switch self {
            case .overview: "gauge.with.dots.needle.33percent"
            case .users: "person.2"
            case .libraries: "books.vertical"
            case .tasks: "clock.arrow.circlepath"
            case .activity: "list.bullet.rectangle"
            case .devices: "laptopcomputer.and.iphone"
            case .plugins: "puzzlepiece.extension"
            case .logs: "doc.text"
            case .web: "globe"
            }
        }
    }

    /// Runs an administrator's request, and keeps what went wrong for an alert.
    @Observable @MainActor private final class ServerActions {
        var failure: UserMessage?
        /// Goes up after something changes, so the section showing loads again.
        private(set) var revision = 0
        let client: JellyfinClient

        init(client: JellyfinClient) { self.client = client }

        /// Reads something, or returns nil when the server doesn't answer.
        func read<Value: Sendable>(_ request: (JellyfinClient) async throws -> Value) async -> Value? {
            do {
                return try await request(client)
            } catch is CancellationError {
                return nil
            } catch {
                if !Task.isCancelled { failure = UserMessage(SerafinError.translating(error, statuses: [:])) }
                return nil
            }
        }

        /// Reads something again and again while a section shows. One missed answer isn't worth an alert.
        func poll<Value: Sendable>(_ request: (JellyfinClient) async throws -> Value) async -> Value? {
            try? await request(client)
        }

        func run(_ request: @escaping (JellyfinClient) async throws -> Void) {
            Task {
                do {
                    try await request(client)
                } catch {
                    failure = UserMessage(SerafinError.translating(error, statuses: [:]))
                }
                revision += 1
            }
        }
    }

    /// The server, for whoever looks after it: what it's doing and the everyday jobs in Fakeflix's own screens, and
    /// every other setting in the server's own pages. Anyone else gets the server's web app.
    struct MacServerPage: View {
        @Environment(AppSession.self) private var session
        @State private var section = ServerSection.overview
        @State private var isAdministrator: Bool?
        @State private var actions: ServerActions?
        @State private var hasOpenedWeb = false

        private static let top: CGFloat = 54

        var body: some View {
            HStack(spacing: Spacing.xSmall) {
                if isAdministrator == true {
                    sidebar.frame(width: 230).macPanel()
                }
                ZStack {
                    if let actions, isAdministrator == true, section != .web {
                        native(actions).id(section)
                    }
                    // Kept once it's open, so coming back to it finds it as it was.
                    if hasOpenedWeb || isAdministrator == false {
                        let isShowing = section == .web || isAdministrator == false
                        ServerWebPages(isAdministrator: isAdministrator == true)
                            .opacity(isShowing ? 1 : 0)
                            .allowsHitTesting(isShowing)
                            .accessibilityHidden(!isShowing)
                    }
                    if isAdministrator == nil { ProgressView() }
                }
                .frame(maxWidth: .infinity)
                .macPanel()
            }
            .padding([.horizontal, .bottom], Spacing.xSmall)
            .padding(.top, Self.top)
            .ignoresSafeArea(edges: .top)
            .background(Color.macWindow.ignoresSafeArea())
            .onChange(of: section) { if section == .web { hasOpenedWeb = true } }
            .task(id: session.account?.key) {
                isAdministrator = nil
                actions = session.client.map(ServerActions.init)
                isAdministrator = (try? await session.library?.isAdministrator()) ?? false
            }
            .alert(
                actions?.failure?.title ?? "",
                isPresented: Binding(get: { actions?.failure != nil }, set: { if !$0 { actions?.failure = nil } })
            ) {
                Button(String(localized: "OK", bundle: .module, comment: "Button that closes an alert.")) {}
            } message: {
                Text(actions?.failure?.message ?? "")
            }
        }

        private var sidebar: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.account?.server.displayName ?? "")
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, Spacing.small)
                        .padding(.bottom, Spacing.xSmall)
                    ForEach(ServerSection.allCases) { one in
                        if one == .web { Divider().padding(.vertical, Spacing.xSmall) }
                        ServerSidebarRow(section: one, isSelected: section == one) { section = one }
                    }
                }
                .padding(Spacing.small)
            }
        }

        @ViewBuilder private func native(_ actions: ServerActions) -> some View {
            switch section {
            case .overview: ServerOverview(actions: actions)
            case .users: ServerUsers(actions: actions)
            case .libraries: ServerLibraries(actions: actions)
            case .tasks: ServerTasks(actions: actions)
            case .activity: ServerActivity(actions: actions)
            case .devices: ServerDevices(actions: actions)
            case .plugins: ServerPlugins(actions: actions)
            case .logs: ServerLogs(actions: actions)
            case .web: EmptyView()
            }
        }
    }

    private struct ServerSidebarRow: View {
        let section: ServerSection
        let isSelected: Bool
        let open: () -> Void
        @State private var isPointerInside = false

        var body: some View {
            Button(action: open) {
                HStack(spacing: Spacing.small) {
                    Image(systemName: section.symbol).frame(width: 20)
                    Text(section.title)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .padding(.horizontal, Spacing.small)
                .frame(height: 34)
                .background(
                    .primary.opacity(isSelected ? 0.14 : isPointerInside ? 0.07 : 0),
                    in: .rect(cornerRadius: 8, style: .continuous)
                )
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isPointerInside = $0 }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    // MARK: - Shared pieces

    /// A section: its heading, with its buttons at the end, over its content.
    private struct ServerScreen<Buttons: View, Content: View>: View {
        let title: String
        @ViewBuilder let buttons: () -> Buttons
        @ViewBuilder let content: () -> Content

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.large) {
                    HStack(spacing: Spacing.xSmall) {
                        Text(title).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        buttons()
                    }
                    content()
                }
                .padding(Spacing.panel)
                .frame(maxWidth: 1100, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// Rows on one card, with a line between each.
    private struct ServerCard<Item: Identifiable, Row: View>: View {
        let items: [Item]
        @ViewBuilder let row: (Item) -> Row

        var body: some View {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    row(item)
                        .padding(.horizontal, Spacing.medium)
                        .padding(.vertical, Spacing.small)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.id != items.last?.id { Divider().padding(.leading, Spacing.medium) }
                }
            }
            .background(.primary.opacity(0.05), in: .rounded(.small))
        }
    }

    /// A title over a quieter line.
    private struct ServerLine: View {
        let title: String
        var detail: String?
        var detailIsWarning = false

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(detailIsWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                }
            }
        }
    }

    private struct ChipButton: View {
        let title: String
        var symbol: String?
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                HStack(spacing: 6) {
                    if let symbol { Image(systemName: symbol) }
                    Text(title)
                }
                .macChip()
            }
            .buttonStyle(.plain)
        }
    }

    extension Date {
        /// How long ago, such as "3 hr ago".
        fileprivate var ago: String { formatted(.relative(presentation: .named, unitsStyle: .abbreviated)) }
    }

    // MARK: - Overview

    private struct ServerOverview: View {
        let actions: ServerActions
        @State private var info: SystemInfo?
        @State private var counts: ItemCounts?
        @State private var storage: SystemStorageDto?
        @State private var sessions: [SessionInfoDto] = []
        @State private var confirming: Power?

        private enum Power: Identifiable {
            case restart, shutdown
            var id: Self { self }
        }

        private struct Stream: Identifiable {
            let id: String
            let session: SessionInfoDto
        }

        private struct Count: Identifiable {
            let id: String
            let value: Int
        }

        private struct Disk: Identifiable {
            let id: String
            let used: Int
            let free: Int
        }

        var body: some View {
            ServerScreen(title: ServerSection.overview.title) {
                ChipButton(
                    title: String(localized: "Scan Libraries", bundle: .module, comment: "Server button."),
                    symbol: "arrow.triangle.2.circlepath"
                ) { actions.run { _ = try await $0.send(Paths.refreshLibrary) } }
                Menu {
                    Button(String(localized: "Restart Server…", bundle: .module, comment: "Server menu item.")) {
                        confirming = .restart
                    }
                    Button(
                        String(localized: "Shut Down Server…", bundle: .module, comment: "Server menu item."),
                        role: .destructive
                    ) { confirming = .shutdown }
                } label: {
                    Image(systemName: "power").macChip()
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel(String(localized: "Power", bundle: .module, comment: "Server menu."))
            } content: {
                summary
                playing
                if !totals.isEmpty { tiles }
                if !disks.isEmpty { space }
            }
            .task {
                info = await actions.read { try await $0.send(Paths.getSystemInfo).value }
                counts = await actions.poll { try await $0.send(Paths.getItemCounts()).value }
                storage = await actions.poll { try await $0.send(Paths.getSystemStorage).value }
            }
            .task(id: actions.revision) {
                var parameters = Paths.GetSessionsParameters()
                parameters.activeWithinSeconds = 960
                while !Task.isCancelled {
                    if let found = await actions.poll({
                        try await $0.send(Paths.getSessions(parameters: parameters)).value
                    }) {
                        sessions = found
                    }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
            .alert(
                confirming == .shutdown
                    ? String(localized: "Shut down the server?", bundle: .module, comment: "Alert title.")
                    : String(localized: "Restart the server?", bundle: .module, comment: "Alert title."),
                isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                presenting: confirming
            ) { power in
                switch power {
                case .restart:
                    Button(String(localized: "Restart", bundle: .module, comment: "Alert button.")) {
                        actions.run { _ = try await $0.send(Paths.restartApplication) }
                    }
                case .shutdown:
                    Button(
                        String(localized: "Shut Down", bundle: .module, comment: "Alert button."), role: .destructive
                    ) { actions.run { _ = try await $0.send(Paths.shutdownApplication) } }
                }
                Button(String(localized: "Cancel", bundle: .module, comment: "Alert button."), role: .cancel) {}
            } message: { power in
                switch power {
                case .restart:
                    Text("Anything playing stops until it's back.", bundle: .module, comment: "Restart alert.")
                case .shutdown:
                    Text(
                        "Anything playing stops, and you'll have to start Jellyfin again on the server itself.",
                        bundle: .module, comment: "Shut down alert.")
                }
            }
        }

        @ViewBuilder private var summary: some View {
            if let info {
                HStack(spacing: Spacing.small) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 24))
                        .foregroundStyle(.tint)
                        .frame(width: 44)
                    ServerLine(
                        title: info.serverName ?? "",
                        detail: [
                            info.version.map { "Jellyfin \($0)" },
                            info.operatingSystemDisplayName ?? info.operatingSystem,
                            info.localAddress,
                        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  "))
                    Spacer()
                    if info.hasPendingRestart == true {
                        Label(
                            String(localized: "Restart Needed", bundle: .module, comment: "Server status."),
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.orange)
                        .font(.system(size: 13, weight: .semibold))
                    }
                }
                .padding(Spacing.medium)
                .background(.primary.opacity(0.05), in: .rounded(.small))
            }
        }

        private var playing: some View {
            let streams = sessions.compactMap { session in
                session.nowPlayingItem == nil ? nil : session.id.map { Stream(id: $0, session: session) }
            }
            return VStack(alignment: .leading, spacing: Spacing.small) {
                RowHeader(String(localized: "Playing Now", bundle: .module, comment: "Server overview heading."))
                if streams.isEmpty {
                    Text("Nobody is watching or listening.", bundle: .module, comment: "Server overview.")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 380), spacing: Spacing.small)], spacing: Spacing.small
                    ) { ForEach(streams) { StreamCard(session: $0.session, id: $0.id, actions: actions) } }
                }
                let idle = sessions.filter { $0.nowPlayingItem == nil }.compactMap { session in
                    [session.userName, session.deviceName].compactMap { $0 }.joined(separator: ", ")
                }.filter { !$0.isEmpty }
                if !idle.isEmpty {
                    Text(
                        "Also connected: \(idle.formatted(.list(type: .and)))", bundle: .module,
                        comment: "Server overview: people and devices that aren't playing anything."
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
            }
        }

        private var totals: [Count] {
            guard let counts else { return [] }
            return [
                (
                    String(localized: "Movies", bundle: .module, comment: "Heading over a list of movies."),
                    counts.movieCount
                ),
                (String(localized: "Shows", bundle: .module, comment: "Search results section."), counts.seriesCount),
                (
                    String(localized: "Episodes", bundle: .module, comment: "Heading over a list of episodes."),
                    counts.episodeCount
                ),
                (String(localized: "Albums", bundle: .module, comment: "Music section."), counts.albumCount),
                (String(localized: "Songs", bundle: .module, comment: "Music section."), counts.songCount),
                (String(localized: "Books", bundle: .module, comment: "Title of the books tab."), counts.bookCount),
            ].compactMap { name, value in value.flatMap { $0 > 0 ? Count(id: name, value: $0) : nil } }
        }

        private var tiles: some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                RowHeader(ServerSection.libraries.title)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.small), count: totals.count)
                ) {
                    ForEach(totals) { total in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(total.value, format: .number)
                                .font(.system(size: 24, weight: .bold)).monospacedDigit()
                                .minimumScaleFactor(0.6).lineLimit(1)
                            Text(total.id).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing.medium)
                        .background(.primary.opacity(0.05), in: .rounded(.small))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }

        /// The disks the libraries and the server's own files are on, each once.
        private var disks: [Disk] {
            guard let storage else { return [] }
            var seen: Set<String> = []
            let folders = storage.libraries.flatMap { $0.folders } + [storage.programDataFolder]
            return folders.compactMap { folder in
                guard let used = folder.usedSpace, let free = folder.freeSpace, used + free > 0,
                    seen.insert("\(folder.deviceID ?? "") \(used + free)").inserted
                else { return nil }
                return Disk(id: folder.path, used: used, free: free)
            }
        }

        private var space: some View {
            VStack(alignment: .leading, spacing: Spacing.small) {
                RowHeader(String(localized: "Storage", bundle: .module, comment: "Server overview heading."))
                ServerCard(items: disks) { disk in
                    VStack(alignment: .leading, spacing: Spacing.xSmall) {
                        HStack {
                            Text(disk.id).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(
                                "\(disk.free.formatted(.byteCount(style: .file))) free of \((disk.used + disk.free).formatted(.byteCount(style: .file)))",
                                bundle: .module, comment: "Space on one of the server's disks."
                            )
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        let share = Double(disk.used) / Double(disk.used + disk.free)
                        ProgressView(value: share).tint(share > 0.9 ? .orange : nil)
                    }
                }
            }
        }
    }

    /// Someone playing something: what, how far in, and buttons to pause it, stop it or send them a message.
    private struct StreamCard: View {
        let session: SessionInfoDto
        let id: String
        let actions: ServerActions
        @State private var isWriting = false
        @State private var message = ""
        @Environment(\.artwork) private var artwork

        var body: some View {
            HStack(spacing: Spacing.medium) {
                AudioCover(item: session.nowPlayingItem, cornerRadius: 8, symbol: "play.rectangle")
                    .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 6) {
                    ServerLine(title: title, detail: who)
                    ProgressView(value: share)
                    HStack(spacing: Spacing.xSmall) {
                        Text(method)
                            .font(.system(size: 12))
                            .foregroundStyle(
                                session.transcodingInfo == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)
                            )
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if session.isSupportsMediaControl == true {
                            let isPaused = session.playState?.isPaused == true
                            icon(
                                isPaused ? "play.fill" : "pause.fill",
                                isPaused
                                    ? String(
                                        localized: "Play", bundle: .module, comment: "Button that starts playback.")
                                    : String(localized: "Pause", bundle: .module, comment: "Button.")
                            ) {
                                actions.run {
                                    _ = try await $0.send(
                                        Paths.sendPlaystateCommand(sessionID: id, command: "PlayPause"))
                                }
                            }
                            icon(
                                "stop.fill",
                                String(localized: "Stop", bundle: .module, comment: "Button that ends playback.")
                            ) {
                                actions.run {
                                    _ = try await $0.send(Paths.sendPlaystateCommand(sessionID: id, command: "Stop"))
                                }
                            }
                        }
                        icon("bubble.left", String(localized: "Send a Message", bundle: .module, comment: "Button.")) {
                            isWriting = true
                        }
                    }
                }
            }
            .padding(Spacing.small)
            .background(.primary.opacity(0.05), in: .rounded(.small))
            .alert(
                String(localized: "Send a Message", bundle: .module, comment: "Button."), isPresented: $isWriting
            ) {
                TextField(String(localized: "Message", bundle: .module, comment: "Field."), text: $message)
                Button(String(localized: "Send", bundle: .module, comment: "Alert button.")) {
                    let text = message
                    guard !text.isEmpty else { return }
                    actions.run {
                        _ = try await $0.send(
                            Paths.sendMessageCommand(sessionID: id, MessageCommand(text: text, timeoutMs: 8000)))
                    }
                    message = ""
                }
                Button(String(localized: "Cancel", bundle: .module, comment: "Alert button."), role: .cancel) {}
            }
        }

        private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(.primary.opacity(0.1), in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .pointerLift()
            .help(label)
            .accessibilityLabel(label)
        }

        private var title: String {
            let item = session.nowPlayingItem
            return [item?.seriesName, item?.name].compactMap { $0 }.joined(separator: ": ")
        }

        private var who: String {
            [session.userName, session.deviceName, session.client].compactMap { $0 }.joined(separator: ", ")
        }

        private var share: Double {
            guard let length = session.nowPlayingItem?.runTimeTicks, length > 0 else { return 0 }
            return min(max(Double(session.playState?.positionTicks ?? 0) / Double(length), 0), 1)
        }

        private var method: String {
            guard let work = session.transcodingInfo else {
                return String(localized: "Playing the original", bundle: .module, comment: "How a stream is sent.")
            }
            let codecs = [work.videoCodec, work.audioCodec].compactMap { $0?.uppercased() }.joined(separator: ", ")
            return String(localized: "Converting to \(codecs)", bundle: .module, comment: "How a stream is sent.")
        }
    }

    // MARK: - Users

    private struct ServerUsers: View {
        let actions: ServerActions
        @State private var users: [Entry] = []
        @Environment(AppSession.self) private var session

        private struct Entry: Identifiable {
            let id: String
            let user: UserDto
        }

        var body: some View {
            ServerScreen(title: ServerSection.users.title) {
            } content: {
                ServerCard(items: users) { entry in
                    HStack(spacing: Spacing.medium) {
                        ProfileAvatar(name: entry.user.name ?? "", image: nil, size: 36)
                        ServerLine(title: entry.user.name ?? "", detail: detail(of: entry.user))
                        Spacer()
                        if let policy = entry.user.policy {
                            // Nobody can lock themselves out, or take their own rights away, from here.
                            let isMe = entry.id == session.account?.user.id
                            Menu {
                                toggle("Administrator", policy.isAdministrator == true, entry, policy) {
                                    $0.isAdministrator = $1
                                }
                                .disabled(isMe)
                                toggle("Can Watch Away from Home", policy.enableRemoteAccess == true, entry, policy) {
                                    $0.enableRemoteAccess = $1
                                }
                                toggle("Can Download", policy.enableContentDownloading == true, entry, policy) {
                                    $0.enableContentDownloading = $1
                                }
                                toggle("Hidden on Sign-In Screens", policy.isHidden == true, entry, policy) {
                                    $0.isHidden = $1
                                }
                                Divider()
                                toggle("Turned Off", policy.isDisabled == true, entry, policy) { $0.isDisabled = $1 }
                                    .disabled(isMe)
                            } label: {
                                Text("Permissions", bundle: .module, comment: "Menu of what a user may do.").macChip()
                            }
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                        }
                    }
                }
            }
            .task(id: actions.revision) {
                guard let found = await actions.read({ try await $0.send(Paths.getUsers()).value }) else { return }
                users = found.compactMap { user in user.id.map { Entry(id: $0, user: user) } }
            }
        }

        private func toggle(
            _ title: LocalizedStringKey, _ isOn: Bool, _ entry: Entry, _ policy: UserPolicy,
            change: @escaping (inout UserPolicy, Bool) -> Void
        ) -> some View {
            Toggle(
                isOn: Binding(
                    get: { isOn },
                    set: { value in
                        var changed = policy
                        change(&changed, value)
                        actions.run { _ = try await $0.send(Paths.updateUserPolicy(userID: entry.id, changed)) }
                    })
            ) { Text(title, bundle: .module) }
        }

        private func detail(of user: UserDto) -> String {
            var parts: [String] = []
            if user.policy?.isDisabled == true {
                parts.append(String(localized: "Turned off", bundle: .module, comment: "A user's state."))
            }
            if user.policy?.isAdministrator == true {
                parts.append(String(localized: "Administrator", bundle: .module, comment: "A user's role."))
            }
            if let date = user.lastActivityDate {
                parts.append(
                    String(localized: "Last seen \(date.ago)", bundle: .module, comment: "When a user was last active.")
                )
            }
            return parts.joined(separator: ", ")
        }
    }

    // MARK: - Libraries

    private struct ServerLibraries: View {
        let actions: ServerActions
        @State private var libraries: [Entry] = []

        private struct Entry: Identifiable {
            let id: String
            let folder: VirtualFolderInfo
        }

        var body: some View {
            ServerScreen(title: ServerSection.libraries.title) {
                ChipButton(
                    title: String(localized: "Scan All", bundle: .module, comment: "Server button."),
                    symbol: "arrow.triangle.2.circlepath"
                ) { actions.run { _ = try await $0.send(Paths.refreshLibrary) } }
            } content: {
                ServerCard(items: libraries) { entry in
                    HStack(spacing: Spacing.medium) {
                        ServerLine(
                            title: entry.folder.name ?? "",
                            detail: (entry.folder.locations ?? []).joined(separator: ", "))
                        Spacer()
                        if let progress = entry.folder.refreshProgress {
                            ProgressView(value: min(max(progress, 0), 100), total: 100).frame(width: 120)
                        } else {
                            ChipButton(title: String(localized: "Scan", bundle: .module, comment: "Server button.")) {
                                var parameters = Paths.RefreshItemParameters()
                                parameters.metadataRefreshMode = .default
                                parameters.imageRefreshMode = .default
                                actions.run {
                                    _ = try await $0.send(Paths.refreshItem(itemID: entry.id, parameters: parameters))
                                }
                            }
                        }
                    }
                }
            }
            .task(id: actions.revision) {
                while !Task.isCancelled {
                    if let found = await actions.poll({ try await $0.send(Paths.getVirtualFolders).value }) {
                        libraries = found.compactMap { folder in folder.itemID.map { Entry(id: $0, folder: folder) } }
                    }
                    try? await Task.sleep(for: .seconds(4))
                }
            }
        }
    }

    // MARK: - Tasks

    private struct ServerTasks: View {
        let actions: ServerActions
        @State private var tasks: [Entry] = []

        private struct Entry: Identifiable {
            let id: String
            let task: TaskInfo
        }

        private struct Group: Identifiable {
            let id: String
            let entries: [Entry]
        }

        private var groups: [Group] {
            Dictionary(grouping: tasks) { $0.task.category ?? "" }
                .map { Group(id: $0.key, entries: $0.value.sorted { ($0.task.name ?? "") < ($1.task.name ?? "") }) }
                .sorted { $0.id < $1.id }
        }

        var body: some View {
            ServerScreen(title: ServerSection.tasks.title) {
            } content: {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: Spacing.small) {
                        RowHeader(group.id)
                        ServerCard(items: group.entries) { row($0) }
                    }
                }
            }
            .task(id: actions.revision) {
                while !Task.isCancelled {
                    if let found = await actions.poll({ try await $0.send(Paths.getTasks(isHidden: false)).value }) {
                        tasks = found.compactMap { task in task.id.map { Entry(id: $0, task: task) } }
                    }
                    try? await Task.sleep(for: .seconds(tasks.contains { $0.task.state != .idle } ? 1 : 4))
                }
            }
        }

        private func row(_ entry: Entry) -> some View {
            let isRunning = entry.task.state != .idle
            return HStack(spacing: Spacing.medium) {
                let failed = entry.task.lastExecutionResult?.status == .failed
                ServerLine(
                    title: entry.task.name ?? "",
                    detail: isRunning ? entry.task.description : last(entry.task) ?? entry.task.description,
                    detailIsWarning: failed && !isRunning)
                Spacer()
                if isRunning {
                    ProgressView(value: min(max(entry.task.currentProgressPercentage ?? 0, 0), 100), total: 100)
                        .frame(width: 140)
                    ChipButton(title: String(localized: "Stop", bundle: .module, comment: "Button that ends playback."))
                    {
                        actions.run { _ = try await $0.send(Paths.stopTask(taskID: entry.id)) }
                    }
                } else {
                    ChipButton(
                        title: String(localized: "Run", bundle: .module, comment: "Server button."), symbol: "play.fill"
                    ) {
                        actions.run { _ = try await $0.send(Paths.startTask(taskID: entry.id)) }
                    }
                }
            }
        }

        private func last(_ task: TaskInfo) -> String? {
            guard let result = task.lastExecutionResult, let end = result.endTimeUtc else { return nil }
            if result.status == .failed {
                return String(localized: "Failed \(end.ago)", bundle: .module, comment: "When a task last failed.")
            }
            let length = result.startTimeUtc.map {
                Duration.seconds(end.timeIntervalSince($0)).formatted(
                    .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
            }
            guard let length else {
                return String(localized: "Ran \(end.ago)", bundle: .module, comment: "When a task last ran.")
            }
            return String(
                localized: "Ran \(end.ago), took \(length)", bundle: .module,
                comment: "When a task last ran, and for how long.")
        }
    }

    // MARK: - Activity

    private struct ServerActivity: View {
        let actions: ServerActions
        @State private var entries: [Entry] = []

        private struct Entry: Identifiable {
            let id: Int
            let entry: ActivityLogEntry
        }

        var body: some View {
            ServerScreen(title: ServerSection.activity.title) {
            } content: {
                ServerCard(items: entries) { entry in
                    HStack(spacing: Spacing.medium) {
                        let isBad = [.error, .critical, .warning].contains(entry.entry.severity ?? .information)
                        Image(systemName: isBad ? "exclamationmark.triangle.fill" : "circle.fill")
                            .font(.system(size: isBad ? 13 : 7))
                            .foregroundStyle(isBad ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
                            .frame(width: 16)
                        ServerLine(title: entry.entry.name ?? "", detail: entry.entry.shortOverview)
                        Spacer()
                        if let date = entry.entry.date {
                            Text(date.ago).font(.system(size: 12)).foregroundStyle(.secondary)
                                .help(date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                }
            }
            .task(id: actions.revision) {
                var parameters = Paths.GetLogEntriesParameters()
                parameters.limit = 100
                guard
                    let found = await actions.read({
                        try await $0.send(Paths.getLogEntries(parameters: parameters)).value
                    })
                else { return }
                entries = (found.items ?? []).compactMap { entry in entry.id.map { Entry(id: $0, entry: entry) } }
            }
        }
    }

    // MARK: - Devices

    private struct ServerDevices: View {
        let actions: ServerActions
        @State private var devices: [Entry] = []
        @State private var removing: Entry?
        @Environment(AppSession.self) private var session

        private struct Entry: Identifiable {
            let id: String
            let device: DeviceInfoDto
            var name: String { device.customName ?? device.name ?? "" }
        }

        var body: some View {
            ServerScreen(title: ServerSection.devices.title) {
            } content: {
                ServerCard(items: devices) { entry in
                    HStack(spacing: Spacing.medium) {
                        ServerLine(
                            title: entry.name,
                            detail: [
                                entry.device.appName, entry.device.appVersion, entry.device.lastUserName,
                                entry.device.dateLastActivity?.ago,
                            ].compactMap { $0 }.joined(separator: ", "))
                        Spacer()
                        if entry.id == session.client?.configuration.deviceID {
                            Text("This Mac", bundle: .module, comment: "Marks the device in use.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        } else {
                            ChipButton(
                                title: String(
                                    localized: "Sign Out", bundle: .module,
                                    comment: "Button that signs a user out on this device.")
                            ) {
                                removing = entry
                            }
                        }
                    }
                }
            }
            .task(id: actions.revision) {
                guard let found = await actions.read({ try await $0.send(Paths.getDevices()).value }) else { return }
                devices = (found.items ?? []).compactMap { device in device.id.map { Entry(id: $0, device: device) } }
                    .sorted {
                        ($0.device.dateLastActivity ?? .distantPast) > ($1.device.dateLastActivity ?? .distantPast)
                    }
            }
            .alert(
                String(localized: "Sign out this device?", bundle: .module, comment: "Alert title."),
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
            ) { entry in
                Button(
                    String(
                        localized: "Sign Out", bundle: .module, comment: "Button that signs a user out on this device."),
                    role: .destructive
                ) { actions.run { _ = try await $0.send(Paths.deleteDevice(id: [entry.id])) } }
                Button(String(localized: "Cancel", bundle: .module, comment: "Alert button."), role: .cancel) {}
            } message: { entry in
                Text(
                    "Whoever uses \(entry.name) has to sign in there again.", bundle: .module,
                    comment: "Alert about signing out a device.")
            }
        }
    }

    // MARK: - Plugins

    private struct ServerPlugins: View {
        let actions: ServerActions
        @State private var plugins: [Entry] = []

        private struct Entry: Identifiable {
            let id: String
            let plugin: PluginInfo
        }

        var body: some View {
            ServerScreen(title: ServerSection.plugins.title) {
            } content: {
                ServerCard(items: plugins) { entry in
                    HStack(spacing: Spacing.medium) {
                        ServerLine(
                            title: [entry.plugin.name, entry.plugin.version].compactMap { $0 }.joined(separator: " "),
                            detail: detail(of: entry.plugin),
                            detailIsWarning: ![.active, .disabled].contains(entry.plugin.status ?? .active))
                        Spacer()
                        if let id = entry.plugin.id, let version = entry.plugin.version {
                            Toggle(
                                isOn: Binding(
                                    get: { entry.plugin.status != .disabled },
                                    set: { isOn in
                                        actions.run {
                                            _ = try await $0.send(
                                                isOn
                                                    ? Paths.enablePlugin(pluginID: id, version: version)
                                                    : Paths.disablePlugin(pluginID: id, version: version))
                                        }
                                    })
                            ) { EmptyView() }
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .accessibilityLabel(entry.plugin.name ?? "")
                        }
                    }
                }
                Text(
                    "The server needs a restart before a change here takes effect. New plugins and their settings are under All Settings.",
                    bundle: .module, comment: "Under the list of plugins."
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            .task(id: actions.revision) {
                guard let found = await actions.read({ try await $0.send(Paths.getPlugins).value }) else { return }
                plugins = found.compactMap { plugin in
                    plugin.id.map { Entry(id: "\($0) \(plugin.version ?? "")", plugin: plugin) }
                }
                .sorted { ($0.plugin.name ?? "") < ($1.plugin.name ?? "") }
            }
        }

        private func detail(of plugin: PluginInfo) -> String? {
            switch plugin.status {
            case .restart:
                String(localized: "Waiting for a restart", bundle: .module, comment: "A plugin's state.")
            case .malfunctioned:
                String(localized: "Not working", bundle: .module, comment: "A plugin's state.")
            case .notSupported:
                String(
                    localized: "Doesn't support this version of Jellyfin", bundle: .module, comment: "A plugin's state."
                )
            default: plugin.description
            }
        }
    }

    // MARK: - Logs

    private struct ServerLogs: View {
        let actions: ServerActions
        @State private var files: [Entry] = []
        @State private var opened: Entry?

        struct Entry: Identifiable {
            let id: String
            let file: LogFile
        }

        var body: some View {
            ServerScreen(title: ServerSection.logs.title) {
            } content: {
                ServerCard(items: files) { entry in
                    HStack(spacing: Spacing.medium) {
                        ServerLine(
                            title: entry.id,
                            detail: [
                                entry.file.dateModified?.ago,
                                entry.file.size.map { $0.formatted(.byteCount(style: .file)) },
                            ].compactMap { $0 }.joined(separator: ", "))
                        Spacer()
                        ChipButton(title: String(localized: "Open", bundle: .module, comment: "Button.")) {
                            opened = entry
                        }
                    }
                }
            }
            .task {
                guard let found = await actions.read({ try await $0.send(Paths.getServerLogs).value }) else { return }
                files = found.sorted { ($0.dateModified ?? .distantPast) > ($1.dateModified ?? .distantPast) }
                    .map { Entry(id: $0.name, file: $0) }
            }
            .sheet(item: $opened) { LogSheet(name: $0.id, actions: actions) }
        }
    }

    /// The end of a log file, which is where the news is.
    private struct LogSheet: View {
        let name: String
        let actions: ServerActions
        @State private var lines: [String]?
        @State private var filter = ""
        @Environment(\.dismiss) private var dismiss

        private static let limit = 3000

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: Spacing.small) {
                    Text(name).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    Spacer()
                    TextField(String(localized: "Filter", bundle: .module, comment: "Field over a log."), text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                    ChipButton(
                        title: String(localized: "Close", bundle: .module, comment: "Button that closes a screen.")
                    ) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }
                .padding(Spacing.medium)
                Divider()
                if let lines {
                    let shown = filter.isEmpty ? lines : lines.filter { $0.localizedCaseInsensitiveContains(filter) }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(
                                        line.contains("[ERR]") || line.contains("[FTL]")
                                            ? AnyShapeStyle(.red)
                                            : line.contains("[WRN]") ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary)
                                    )
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(Spacing.medium)
                    }
                    .defaultScrollAnchor(.bottom)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 760, minHeight: 520)
            .task {
                let text = await actions.read { try await $0.send(Paths.getLogFile(name: name)).value } ?? ""
                let limit = Self.limit
                lines = await Task.detached {
                    text.split(whereSeparator: \.isNewline).suffix(limit).map(String.init)
                }.value
            }
        }
    }
#endif
