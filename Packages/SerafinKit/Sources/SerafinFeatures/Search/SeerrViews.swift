import SerafinCore
import SerafinDesign
import SwiftUI

// Films and shows that aren't in the library, found and requested through Seerr, and the user's requests with how far
// each has got. All through the Jellyfin Enhanced plugin; where the server doesn't have it, none of this shows.

/// What Seerr finds for a search that isn't in the library, as a row under the library's own results, like the
/// Jellyfin Enhanced plugin's Discover on Seerr.
struct SeerrSection: View {
    let term: String
    /// Told the Jellyfin IDs of what Seerr found that's in the library after all, perhaps under another name.
    var foundInLibrary: ([String]) -> Void = { _ in }
    @Environment(\.audioLibrary) private var library
    @State private var results: [SeerrResult] = []
    @State private var status: SeerrUserStatus?
    @State private var checked = false
    @State private var chosen: SeerrResult?

    /// The results not in the library yet.
    private var missing: [SeerrResult] {
        results.filter { $0.status != .available && $0.mediaInfo?.jellyfinMediaId == nil }
    }

    var body: some View {
        // A VStack, not a Group: a Group passes its modifiers to its children, and with none yet the search below
        // would never start.
        VStack(alignment: .leading, spacing: 0) {
            if checked, status == nil {
                Label(
                    String(
                        localized: "Couldn't reach Seerr to look for films and shows that aren't here yet.",
                        bundle: .module, comment: "Shown when the Seerr check fails."),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else if let status, !status.isUsable {
                Label(
                    String(
                        localized: "Link your account in Seerr to find and request films and shows that aren't here yet.",
                        bundle: .module, comment: "Shown when the user's Jellyfin account isn't linked to Seerr."),
                    systemImage: "link"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else if !missing.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    Text(String(localized: "Discover on Seerr", bundle: .module, comment: "Heading over Seerr results."))
                        .typography(.title)
                        .foregroundStyle(.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(missing) { result in
                                Button {
                                    chosen = result
                                } label: {
                                    DiscoverCard(result: result).frame(width: 130)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
            }
        }
        .task(id: term) { await load() }
        .sheet(item: $chosen) { result in
            SeerrDetailSheet(result: result) { requested in
                if let index = results.firstIndex(where: { $0.id == requested.id }) {
                    results[index] = requested
                }
            }
        }
    }

    private func load() async {
        guard let library else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        if !checked {
            status = await library.seerrUserStatus()
            checked = true
        }
        guard status?.isUsable == true else { return }
        let found = (try? await library.seerrSearch(term)) ?? []
        guard !Task.isCancelled else { return }
        results = found
        let here = found.filter { $0.status == .available || $0.status == .partlyAvailable }
            .compactMap { $0.mediaInfo?.jellyfinMediaId }
        if !here.isEmpty { foundInLibrary(here) }
    }
}

/// A Seerr result as the Jellyfin Enhanced plugin shows one: poster with its kind across the middle, then title, year
/// and rating.
private struct DiscoverCard: View {
    let result: SeerrResult

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AsyncImage(url: result.posterURL) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.quaternary)
                    .overlay { Image(systemName: "film").foregroundStyle(.secondary) }
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay {
                Text(
                    result.mediaType == "tv"
                        ? String(localized: "SERIES", bundle: .module, comment: "Kind badge on a Seerr card.")
                        : String(localized: "MOVIE", bundle: .module, comment: "Kind badge on a Seerr card.")
                )
                .font(.caption2.weight(.heavy))
                .kerning(0.8)
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    result.mediaType == "tv" ? Color(red: 0.86, green: 0.2, blue: 0.62) : Color(red: 0.25, green: 0.4, blue: 0.95),
                    in: .capsule)
            }
            .overlay(alignment: .topTrailing) {
                if result.status != .notRequested {
                    SeerrBadge(status: result.status).padding(6)
                }
            }
            Text(result.displayTitle)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            HStack(spacing: 6) {
                if let year = result.year { Text(year) }
                if let rating = result.voteAverage, rating > 0 {
                    Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.yellow)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A small label for where a request stands.
struct SeerrBadge: View {
    let status: SeerrStatus

    var body: some View {
        Text(status.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(status.colour.opacity(0.9), in: .capsule)
            .foregroundStyle(.white)
    }
}

extension SeerrStatus {
    /// A word or two for the status.
    var label: String {
        switch self {
        case .notRequested: String(localized: "Not Requested", bundle: .module, comment: "Seerr status.")
        case .pendingApproval: String(localized: "Waiting for Approval", bundle: .module, comment: "Seerr status.")
        case .approved: String(localized: "Requested", bundle: .module, comment: "Seerr status.")
        case .downloading: String(localized: "Downloading", bundle: .module, comment: "Seerr status.")
        case .partlyAvailable: String(localized: "Partly Available", bundle: .module, comment: "Seerr status.")
        case .available: String(localized: "Available", bundle: .module, comment: "Seerr status.")
        case .declined: String(localized: "Declined", bundle: .module, comment: "Seerr status.")
        }
    }

    var colour: Color {
        switch self {
        case .notRequested: .gray
        case .pendingApproval: .orange
        case .approved: .indigo
        case .downloading: .blue
        case .partlyAvailable: .teal
        case .available: .green
        case .declined: .red
        }
    }
}

/// A film or show from Seerr: poster, year, overview, and Request.
private struct SeerrDetailSheet: View {
    let result: SeerrResult
    let requested: (SeerrResult) -> Void
    @Environment(\.audioLibrary) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var isRequesting = false
    @State private var didRequest = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        AsyncImage(url: result.posterURL) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            Rectangle().fill(.quaternary)
                        }
                        .frame(width: 120, height: 180)
                        .clipShape(.rect(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(result.displayTitle).font(.title2.bold())
                            Text(
                                [
                                    result.mediaType == "tv"
                                        ? String(localized: "Show", bundle: .module, comment: "Kind of title.")
                                        : String(localized: "Film", bundle: .module, comment: "Kind of title."),
                                    result.year,
                                ].compactMap { $0 }.joined(separator: " · ")
                            )
                            .foregroundStyle(.secondary)
                            SeerrBadge(status: didRequest ? .pendingApproval : result.status)
                        }
                    }
                    requestButton
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let overview = result.overview, !overview.isEmpty {
                        Text(overview)
                    }
                }
                .padding()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var requestButton: some View {
        if result.status == .notRequested || result.status == .declined, !didRequest {
            Button {
                Task { await request() }
            } label: {
                HStack {
                    if isRequesting { ProgressView() }
                    Label(
                        result.mediaType == "tv"
                            ? String(localized: "Request All Seasons", bundle: .module, comment: "Button.")
                            : String(localized: "Request", bundle: .module, comment: "Button."),
                        systemImage: "plus.circle.fill")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(isRequesting)
        } else if didRequest {
            Label(
                String(
                    localized: "Requested. Follow it in Your Requests.", bundle: .module,
                    comment: "Shown after a request is sent."),
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(.green)
        }
    }

    private func request() async {
        guard let library else { return }
        isRequesting = true
        defer { isRequesting = false }
        do {
            try await library.seerrRequest(result)
            didRequest = true
            requested(result)
        } catch {
            failure = UserMessage(error).message
        }
    }
}

// MARK: - Requests

/// Everything the user has asked for, with how far each has got: films and shows through Seerr, and songs from
/// imported playlists.
struct RequestsView: View {
    @Environment(\.audioLibrary) private var library
    @State private var requests: [SeerrRequest]?
    @State private var details: [Int: SeerrDetails] = [:]
    @State private var imports: [PlaylistImport] = []
    @State private var failure: String?

    var body: some View {
        List {
            Section {
                if let requests {
                    if requests.isEmpty {
                        Text(
                            String(
                                localized: "Nothing requested yet. Search for a film or show that isn't here to ask for it.",
                                bundle: .module, comment: "No Seerr requests."))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(requests) { request in
                        RequestRow(request: request, details: request.media?.tmdbId.flatMap { details[$0] })
                    }
                } else if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            } header: {
                Text(String(localized: "Films and Shows", bundle: .module, comment: "Requests section header."))
            }
            #if os(iOS)
            if !imports.isEmpty {
                Section {
                    ForEach(imports) { saved in
                        NavigationLink {
                            ImportDetailView(saved: saved)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(saved.name)
                                let missing = saved.tracks.count - saved.matchedCount
                                Text(
                                    missing == 0
                                        ? String(localized: "All songs here", bundle: .module, comment: "Import progress.")
                                        : String(
                                            localized: "\(missing) songs still coming", bundle: .module,
                                            comment: "Import progress."))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                ProgressView(value: Double(saved.matchedCount), total: Double(max(saved.tracks.count, 1)))
                            }
                        }
                    }
                } header: {
                    Text(String(localized: "Music", bundle: .module, comment: "Requests section header."))
                }
            }
            #endif
        }
        .navigationTitle(String(localized: "Your Requests", bundle: .module, comment: "Screen title."))
        .macInlineTitle()
        .refreshable { await load() }
        .task {
            // Downloads move on while the screen is open.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func load() async {
        guard let library else { return }
        imports = ((try? await library.imports()) ?? []).filter { $0.matchedCount < $0.tracks.count }
        guard await library.seerrUserStatus()?.isUsable == true else {
            failure = String(
                localized: "Requests for films and shows need Seerr, through the Jellyfin Enhanced plugin, with your account linked.",
                bundle: .module, comment: "Requests unavailable.")
            requests = nil
            return
        }
        do {
            let loaded = try await library.seerrRequests()
            requests = loaded
            for request in loaded {
                guard let id = request.media?.tmdbId, details[id] == nil else { continue }
                details[id] = try? await library.seerrDetails(tmdbID: id, mediaType: request.media?.mediaType ?? request.type ?? "movie")
            }
        } catch {
            failure = UserMessage(error).message
        }
    }
}

/// One request: poster, title, where it stands, and a progress bar while it downloads.
private struct RequestRow: View {
    let request: SeerrRequest
    let details: SeerrDetails?

    private var download: SeerrDownload? { request.media?.downloadStatus?.first }

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: details?.posterURL) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.quaternary)
            }
            .frame(width: 48, height: 72)
            .clipShape(.rect(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(details?.displayTitle ?? String(localized: "Loading…", bundle: .module, comment: "Title loading."))
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    SeerrBadge(status: request.progress)
                    if let year = details?.year {
                        Text(year).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let download, let fraction = download.fraction {
                    ProgressView(value: fraction)
                    Text(downloadText(download, fraction: fraction))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func downloadText(_ download: SeerrDownload, fraction: Double) -> String {
        let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
        if let finishes = download.finishes, finishes > .now {
            let left = finishes.formatted(.relative(presentation: .numeric))
            return String(localized: "\(percent) · done \(left)", bundle: .module, comment: "Download progress.")
        }
        return percent
    }
}
