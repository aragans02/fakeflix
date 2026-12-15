import SerafinCore
import SwiftUI

/// When Fakeflix loads things ahead of time, and the connection diagnostics.
struct DataLoadingSection: View {
    @State private var choice = BackgroundLoading.current
    #if os(iOS)
        @State private var smartDownloads = SmartDownloads.isOn
    #endif

    var body: some View {
        Section {
            Picker(selection: $choice) {
                Text(String(localized: "Wi-Fi Only", bundle: .module, comment: "Background loading choice."))
                    .tag(BackgroundLoading.wifiOnly)
                Text(String(localized: "Wi-Fi and Mobile Data", bundle: .module, comment: "Background loading choice."))
                    .tag(BackgroundLoading.always)
                Text(String(localized: "Off", bundle: .module, comment: "Background loading choice.")).tag(
                    BackgroundLoading.off)
            } label: {
                Text(String(localized: "Load Ahead", bundle: .module, comment: "Setting: background loading."))
            }
            .onChange(of: choice) { _, choice in BackgroundLoading.current = choice }
            #if os(iOS)
                Toggle(isOn: $smartDownloads) {
                    Text(String(localized: "Smart Downloads", bundle: .module, comment: "Setting: download what's next."))
                    Text(
                        String(
                            localized:
                                "On home Wi-Fi, downloads the next two episodes of the first three shows in Next Up, and the part of the audiobook you're listening to with the one after it.",
                            bundle: .module, comment: "Explanation of Smart Downloads."))
                }
                .onChange(of: smartDownloads) { _, on in SmartDownloads.isOn = on }
            #endif
            NavigationLink {
                ConnectionDiagnosticsView()
            } label: {
                Text(String(localized: "Connection Diagnostics", bundle: .module, comment: "Settings link."))
            }
        } header: {
            Text(String(localized: "Data", bundle: .module, comment: "Settings section header."))
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        let used = ByteCountFormatter.string(fromByteCount: BackgroundBudget.shared.usedToday, countStyle: .file)
        let allowance = ByteCountFormatter.string(
            fromByteCount: BackgroundBudget.dailyMobileAllowance, countStyle: .file)
        return String(
            localized:
                "When nothing else needs the connection, Fakeflix loads each tab's lists and pictures so they open at once. On mobile data it uses up to \(allowance) a day for this (\(used) today). What's on screen always loads first.",
            bundle: .module, comment: "Explanation under Load Ahead.")
    }
}

/// Every request the app has made lately: how long each took and how big it was, for finding what's slow.
struct ConnectionDiagnosticsView: View {
    @State private var records: [RequestRecord] = []
    @State private var copied = false
    private let network = NetworkWatcher.shared

    var body: some View {
        let summary = RequestSummary(records)
        List {
            Section {
                LabeledContent(
                    String(localized: "Connection", bundle: .module, comment: "Diagnostics row."), value: networkName)
                LabeledContent(
                    String(localized: "Requests", bundle: .module, comment: "Diagnostics row."),
                    value: "\(summary.count) (\(summary.failures) failed)")
                LabeledContent(
                    String(localized: "Typical Time", bundle: .module, comment: "Diagnostics row: median duration."),
                    value: milliseconds(summary.medianDuration))
                LabeledContent(
                    String(localized: "Waiting for Server", bundle: .module, comment: "Diagnostics row: median wait."),
                    value: milliseconds(summary.medianWaiting))
                LabeledContent(
                    String(localized: "Slowest", bundle: .module, comment: "Diagnostics row."),
                    value: milliseconds(summary.slowestDuration))
                LabeledContent(
                    String(localized: "Data", bundle: .module, comment: "Diagnostics row: bytes received."),
                    value: ByteCountFormatter.string(fromByteCount: summary.bytes, countStyle: .file))
                LabeledContent(
                    String(localized: "Unpacked", bundle: .module, comment: "Diagnostics row: bytes after decompression."),
                    value: ByteCountFormatter.string(fromByteCount: summary.decodedBytes, countStyle: .file))
                LabeledContent(
                    String(localized: "Pictures", bundle: .module, comment: "Diagnostics row."),
                    value:
                        "\(summary.imageCount), \(ByteCountFormatter.string(fromByteCount: summary.imageBytes, countStyle: .file))"
                )
                LabeledContent(
                    String(localized: "Reused Connections", bundle: .module, comment: "Diagnostics row."),
                    value: summary.reusedShare.formatted(.percent.precision(.fractionLength(0))))
                LabeledContent(
                    String(localized: "Protocols", bundle: .module, comment: "Diagnostics row."),
                    value: summary.protocols.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", "))
            } footer: {
                Text(
                    String(
                        localized:
                            "Waiting for Server is the round trip: mostly the remote connection. Data much smaller than Unpacked means the server is compressing its answers.",
                        bundle: .module, comment: "Diagnostics explanation."))
            }
            Section {
                Button(copied ? String(localized: "Copied", bundle: .module, comment: "Button after copying.")
                    : String(localized: "Copy Report", bundle: .module, comment: "Button copying the report.")) {
                    #if canImport(UIKit)
                        UIPasteboard.general.string = RequestSummary.report(records, network: networkName)
                    #endif
                    copied = true
                }
                Button(String(localized: "Start Again", bundle: .module, comment: "Button clearing the records.")) {
                    RequestLog.shared.clear()
                    records = []
                    copied = false
                }
            }
            Section(String(localized: "Recent", bundle: .module, comment: "Diagnostics section header.")) {
                ForEach(records.filter { !$0.fromCache }.prefix(150)) { record in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.path)
                            .font(.footnote.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(
                            "\(milliseconds(record.duration)) · \(ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file)) · \(record.isHome ? "home" : "away") · \(record.status.map(String.init) ?? "failed")"
                        )
                        .font(.caption)
                        .foregroundStyle(record.duration > 1.5 || record.failed ? .red : .secondary)
                    }
                }
            }
        }
        .navigationTitle(String(localized: "Connection Diagnostics", bundle: .module, comment: "Screen title."))
        .task {
            while !Task.isCancelled {
                records = RequestLog.shared.records()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var networkName: String {
        switch NetworkConditions.shared.kind {
        case .home: String(localized: "Home", bundle: .module, comment: "Connection kind.")
        case .otherWiFi: String(localized: "Away, Wi-Fi", bundle: .module, comment: "Connection kind.")
        case .mobile: String(localized: "Away, mobile data", bundle: .module, comment: "Connection kind.")
        case .offline: String(localized: "Offline", bundle: .module, comment: "Connection kind.")
        }
    }

    private func milliseconds(_ seconds: TimeInterval) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }
}
