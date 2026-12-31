#if targetEnvironment(macCatalyst)
    import JellyfinAPI
    import Nuke
    import NukeUI
    import Observation
    import SerafinCore
    import SerafinDesign
    import SwiftUI

    /// Reads the server's channels, guide, recordings and planned recordings, and changes what's recorded.
    @Observable @MainActor final class LiveTVModel {
        enum Phase { case loading, loaded, failed(UserMessage) }

        private(set) var phase = Phase.loading
        private(set) var channels: [BaseItemDto] = []
        /// Each channel's programmes from ``guideStart``, by channel ID.
        private(set) var programmes: [String: [BaseItemDto]] = [:]
        private(set) var recordings: [BaseItemDto] = []
        private(set) var timers: [TimerInfoDto] = []
        private(set) var seriesTimers: [SeriesTimerInfoDto] = []
        private(set) var guideStart = LiveTVModel.halfHour(before: .now)
        var failure: UserMessage?
        /// How much of the guide loads.
        static let guideLength: TimeInterval = 12 * 3600

        static func halfHour(before date: Date) -> Date {
            Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 1800).rounded(.down) * 1800)
        }

        func load(_ client: JellyfinClient, userID: String) async {
            do {
                var parameters = Paths.GetLiveTvChannelsParameters()
                parameters.userID = userID
                parameters.isAddCurrentProgram = true
                parameters.enableFavoriteSorting = true
                parameters.sortBy = [.sortName]
                channels = try await client.send(Paths.getLiveTvChannels(parameters: parameters)).value.items ?? []
                phase = .loaded
            } catch {
                if channels.isEmpty { phase = .failed(Self.message(error)) }
                return
            }
            async let guide: Void = loadGuide(client, userID: userID)
            async let recorded: Void = loadRecordings(client, userID: userID)
            _ = await (guide, recorded)
        }

        private func loadGuide(_ client: JellyfinClient, userID: String) async {
            let start = Self.halfHour(before: .now)
            var wanted = GetProgramsDto()
            wanted.channelIDs = channels.compactMap(\.id)
            wanted.userID = userID
            wanted.minEndDate = start
            wanted.maxStartDate = start.addingTimeInterval(Self.guideLength)
            wanted.sortBy = [.startDate]
            wanted.enableImages = false
            guard let found = try? await client.send(Paths.getPrograms(wanted)).value.items else { return }
            guideStart = start
            programmes = Dictionary(grouping: found, by: { $0.channelID ?? "" })
        }

        private func loadRecordings(_ client: JellyfinClient, userID: String) async {
            var parameters = Paths.GetRecordingsParameters()
            parameters.userID = userID
            parameters.enableImages = true
            parameters.fields = [.overview]
            async let recorded = try? client.send(Paths.getRecordings(parameters: parameters)).value.items
            async let planned = try? client.send(Paths.getTimers()).value.items
            async let series = try? client.send(Paths.getSeriesTimers()).value.items
            if let recorded = await recorded { recordings = recorded }
            if let planned = await planned { timers = planned }
            if let series = await series { seriesTimers = series }
        }

        func timer(for programme: BaseItemDto) -> TimerInfoDto? {
            timers.first { $0.programID == programme.id && $0.status != .cancelled }
        }

        /// Records a programme, or every showing of its series.
        func record(_ programme: BaseItemDto, series: Bool, client: JellyfinClient, userID: String) async {
            await change(client, userID: userID) {
                let defaults = try await client.send(Paths.getDefaultTimer(programID: programme.id)).value
                if series {
                    try await client.send(Paths.createSeriesTimer(defaults))
                } else {
                    var timer = TimerInfoDto()
                    timer.channelID = defaults.channelID
                    timer.channelName = defaults.channelName
                    timer.endDate = defaults.endDate
                    timer.externalChannelID = defaults.externalChannelID
                    timer.externalProgramID = defaults.externalProgramID
                    timer.isPostPaddingRequired = defaults.isPostPaddingRequired
                    timer.isPrePaddingRequired = defaults.isPrePaddingRequired
                    timer.keepUntil = defaults.keepUntil
                    timer.name = defaults.name
                    timer.overview = defaults.overview
                    timer.postPaddingSeconds = defaults.postPaddingSeconds
                    timer.prePaddingSeconds = defaults.prePaddingSeconds
                    timer.priority = defaults.priority
                    timer.programID = defaults.programID
                    timer.serviceName = defaults.serviceName
                    timer.startDate = defaults.startDate
                    try await client.send(Paths.createTimer(timer))
                }
            }
        }

        func cancel(_ timer: TimerInfoDto, client: JellyfinClient, userID: String) async {
            guard let id = timer.id else { return }
            await change(client, userID: userID) { try await client.send(Paths.cancelTimer(timerID: id)) }
        }

        func cancel(_ timer: SeriesTimerInfoDto, client: JellyfinClient, userID: String) async {
            guard let id = timer.id else { return }
            await change(client, userID: userID) { try await client.send(Paths.cancelSeriesTimer(timerID: id)) }
        }

        private func change(
            _ client: JellyfinClient, userID: String, _ request: () async throws -> Void
        ) async {
            do {
                try await request()
            } catch {
                failure = Self.message(error)
            }
            await loadRecordings(client, userID: userID)
        }

        private static func message(_ error: any Error) -> UserMessage {
            UserMessage(SerafinError.translating(error, statuses: [401: .notSignedIn, 404: .notFound]))
        }
    }

    /// Live TV: what's on now, the guide, and recordings.
    struct LiveTVTab: View {
        private enum Page: Hashable { case channels, guide, recordings }

        @Environment(AppSession.self) private var session
        @State private var model = LiveTVModel()
        @State private var page = Page.channels

        var body: some View {
            NavigationStack {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(
                        String(localized: "Live TV", bundle: .module, comment: "Title of the live TV tab.")
                    )
                    // Over the page rather than in the toolbar, whose middle a Mac window doesn't show.
                    .safeAreaInset(edge: .top) { picker.padding(.vertical, Spacing.small) }
                    .profileToolbar()
                    .keepsBarInWindow()
            }
            .task(id: session.account?.key) { await reload() }
            .alert(
                model.failure?.title ?? "",
                isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })
            ) {
                Button(String(localized: "OK", bundle: .module, comment: "Button that closes an alert.")) {}
            } message: {
                Text(model.failure?.message ?? "")
            }
        }

        private var picker: some View {
            Picker(
                String(localized: "Live TV", bundle: .module, comment: "Title of the live TV tab."), selection: $page
            ) {
                Text("Channels", bundle: .module, comment: "Live TV page.").tag(Page.channels)
                Text("Guide", bundle: .module, comment: "Live TV page.").tag(Page.guide)
                Text("Recordings", bundle: .module, comment: "Live TV page.").tag(Page.recordings)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }

        @ViewBuilder private var content: some View {
            switch model.phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                FailureState(message: message) { Task { await reload() } }
            case .loaded where model.channels.isEmpty && page != .recordings:
                EmptyState(
                    String(localized: "No Channels", bundle: .module, comment: "Title when live TV has no channels."),
                    message: String(
                        localized: "Add a TV tuner or playlist on your server and its channels appear here.",
                        bundle: .module, comment: "Explanation when live TV has no channels."),
                    systemImage: "tv")
            case .loaded:
                switch page {
                case .channels: ChannelList(model: model)
                case .guide: ProgrammeGuide(model: model)
                case .recordings: RecordingList(model: model)
                }
            }
        }

        private func reload() async {
            guard let client = session.client, let userID = session.account?.user.id else { return }
            await model.load(client, userID: userID)
        }
    }

    /// Every channel with what's on it now.
    private struct ChannelList: View {
        let model: LiveTVModel
        @State private var term = ""
        @Environment(PlaybackCoordinator.self) private var playback

        private var shown: [BaseItemDto] {
            term.isEmpty
                ? model.channels
                : model.channels.filter {
                    ($0.name ?? "").localizedStandardContains(term)
                        || ($0.currentProgram?.name ?? "").localizedStandardContains(term)
                }
        }

        var body: some View {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 300), spacing: Spacing.medium)], spacing: Spacing.medium
                ) {
                    ForEach(shown, id: \.id) { channel in
                        Button {
                            playback.playLive(
                                channel, title: channel.name ?? "", subtitle: channel.currentProgram?.name)
                        } label: {
                            card(channel)
                        }
                        .buttonStyle(.plain)
                        .pointerLift()
                    }
                }
                .padding(Spacing.medium)
            }
            .searchable(text: $term)
        }

        private func card(_ channel: BaseItemDto) -> some View {
            HStack(spacing: Spacing.medium) {
                ServerPicture(item: channel).frame(width: 72, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text([channel.number, channel.name].compactMap(\.self).joined(separator: "  "))
                        .font(.headline)
                    if let now = channel.currentProgram {
                        Text(now.name ?? "").font(.subheadline).foregroundStyle(.secondary)
                        if let start = now.startDate, let end = now.endDate, end > start {
                            ProgressView(
                                value: min(max(Date.now.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1))
                        }
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(Spacing.medium)
            .background(.quaternary, in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
    }

    /// The guide: a row for each channel, with its programmes as wide as they are long.
    private struct ProgrammeGuide: View {
        let model: LiveTVModel
        @State private var chosen: BaseItemDto?
        @Environment(PlaybackCoordinator.self) private var playback
        private static let hour: CGFloat = 300
        private static let rowHeight: CGFloat = 64
        private static let channelWidth: CGFloat = 180

        private var width: CGFloat { LiveTVModel.guideLength / 3600 * Self.hour }

        var body: some View {
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    LazyVStack(spacing: 2) {
                        Color.clear.frame(height: 28)
                        ForEach(model.channels, id: \.id) { channel in
                            Button {
                                playback.playLive(
                                    channel, title: channel.name ?? "", subtitle: channel.currentProgram?.name)
                            } label: {
                                HStack {
                                    ServerPicture(item: channel).frame(width: 44, height: 32)
                                    Text(channel.name ?? "").font(.caption).lineLimit(2)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .frame(height: Self.rowHeight)
                        }
                    }
                    .frame(width: Self.channelWidth)
                    ScrollView(.horizontal) {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            times
                            ForEach(model.channels, id: \.id) { channel in
                                row(model.programmes[channel.id ?? ""] ?? [])
                            }
                        }
                        .frame(width: width, alignment: .leading)
                    }
                }
                .padding(Spacing.medium)
            }
            .sheet(item: $chosen) { ProgrammeSheet(programme: $0, model: model) }
        }

        private var times: some View {
            HStack(spacing: 0) {
                ForEach(0..<Int(LiveTVModel.guideLength / 1800), id: \.self) { index in
                    Text(model.guideStart.addingTimeInterval(Double(index) * 1800), format: .dateTime.hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(width: Self.hour / 2, height: 28, alignment: .leading)
                }
            }
        }

        private func row(_ programmes: [BaseItemDto]) -> some View {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: width, height: Self.rowHeight)
                ForEach(programmes, id: \.id) { programme in
                    if let place = place(of: programme) {
                        Button {
                            chosen = programme
                        } label: {
                            cell(programme, width: place.width)
                        }
                        .buttonStyle(.plain)
                        .offset(x: place.start)
                    }
                }
            }
        }

        private func place(of programme: BaseItemDto) -> (start: CGFloat, width: CGFloat)? {
            guard let begins = programme.startDate, let ends = programme.endDate else { return nil }
            let start = CGFloat(max(begins.timeIntervalSince(model.guideStart), 0) / 3600) * Self.hour
            let end = min(CGFloat(ends.timeIntervalSince(model.guideStart) / 3600) * Self.hour, width)
            return end - start > 4 ? (start, end - start) : nil
        }

        private func cell(_ programme: BaseItemDto, width: CGFloat) -> some View {
            let isOn = (programme.startDate ?? .distantFuture) <= .now && (programme.endDate ?? .distantPast) > .now
            return HStack(alignment: .top, spacing: 4) {
                if model.timer(for: programme) != nil {
                    Image(systemName: "record.circle").foregroundStyle(.red)
                }
                Text(programme.name ?? "").lineLimit(2)
            }
            .font(.caption)
            .padding(8)
            .frame(width: width - 2, height: Self.rowHeight, alignment: .topLeading)
            .background(
                isOn ? AnyShapeStyle(.tint.opacity(0.3)) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 8)
            )
            .contentShape(.rect)
            .clipped()
        }
    }

    /// One programme: what it is, and watching or recording it.
    private struct ProgrammeSheet: View {
        let programme: BaseItemDto
        let model: LiveTVModel
        @Environment(AppSession.self) private var session
        @Environment(PlaybackCoordinator.self) private var playback
        @Environment(\.dismiss) private var dismiss

        private var isOn: Bool {
            (programme.startDate ?? .distantFuture) <= .now && (programme.endDate ?? .distantPast) > .now
        }

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        if let start = programme.startDate, let end = programme.endDate {
                            Text(start..<end, format: .interval.weekday().hour().minute())
                        }
                        if let episode = programme.episodeTitle { Text(episode).font(.headline) }
                        if let overview = programme.overview { Text(overview) }
                    }
                    Section {
                        if isOn, let channel = model.channels.first(where: { $0.id == programme.channelID }) {
                            Button {
                                dismiss()
                                playback.playLive(channel, title: channel.name ?? "", subtitle: programme.name)
                            } label: {
                                Label {
                                    Text("Watch Now", bundle: .module, comment: "Button that opens a channel.")
                                } icon: {
                                    Image(systemName: "play.fill")
                                }
                            }
                        }
                        recording
                    }
                }
                .navigationTitle(programme.name ?? "")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { Button(role: .close) { dismiss() } }
                }
            }
        }

        @ViewBuilder private var recording: some View {
            if let timer = model.timer(for: programme) {
                Button(role: .destructive) {
                    act { await model.cancel(timer, client: $0, userID: $1) }
                } label: {
                    Text("Don't Record", bundle: .module, comment: "Button that cancels a planned recording.")
                }
            } else {
                Button {
                    act { await model.record(programme, series: false, client: $0, userID: $1) }
                } label: {
                    Text("Record", bundle: .module, comment: "Button that records one programme.")
                }
                if programme.isSeries == true {
                    Button {
                        act { await model.record(programme, series: true, client: $0, userID: $1) }
                    } label: {
                        Text("Record Series", bundle: .module, comment: "Button that records every showing.")
                    }
                }
            }
        }

        private func act(_ action: @escaping (JellyfinClient, String) async -> Void) {
            guard let client = session.client, let userID = session.account?.user.id else { return }
            Task {
                await action(client, userID)
                dismiss()
            }
        }
    }

    /// What's been recorded and what's planned.
    private struct RecordingList: View {
        let model: LiveTVModel
        @Environment(AppSession.self) private var session
        @Environment(PlaybackCoordinator.self) private var playback

        var body: some View {
            List {
                Section(String(localized: "Recordings", bundle: .module, comment: "Live TV page.")) {
                    ForEach(model.recordings, id: \.id) { recording in
                        Button {
                            playback.playLive(recording, title: recording.name ?? "", subtitle: recording.episodeTitle)
                        } label: {
                            HStack(spacing: Spacing.medium) {
                                ServerPicture(item: recording).frame(width: 80, height: 45)
                                VStack(alignment: .leading) {
                                    Text(recording.name ?? "")
                                    if let start = recording.startDate {
                                        Text(start, format: .dateTime.day().month().hour().minute())
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    if model.recordings.isEmpty {
                        Text("Nothing recorded yet.", bundle: .module, comment: "Shown when there are no recordings.")
                            .foregroundStyle(.secondary)
                    }
                }
                Section(String(localized: "Scheduled", bundle: .module, comment: "Header over planned recordings.")) {
                    ForEach(model.timers, id: \.id) { timer in
                        planned(timer.name, detail: timer.startDate) {
                            await model.cancel(timer, client: $0, userID: $1)
                        }
                    }
                }
                Section(String(localized: "Series", bundle: .module, comment: "Header over series being recorded.")) {
                    ForEach(model.seriesTimers, id: \.id) { timer in
                        planned(timer.name, detail: nil) { await model.cancel(timer, client: $0, userID: $1) }
                    }
                }
            }
        }

        private func planned(
            _ name: String?, detail: Date?, cancel: @escaping (JellyfinClient, String) async -> Void
        ) -> some View {
            HStack {
                Text(name ?? "")
                Spacer()
                if let detail {
                    Text(detail, format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary)
                }
                Button(role: .destructive) {
                    guard let client = session.client, let userID = session.account?.user.id else { return }
                    Task { await cancel(client, userID) }
                } label: {
                    Text("Cancel", bundle: .module, comment: "Button that cancels.")
                }
            }
        }
    }

    /// An item's main picture, fitted whole, as for a channel's logo.
    private struct ServerPicture: View {
        let item: BaseItemDto
        @Environment(\.artwork) private var artwork
        @Environment(\.displayScale) private var scale

        var body: some View {
            if let artwork, let request = artwork.request(.poster, of: item, width: 90, scale: scale) {
                LazyImage(request: request) { state in
                    if let image = state.image { image.resizable().scaledToFit() } else { placeholder }
                }
                .pipeline(artwork.pipeline)
            } else {
                placeholder
            }
        }

        private var placeholder: some View {
            Image(systemName: "tv").foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
#endif
