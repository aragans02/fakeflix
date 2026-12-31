#if targetEnvironment(macCatalyst)
    import Foundation
    import JellyfinAPI
    import Observation
    import SerafinCore
    import SerafinDesign
    import SerafinPlayback
    import SwiftUI

    /// Watches together with other people through Jellyfin's SyncPlay.
    ///
    /// The server decides when everyone plays, pauses and seeks, and says so over the account's web socket, each with
    /// the server time to do it at. The player's own buttons ask the server instead of acting.
    @Observable @MainActor final class SyncPlay: PlaybackGroup {
        private(set) var groups: [GroupInfoDto] = []
        /// The group joined, or nil.
        private(set) var group: GroupInfoDto?
        private(set) var state: GroupStateType?
        private(set) var failure: UserMessage?
        var isInGroup: Bool { group != nil }

        /// Shows the player for an item, paused at a position.
        @ObservationIgnored var play: ((BaseItemDto, Duration) -> Void)?

        private let client: JellyfinClient
        private let player: MacPlayer
        @ObservationIgnored private var socket: JellyfinSocket.Session?
        @ObservationIgnored private var listening: Task<Void, Never>?
        @ObservationIgnored private var timing: Task<Void, Never>?
        @ObservationIgnored private var command: Task<Void, Never>?
        /// How far the server's clock is ahead of this Mac's.
        @ObservationIgnored private var clockOffset: TimeInterval = 0
        @ObservationIgnored private var playlistItemID: String?
        @ObservationIgnored private var lastQueueUpdate = Date.distantPast
        /// Whether the server is waiting to hear that this Mac has its picture.
        @ObservationIgnored private var owesReady = false

        init(client: JellyfinClient, player: MacPlayer) {
            self.client = client
            self.player = player
        }

        // MARK: - Groups

        func refresh() async {
            do {
                groups = try await client.send(Paths.syncPlayGetGroups).value
                failure = nil
            } catch {
                failure = UserMessage(SerafinError.translating(error, statuses: [401: .notSignedIn]))
            }
        }

        func create(named name: String) async {
            await enter {
                _ = try await self.client.data(for: Paths.syncPlayCreateGroup(NewGroupRequestDto(groupName: name)))
            }
        }

        func join(_ group: GroupInfoDto) async {
            await enter {
                try await self.client.send(Paths.syncPlayJoinGroup(JoinGroupRequestDto(groupID: group.groupID)))
            }
        }

        private func enter(_ request: @escaping () async throws -> Void) async {
            await connect()
            do {
                try await request()
                failure = nil
            } catch {
                failure = UserMessage(SerafinError.translating(error, statuses: [401: .notSignedIn]))
                disconnect()
            }
        }

        /// Leaves the group. What's playing carries on for this Mac alone.
        func leave() {
            guard socket != nil else { return }
            Task { [client] in _ = try? await client.send(Paths.syncPlayLeaveGroup) }
            disconnect()
        }

        /// The player closed, so the group stops waiting for this Mac.
        func stoppedWatching() {
            guard isInGroup else { return }
            leave()
        }

        /// Plays `item` for everyone in the group.
        func start(_ item: BaseItemDto, at position: Duration) {
            guard let id = item.id else { return }
            let queue = PlayRequestDto(
                playingItemPosition: 0, playingQueue: [id], startPositionTicks: Ticks.from(position))
            ask { try await $0.send(Paths.syncPlaySetNewQueue(queue)) }
        }

        // MARK: - Asking the group

        func askToPlay(_ plays: Bool) { ask { try await $0.send(plays ? Paths.syncPlayUnpause : Paths.syncPlayPause) } }

        func askToSeek(_ position: Duration) {
            ask { try await $0.send(Paths.syncPlaySeek(SeekRequestDto(positionTicks: Ticks.from(position)))) }
        }

        private func ask(_ request: @escaping @Sendable (JellyfinClient) async throws -> Void) {
            Task { [client] in
                do {
                    try await request(client)
                } catch {
                    self.failure = UserMessage(SerafinError.translating(error, statuses: [401: .notSignedIn]))
                }
            }
        }

        // MARK: - Connection

        private func connect() async {
            disconnect()
            let socket = client.socket().connect()
            self.socket = socket
            player.didBecomeReady = { [weak self] in self?.pictureReady() }
            let connected = AsyncStream<Void>.makeStream()
            listening = Task { [weak self] in
                do {
                    for try await event in socket.events {
                        guard let self else { return }
                        switch event {
                        case .connected: connected.continuation.finish()
                        case .message(let message): received(message)
                        default: break
                        }
                    }
                } catch {
                    self?.failure = UserMessage(SerafinError.translating(error))
                }
                connected.continuation.finish()
            }
            timing = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.measureClock()
                    try? await Task.sleep(for: .seconds(30))
                }
            }
            // The server answers a join over the socket, so it has to be open first.
            let giveUp = Task {
                try? await Task.sleep(for: .seconds(8))
                connected.continuation.finish()
            }
            for await _ in connected.stream {}
            giveUp.cancel()
        }

        private func disconnect() {
            command?.cancel()
            listening?.cancel()
            timing?.cancel()
            socket?.disconnect()
            socket = nil
            group = nil
            state = nil
            playlistItemID = nil
            lastQueueUpdate = .distantPast
            owesReady = false
            player.group = nil
            player.didBecomeReady = nil
        }

        /// Compares clocks with the server, as NTP does, and tells it how long messages take.
        private func measureClock() async {
            let sent = Date.now
            guard let answer = try? await client.send(Paths.getUtcTime).value,
                let received = answer.requestReceptionTime, let replied = answer.responseTransmissionTime
            else { return }
            let back = Date.now
            clockOffset = (received.timeIntervalSince(sent) + replied.timeIntervalSince(back)) / 2
            let ping = max(back.timeIntervalSince(sent) - replied.timeIntervalSince(received), 0) / 2
            if isInGroup {
                _ = try? await client.send(Paths.syncPlayPing(PingRequestDto(ping: Int(ping * 1000))))
            }
        }

        // MARK: - What the server says

        private func received(_ message: OutboundWebSocketMessage) {
            switch message {
            case .syncPlayCommandMessage(let message):
                if let command = message.data { obey(command) }
            case .syncPlayGroupUpdateMessage(let message):
                if let update = message.data { apply(update) }
            default:
                break
            }
        }

        private func apply(_ update: GroupUpdate) {
            switch update {
            case .syncPlayGroupJoinedUpdate(let update):
                group = update.data
                state = update.data?.state
                player.group = self
            case .syncPlayStateUpdate(let update):
                state = update.data?.state
            case .syncPlayPlayQueueUpdate(let update):
                if let queue = update.data { Task { await follow(queue) } }
            case .syncPlayUserJoinedUpdate(let update):
                if let name = update.data { group?.participants = (group?.participants ?? []) + [name] }
            case .syncPlayUserLeftUpdate(let update):
                if let name = update.data, let place = group?.participants?.firstIndex(of: name) {
                    group?.participants?.remove(at: place)
                }
            case .syncPlayGroupLeftUpdate, .syncPlayNotInGroupUpdate:
                disconnect()
            case .syncPlayGroupDoesNotExistUpdate, .syncPlayLibraryAccessDeniedUpdate:
                failure = UserMessage(SerafinError.notFound)
                disconnect()
            }
        }

        /// Opens what the group is watching, when that changed.
        private func follow(_ queue: PlayQueueUpdate) async {
            let updated = queue.lastUpdate ?? .now
            guard updated > lastQueueUpdate, let index = queue.playingItemIndex, let playlist = queue.playlist,
                playlist.indices.contains(index), let itemID = playlist[index].itemID
            else { return }
            lastQueueUpdate = updated
            guard playlist[index].playlistItemID != playlistItemID else { return }
            playlistItemID = playlist[index].playlistItemID
            do {
                let item = try await client.send(Paths.getItem(itemID: itemID)).value
                guard updated == lastQueueUpdate else { return }
                var position = Ticks.duration(queue.startPositionTicks ?? 0)
                if queue.isPlaying == true {
                    position += .milliseconds(Int(max(serverNow.timeIntervalSince(updated), 0) * 1000))
                }
                owesReady = true
                play?(item, position)
            } catch {
                failure = UserMessage(SerafinError.translating(error, statuses: [404: .notFound]))
            }
        }

        private var serverNow: Date { Date.now.addingTimeInterval(clockOffset) }

        /// Does what the group does, at the moment the server names.
        private func obey(_ order: SendCommand) {
            guard order.playlistItemID == nil || order.playlistItemID == playlistItemID else { return }
            command?.cancel()
            let position = order.positionTicks.map(Ticks.duration)
            let when = order.when ?? serverNow
            command = Task { [weak self] in
                guard let self else { return }
                let wait = when.timeIntervalSince(serverNow)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                switch order.command {
                case .unpause:
                    // Late to start: catch up with where the group is by now.
                    let late = max(serverNow.timeIntervalSince(when), 0)
                    if let position {
                        let target = position + .milliseconds(Int(late * 1000))
                        if apart(from: target) > 0.4 { player.move(to: target) }
                    }
                    player.play()
                case .pause:
                    player.pause()
                    if let position, apart(from: position) > 0.1 { player.move(to: position) }
                case .seek:
                    player.pause()
                    owesReady = true
                    if let position { player.move(to: position) }
                case .stop:
                    player.pause()
                case nil:
                    break
                }
            }
        }

        private func apart(from position: Duration) -> Double {
            let gap = player.elapsed - position
            return abs(Double(gap.components.seconds) + Double(gap.components.attoseconds) / 1e18)
        }

        /// The picture is ready where the group asked, so the server can stop waiting for this Mac.
        private func pictureReady() {
            guard owesReady, isInGroup else { return }
            owesReady = false
            let ready = PlaybackQueueStateInfo(
                isPlaying: false, playlistItemID: playlistItemID, positionTicks: Ticks.from(player.elapsed),
                when: serverNow)
            ask { try await $0.send(Paths.syncPlayReady(ready)) }
        }
    }

    /// The groups to join, or the one joined with who's in it.
    struct SyncPlayTab: View {
        @Environment(AppSession.self) private var session

        var body: some View {
            NavigationStack {
                Group {
                    if let syncPlay = session.syncPlay { SyncPlayGroups(syncPlay: syncPlay) }
                }
                .navigationTitle(Self.title)
                .toolbar(removing: .title)
                .background(ThemeBackground())
                .hidesBarInBackground()
            }
        }

        fileprivate static var title: String {
            String(localized: "SyncPlay", bundle: .module, comment: "Title of the tab for watching together.")
        }
    }

    private struct SyncPlayGroups: View {
        let syncPlay: SyncPlay
        @Environment(AppSession.self) private var session
        @State private var isBusy = false

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.large) {
                    HStack {
                        Text(SyncPlayTab.title)
                            .font(.system(size: 28, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if syncPlay.isInGroup { leaveButton } else { startButton }
                    }
                    Text(
                        "Play any film or episode and it starts for everyone in the group.", bundle: .module,
                        comment: "Explanation under a SyncPlay group's members."
                    )
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    if let failure = syncPlay.failure {
                        Label(failure.message, systemImage: failure.systemImage).font(.system(size: 14))
                    }
                    if let group = syncPlay.group { joined(group) } else { available }
                }
                .padding(.horizontal, Spacing.page)
                .padding(.vertical, Spacing.xSmall)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(isBusy)
            .task { await syncPlay.refresh() }
            .refreshable { await syncPlay.refresh() }
        }

        @ViewBuilder private func joined(_ group: GroupInfoDto) -> some View {
            heading(Text(group.groupName ?? ""))
            ForEach(Array((group.participants ?? []).enumerated()), id: \.offset) { _, name in
                row { Label(name, systemImage: "person.fill") }
            }
        }

        @ViewBuilder private var available: some View {
            heading(Text("Open Groups", bundle: .module, comment: "Header over the SyncPlay groups to join."))
            ForEach(syncPlay.groups, id: \.groupID) { group in
                row {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.groupName ?? "")
                        Text((group.participants ?? []).joined(separator: ", "))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        run { await syncPlay.join(group) }
                    } label: {
                        Text("Join", bundle: .module, comment: "Button that joins a SyncPlay group.").macChip()
                    }
                    .buttonStyle(.plain)
                }
            }
            if syncPlay.groups.isEmpty {
                Text("No groups are open.", bundle: .module, comment: "Shown when there's no SyncPlay group.")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
        }

        private var startButton: some View {
            Button {
                run {
                    let name = session.account?.user.name ?? ""
                    await syncPlay.create(
                        named: String(
                            localized: "\(name)'s group", bundle: .module,
                            comment: "The name of a new SyncPlay group."))
                }
            } label: {
                Label {
                    Text("Start a Group", bundle: .module, comment: "Button that makes a SyncPlay group.")
                } icon: {
                    Image(systemName: "plus")
                }
                .macChip(isSelected: true)
            }
            .buttonStyle(.plain)
        }

        private var leaveButton: some View {
            Button {
                syncPlay.leave()
            } label: {
                Text("Leave Group", bundle: .module, comment: "Button that leaves a SyncPlay group.").macChip()
            }
            .buttonStyle(.plain)
        }

        private func heading(_ title: Text) -> some View {
            title.font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
        }

        private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
            HStack { content() }
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, Spacing.medium)
                .frame(maxWidth: 720, minHeight: 52, alignment: .leading)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
        }

        private func run(_ action: @escaping () async -> Void) {
            isBusy = true
            Task {
                await action()
                isBusy = false
            }
        }
    }
#endif
