import CoreImage.CIFilterBuiltins
import SerafinCore
import SerafinDesign
import SwiftUI

#if os(iOS)

    extension Jam {
        /// The chip on the Music home: how many guests are in while a Jam is on.
        var chipTitle: String {
            guard isOn, !guests.isEmpty else {
                return String(
                    localized: "Jam", bundle: .module, comment: "Chip opening the Jam, where guests control the music.")
            }
            return String(
                localized: "Jam · \(guests.count)", bundle: .module, comment: "Jam chip with how many guests are in.")
        }

        /// The player's menu item.
        var menuTitle: String {
            isOn
                ? String(localized: "Show Jam", bundle: .module, comment: "Menu item that shows the Jam that's on.")
                : String(
                    localized: "Start a Jam", bundle: .module, comment: "Menu item that lets guests control the music.")
        }
    }

    /// Starts a Jam, then shows its QR code and link, who's in it, and how to end it.
    struct JamView: View {
        @Environment(AppSession.self) private var session: AppSession?
        @Environment(MusicFavourites.self) private var favourites: MusicFavourites?
        @Environment(\.dismiss) private var dismiss
        private let jam = Jam.shared

        var body: some View {
            NavigationStack {
                Group {
                    if jam.isOn, let link = jam.link {
                        JamDetails(jam: jam, link: link)
                    } else {
                        JamIntroduction(state: jam.state) {
                            if let session { jam.start(session: session, favourites: favourites) }
                        }
                    }
                }
                .animation(.snappy, value: jam.isOn)
                .navigationTitle(String(localized: "Jam", bundle: .module, comment: "Title of the Jam screen."))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                }
            }
            .presentationDetents([.large])
            .scrollIndicators(.hidden)
            .sensoryFeedback(.success, trigger: jam.isOn) { _, isOn in isOn }
        }
    }

    /// What a Jam is, with the button that starts one.
    private struct JamIntroduction: View {
        let state: Jam.State
        let start: () -> Void

        private var problem: JamProblem? {
            if case .failed(let problem) = state { problem } else { nil }
        }

        var body: some View {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.system(size: 56, weight: .semibold))
                        .foregroundStyle(.tint)
                        .symbolEffect(.variableColor.iterative, isActive: state == .starting)
                        .padding(.top, 48)
                        .accessibilityHidden(true)
                    Text(
                        String(
                            localized: "Pick the Music Together", bundle: .module, comment: "Heading on the Jam screen."
                        )
                    )
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    Text(
                        String(
                            localized:
                                "Friends scan a code or open a link to browse your music in their browser. They can play, queue, skip and edit playlists, just like you. Everything plays from this iPhone.",
                            bundle: .module, comment: "What a Jam does.")
                    )
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    Button(action: start) {
                        Group {
                            if state == .starting {
                                ProgressView()
                            } else {
                                Text(String(localized: "Start a Jam", bundle: .module, comment: "Button."))
                                    .font(.headline)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(state == .starting)
                    .padding(.top, 8)
                    if let problem {
                        Label(problem.message, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 28)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// The Jam that's on: its code, its link, who's in it, and what the host can do about them.
    private struct JamDetails: View {
        let jam: Jam
        let link: URL
        @State private var asksForNewLink = false

        var body: some View {
            List {
                Section {
                    VStack(spacing: 16) {
                        JamCode(link: link)
                            .frame(maxWidth: 240)
                        Text(String(localized: "Scan to Join", bundle: .module, comment: "Under the Jam's QR code."))
                            .font(.headline)
                        ShareLink(item: link) {
                            Label(
                                String(
                                    localized: "Share Link", bundle: .module,
                                    comment: "Button that sends the Jam's link."),
                                systemImage: "square.and.arrow.up"
                            )
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.glassProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                } footer: {
                    if !jam.worksAnywhere {
                        Text(
                            String(
                                localized: "This link only works on the same network as your server.", bundle: .module,
                                comment: "Note under the Jam's link."))
                    }
                }
                Section {
                    if !jam.isConnected {
                        Label {
                            Text(
                                String(
                                    localized: "Reconnecting…", bundle: .module, comment: "The Jam lost its connection."
                                ))
                        } icon: {
                            ProgressView()
                        }
                        .foregroundStyle(.secondary)
                    }
                    if jam.guests.isEmpty {
                        Text(
                            String(
                                localized: "No one has joined yet.", bundle: .module,
                                comment: "Empty list of Jam guests.")
                        )
                        .foregroundStyle(.secondary)
                    }
                    ForEach(jam.guests) { guest in
                        HStack {
                            Label(guest.name, systemImage: "person.fill")
                            Spacer()
                            Button(role: .destructive) {
                                withAnimation { jam.remove(guest) }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(
                                String(
                                    localized: "Remove \(guest.name)", bundle: .module,
                                    comment: "Takes a guest out of the Jam."))
                        }
                    }
                } header: {
                    Text(String(localized: "Guests", bundle: .module, comment: "Heading over who's in the Jam."))
                } footer: {
                    Text(
                        String(
                            localized:
                                "Anyone with the link can control your music and change your playlists and favourites until the Jam ends. It ends by itself after 12 hours.",
                            bundle: .module, comment: "Note under the Jam's guests."))
                }
                Section {
                    Button {
                        asksForNewLink = true
                    } label: {
                        Label(
                            String(localized: "Make a New Link", bundle: .module, comment: "Button."),
                            systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button(role: .destructive) {
                        jam.end()
                    } label: {
                        Label(
                            String(localized: "End Jam", bundle: .module, comment: "Button."),
                            systemImage: "stop.circle"
                        )
                        .foregroundStyle(.red)
                    }
                }
            }
            .confirmationDialog(
                String(
                    localized: "Make a new link?", bundle: .module, comment: "Question before replacing the Jam's link."
                ),
                isPresented: $asksForNewLink, titleVisibility: .visible
            ) {
                Button(String(localized: "Make a New Link", bundle: .module, comment: "Button.")) { jam.makeNewLink() }
            } message: {
                Text(
                    String(
                        localized: "Everyone leaves, and the old link stops working.", bundle: .module,
                        comment: "What making a new Jam link does."))
            }
        }
    }

    /// The link as a QR code, dark on white in any appearance so every camera reads it.
    private struct JamCode: View {
        let link: URL
        @State private var image: CGImage?

        var body: some View {
            Group {
                if let image {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                } else {
                    Color.clear
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(16)
            .background(.white, in: .rect(cornerRadius: 24, style: .continuous))
            .task(id: link) { image = JamCode.make(link) }
            .accessibilityElement()
            .accessibilityLabel(
                String(localized: "QR code for the Jam's link", bundle: .module, comment: "Spoken label.")
            )
            .accessibilityAddTraits(.isImage)
        }

        private static func make(_ link: URL) -> CGImage? {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(link.absoluteString.utf8)
            filter.correctionLevel = "M"
            guard let code = filter.outputImage else { return nil }
            return CIContext().createCGImage(code, from: code.extent)
        }
    }

    #if DEBUG
        #Preview("Light") {
            JamView()
        }

        #Preview("Dark") {
            JamView()
                .preferredColorScheme(.dark)
        }

        #Preview("Largest text") {
            JamView()
                .dynamicTypeSize(.accessibility5)
        }

        #Preview("Code") {
            JamCode(link: URL(string: "https://media.example.com/jam/abcdefghijklmnopqrstuvwx") ?? .temporaryDirectory)
                .padding()
        }
    #endif
#endif
