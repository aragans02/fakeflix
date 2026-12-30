import NukeUI
import SerafinCore
import SerafinDesign
import SwiftUI

/// Opens Settings as a sheet, from the profile button in a root screen's toolbar.
struct ShowSettingsAction: Sendable {
    private let open: @MainActor @Sendable () -> Void

    init(_ open: @escaping @MainActor @Sendable () -> Void) {
        self.open = open
    }

    /// Opens Settings.
    @MainActor func callAsFunction() {
        open()
    }
}

extension EnvironmentValues {
    /// Opens Settings as a sheet. Does nothing outside the tabs, as in previews.
    @Entry var showSettings = ShowSettingsAction {}
}

extension View {
    /// Puts the profile button, which opens Settings, in the top-trailing corner of a root screen's toolbar.
    func profileToolbar() -> some View {
        #if targetEnvironment(macCatalyst)
            // The menu at the top of the window has it, on every page.
            self
        #else
            toolbar {
                ToolbarItem(placement: .primaryAction) {
                    ProfileButton()
                }
                // The picture is its own round control, so it goes without the toolbar's shared glass.
                .sharedBackgroundVisibility(.hidden)
            }
        #endif
    }
}

/// The signed-in user's picture, or their initial, which opens Settings.
struct ProfileButton: View {
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(\.artwork) private var artwork
    @Environment(\.displayScale) private var scale
    @Environment(\.showSettings) private var showSettings
    @State private var imageTag: String?

    /// The avatar's diameter.
    static let size: CGFloat = 28

    var body: some View {
        Button {
            showSettings()
        } label: {
            avatar
                .overlay(alignment: .bottomTrailing) {
                    ConnectionBadge(place: place)
                        .offset(x: 3, y: 3)
                }
                #if targetEnvironment(macCatalyst)
                    .frame(width: 38, height: 34)
                #else
                    // At least 44 points to touch, though the picture is smaller.
                    .frame(width: 44, height: 44)
                #endif
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Settings", bundle: .module, comment: "Title of the settings screen."))
        .accessibilityValue(place.description)
        .accessibilityHint(
            String(
                localized: "Accounts, playback, appearance and privacy", bundle: .module,
                comment: "Hint on the profile button, which opens Settings.")
        )
        .task(id: session?.account?.key) {
            imageTag = try? await session?.library?.profileImageTag()
        }
    }

    /// Where the server is being reached from now.
    private var place: ConnectionPlace {
        ConnectionPlace(
            isOnline: NetworkWatcher.shared.connection.isOnline, address: session?.account?.server.url)
    }

    @ViewBuilder private var avatar: some View {
        let name = session?.account?.user.name ?? ""
        if let artwork, let user = session?.account?.user,
            let request = artwork.request(userImage: user.id, tag: imageTag, width: Self.size, scale: scale)
        {
            LazyImage(request: request) { state in
                ProfileAvatar(name: name, image: state.image, size: Self.size)
            }
            .pipeline(artwork.pipeline)
        } else {
            ProfileAvatar(name: name.isEmpty ? "S" : name, image: nil, size: Self.size)
        }
    }
}

/// Whether the app reaches its server at home, away over the internet, or not at all.
enum ConnectionPlace: Equatable {
    case home, away, offline

    init(isOnline: Bool, address: URL?) {
        if !isOnline {
            self = .offline
        } else if let address, ServerAddressKind(address) == .local {
            self = .home
        } else {
            self = .away
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .away: "globe"
        case .offline: "wifi.slash"
        }
    }

    var tint: Color {
        switch self {
        case .home: .green
        case .away: .blue
        case .offline: .gray
        }
    }

    /// What VoiceOver says about it.
    var description: String {
        switch self {
        case .home:
            String(
                localized: "Connected at home", bundle: .module, comment: "Connection badge: server reached at home.")
        case .away:
            String(
                localized: "Connected away from home", bundle: .module,
                comment: "Connection badge: server reached over the internet.")
        case .offline:
            String(localized: "Offline", bundle: .module, comment: "Connection badge: no connection.")
        }
    }
}

/// The small mark on the profile picture saying whether the server is reached at home, away, or not at all, so a slow
/// screen away from home is expected rather than a surprise.
struct ConnectionBadge: View {
    let place: ConnectionPlace

    var body: some View {
        Image(systemName: place.symbol)
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 13, height: 13)
            .background(place.tint, in: .circle)
            .overlay(Circle().strokeBorder(.background, lineWidth: 1.5))
            .contentTransition(.symbolEffect(.replace))
            .animation(.snappy, value: place)
            .accessibilityHidden(true)
    }
}
