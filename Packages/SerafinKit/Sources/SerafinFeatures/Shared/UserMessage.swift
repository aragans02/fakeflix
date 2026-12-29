import Foundation
import SerafinCore
import SerafinPlayback

/// What a failure means to the user: a short title, a plain explanation and a symbol. Never a raw system error.
struct UserMessage: Equatable, Identifiable, Sendable {
    let title: String
    let message: String
    let systemImage: String
    /// Whether the server has ended the sign-in, so the way forward is signing in again rather than retrying.
    let needsSignIn: Bool

    var id: String { title + message }

    init(title: String, message: String, systemImage: String = "exclamationmark.triangle", needsSignIn: Bool = false) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.needsSignIn = needsSignIn
    }

    /// The message for an error from talking to the server named `serverName`, which names it when none of its
    /// addresses answers, rather than an address the user may not know it by.
    init(_ error: any Error, serverName: String?) {
        if let serverName, let error = error as? SerafinError, error == .serverUnreachable {
            self = Self.unreachable(serverName: serverName)
        } else {
            self.init(error)
        }
    }

    /// The message for an error from SerafinCore or SerafinPlayback. Anything else reads as an unexpected answer.
    init(_ error: any Error) {
        if let error = error as? PlaybackError {
            self = Self.playback(error)
            return
        }
        if let error = error as? DownloadError {
            self = Self.download(error)
            return
        }
        guard let error = error as? SerafinError else {
            self = Self.unexpected
            return
        }
        switch error {
        case .invalidAddress:
            self.init(
                title: String(
                    localized: "Check the Address", bundle: .module, comment: "Title when a server address is wrong."),
                message: String(
                    localized: "Enter your server's address, such as jellyfin.example.com or 192.168.1.20:8096.",
                    bundle: .module,
                    comment: "Explanation when a server address can't be used."
                ),
                systemImage: "link"
            )
        case .insecureTransport:
            self.init(
                title: String(
                    localized: "This Server Needs HTTPS", bundle: .module,
                    comment: "Title when plain HTTP is refused."),
                message: String(
                    localized:
                        "Fakeflix only uses unencrypted connections on your own network. Use the server's https:// address instead.",
                    bundle: .module,
                    comment: "Explanation when plain HTTP to a public server is refused."
                ),
                systemImage: "lock.slash"
            )
        case .untrustedCertificate:
            self.init(
                title: String(
                    localized: "Unrecognized Certificate", bundle: .module,
                    comment: "Title when a certificate isn't trusted."),
                message: String(
                    localized: "The server's certificate has changed or isn't trusted. Check it before connecting.",
                    bundle: .module,
                    comment: "Explanation when a certificate isn't trusted."
                ),
                systemImage: "lock.trianglebadge.exclamationmark"
            )
        case .offline:
            self.init(
                title: String(
                    localized: "You're Offline", bundle: .module,
                    comment: "Title when the device has no network connection."),
                message: String(
                    localized: "Connect to Wi-Fi or turn on cellular data to reach your server.",
                    bundle: .module,
                    comment: "Explanation when the device has no network connection."
                ),
                systemImage: "wifi.slash"
            )
        case .serverUnreachable:
            self = Self.unreachable(serverName: nil)
        case .plainHTTPBlocked:
            self.init(
                title: String(
                    localized: "iOS Blocked This Connection", bundle: .module,
                    comment: "Title when iOS refuses plain HTTP to an address."),
                message: String(
                    localized:
                        "iOS doesn't allow unencrypted connections to this address. Use the server's https:// address instead.",
                    bundle: .module,
                    comment: "Explanation when iOS refuses plain HTTP to an address."
                ),
                systemImage: "lock.shield"
            )
        case .notAllowedFromThisNetwork:
            self.init(
                title: String(
                    localized: "The Server Only Allows Its Own Network", bundle: .module,
                    comment: "Title when Jellyfin's network settings turn the device away."),
                message: String(
                    localized:
                        "In Jellyfin's dashboard, open Networking and turn on remote connections, or add this network to LAN networks. For Tailscale, that's 100.64.0.0/10.",
                    bundle: .module,
                    comment:
                        "Explanation when Jellyfin's network settings turn the device away. Networking and LAN networks are Jellyfin's own names."
                ),
                systemImage: "network.badge.shield.half.filled"
            )
        case .notJellyfin:
            self.init(
                title: String(
                    localized: "That's Not a Jellyfin Server", bundle: .module,
                    comment: "Title when the address isn't Jellyfin."),
                message: String(
                    localized: "Something answered at that address, but it isn't Jellyfin. Check the address and port.",
                    bundle: .module,
                    comment: "Explanation when the address isn't a Jellyfin server."
                ),
                systemImage: "questionmark.diamond"
            )
        case .unsupportedServerVersion(let version):
            self.init(
                title: String(
                    localized: "This Server Needs an Update", bundle: .module,
                    comment: "Title when the server is too old."),
                message: String(
                    localized: """
                        Fakeflix works with Jellyfin 10.10 or newer and is tested through \
                        \(PublicServerInfo.newestTestedVersion). This server runs \(version).
                        """,
                    bundle: .module,
                    comment:
                        "Explanation when the server is too old. The first argument is the newest Jellyfin version Fakeflix is tested with, such as 12.4, and the second is the server's, such as 10.9.11."
                ),
                systemImage: "arrow.down.circle"
            )
        case .differentServer:
            self.init(
                title: String(
                    localized: "That's Another Server", bundle: .module,
                    comment: "Title when an address added to a server answers as a different Jellyfin server."),
                message: String(
                    localized: "A different Jellyfin server answers at that address. Add it as a server of its own.",
                    bundle: .module,
                    comment: "Explanation when an address added to a server answers as a different Jellyfin server."
                ),
                systemImage: "server.rack"
            )
        case .tooManyAddresses:
            self.init(
                title: String(
                    localized: "This Server Has Four Addresses", bundle: .module,
                    comment: "Title when a server already has as many addresses as Fakeflix keeps."),
                message: String(
                    localized: "Remove one in Settings before adding another.",
                    bundle: .module,
                    comment: "Explanation when a server already has as many addresses as Fakeflix keeps."
                ),
                systemImage: "network"
            )
        case .invalidCredentials:
            self.init(
                title: String(
                    localized: "Wrong Username or Password", bundle: .module,
                    comment: "Title when sign-in is refused."),
                message: String(
                    localized: "Check them and try again.",
                    bundle: .module,
                    comment: "Explanation when sign-in is refused."
                ),
                systemImage: "person.crop.circle.badge.xmark"
            )
        case .quickConnectDisabled:
            self.init(
                title: String(
                    localized: "Quick Connect Is Off", bundle: .module,
                    comment: "Title when Quick Connect is disabled."),
                message: String(
                    localized: "This server has Quick Connect turned off, so sign in with your password.",
                    bundle: .module,
                    comment: "Explanation when Quick Connect is disabled."
                ),
                systemImage: "qrcode"
            )
        case .quickConnectExpired:
            self.init(
                title: String(
                    localized: "The Code Expired", bundle: .module, comment: "Title when a Quick Connect code expires."),
                message: String(
                    localized: "Get a new code and enter it within a few minutes.",
                    bundle: .module,
                    comment: "Explanation when a Quick Connect code expires."
                ),
                systemImage: "clock.badge.xmark"
            )
        case .notSignedIn:
            self.init(
                title: String(localized: "Signed Out", bundle: .module, comment: "Title when a sign-in has ended."),
                message: String(
                    localized: "The server ended this sign-in. Sign in again to keep watching.",
                    bundle: .module,
                    comment: "Explanation when the server no longer accepts the sign-in."
                ),
                systemImage: "person.crop.circle.badge.exclamationmark",
                needsSignIn: true
            )
        case .notFound:
            self.init(
                title: String(
                    localized: "Can't Find This Item", bundle: .module, comment: "Title when an item is missing."),
                message: String(
                    localized: "It may have been removed from your library.",
                    bundle: .module,
                    comment: "Explanation when an item is missing."
                ),
                systemImage: "questionmark.square.dashed"
            )
        case .keychain, .keychainDataCorrupt:
            self.init(
                title: String(
                    localized: "Can't Use Your Saved Sign-In", bundle: .module,
                    comment: "Title when the Keychain fails."),
                message: String(
                    localized: "iOS couldn't read or save your sign-in. Restart your device and try again.",
                    bundle: .module,
                    comment: "Explanation when the Keychain fails."
                ),
                systemImage: "key"
            )
        case .serverStoreUnavailable:
            self.init(
                title: String(
                    localized: "Can't Read Your Servers", bundle: .module,
                    comment: "Title when the server list fails."),
                message: String(
                    localized: "Fakeflix couldn't open its list of servers. Unlock your device and try again.",
                    bundle: .module,
                    comment: "Explanation when the saved server list can't be read."
                ),
                systemImage: "externaldrive.badge.exclamationmark"
            )
        case .unexpectedResponse:
            self = Self.unexpected
        }
    }

    private static func playback(_ error: PlaybackError) -> UserMessage {
        switch error {
        case .notPlayable:
            UserMessage(
                title: String(
                    localized: "Can't Play This", bundle: .module,
                    comment: "Title when the server has no version of an item that can play."),
                message: String(
                    localized:
                        "Your server has no version of this that Fakeflix can play, even by converting it. Check the file on the server.",
                    bundle: .module,
                    comment: "Explanation when the server has no version of an item that can play."
                ),
                systemImage: "play.slash"
            )
        case .notAllowed:
            UserMessage(
                title: String(
                    localized: "Playback Not Allowed", bundle: .module,
                    comment: "Title when the account may not play an item."),
                message: String(
                    localized: "Your account isn't allowed to play this. Ask the person who runs your server.",
                    bundle: .module,
                    comment: "Explanation when the account may not play an item."
                ),
                systemImage: "hand.raised"
            )
        case .tooManyStreams:
            UserMessage(
                title: String(
                    localized: "Too Many Streams", bundle: .module,
                    comment: "Title when the server is already playing as many streams as it allows."),
                message: String(
                    localized: "Your server is already playing as many streams as it allows. Try again when one ends.",
                    bundle: .module,
                    comment: "Explanation when the server is already playing as many streams as it allows."
                ),
                systemImage: "person.3"
            )
        case .playerFailed:
            UserMessage(
                title: String(
                    localized: "Playback Stopped", bundle: .module,
                    comment: "Title when the player can't play a stream."),
                message: String(
                    localized:
                        "Something went wrong playing this. Try again, or lower the streaming quality in Settings.",
                    bundle: .module,
                    comment: "Explanation when the player can't play a stream."
                )
            )
        }
    }

    /// The message for a video that can't be downloaded, and why.
    static func refused(_ refusal: DownloadRefusal) -> UserMessage {
        let title = String(
            localized: "Can't Download This", bundle: .module, comment: "Title when a video can't be downloaded.")
        return switch refusal {
        case .notAllowed:
            UserMessage(
                title: title,
                message: String(
                    localized:
                        "This video has to be converted to play on this device, and your server doesn't let your account have videos converted. Your server's administrator can allow it.",
                    bundle: .module,
                    comment:
                        "Explanation when a video needs converting for a download and the server's policy doesn't allow it."
                ),
                systemImage: "arrow.down.circle"
            )
        case .overQuality:
            UserMessage(
                title: title,
                message: String(
                    localized:
                        "This video is above your download quality, and your server doesn't let your account have it converted to fit. Set Download Quality to Maximum in Settings to download it as it is.",
                    bundle: .module,
                    comment:
                        "Explanation when a video is above the download quality and the server's policy doesn't allow converting it."
                ),
                systemImage: "arrow.down.circle"
            )
        case .unavailable:
            UserMessage(
                title: title,
                message: String(
                    localized:
                        "Your server can't make a copy of this video that plays on this device. You can still stream it.",
                    bundle: .module,
                    comment: "Explanation when the server offers nothing a download can save."
                ),
                systemImage: "arrow.down.circle"
            )
        }
    }

    /// Why episodes asked to download together, as a season, didn't all start: the first reason one didn't.
    enum UnstartedEpisodes {
        /// The server can't offer a copy the account may have.
        case refused(DownloadRefusal)
        /// The device ran out of space, so the rest weren't tried.
        case notEnoughSpace
        /// Anything else, as the server being out of reach.
        case failed(any Error)
    }

    /// The message for episodes asked to download together, as a season, that didn't all start, with why.
    ///
    /// - Parameters:
    ///   - reason: Why the first that didn't start couldn't.
    ///   - anyStarted: Whether some of them started, which are on their way.
    static func episodesNotStarted(_ reason: UnstartedEpisodes, anyStarted: Bool) -> UserMessage {
        let title: String
        if anyStarted {
            title = String(
                localized: "Some Episodes Weren't Downloaded", bundle: .module,
                comment: "Title when some of the episodes asked to download together, as a season, didn't start.")
        } else {
            title = String(
                localized: "Can't Download These Episodes", bundle: .module,
                comment: "Title when none of the episodes asked to download together, as a season, could start.")
        }
        switch reason {
        case .refused(.notAllowed):
            return UserMessage(
                title: title,
                message: String(
                    localized:
                        "Some of these episodes have to be converted to play on this device, and your server doesn't let your account have videos converted. Your server's administrator can allow it.",
                    bundle: .module,
                    comment:
                        "Explanation when episodes downloaded together need converting and the server's policy doesn't allow it."
                ),
                systemImage: "arrow.down.circle"
            )
        case .refused(.overQuality):
            return UserMessage(
                title: title,
                message: String(
                    localized:
                        "Some of these episodes are above your download quality, and your server doesn't let your account have them converted to fit. Set Download Quality to Maximum in Settings to download them as they are.",
                    bundle: .module,
                    comment:
                        "Explanation when episodes downloaded together are above the download quality and the server's policy doesn't allow converting them."
                ),
                systemImage: "arrow.down.circle"
            )
        case .refused(.unavailable):
            return UserMessage(
                title: title,
                message: String(
                    localized:
                        "Your server can't make a copy of some of these episodes that plays on this device. You can still stream them.",
                    bundle: .module,
                    comment: "Explanation when the server offers nothing a download can save for some episodes."
                ),
                systemImage: "arrow.down.circle"
            )
        case .notEnoughSpace:
            return UserMessage(
                title: title,
                message: String(
                    localized:
                        "There isn't enough space on this device for all of these episodes. Free up some space and try again.",
                    bundle: .module,
                    comment: "Explanation when episodes downloaded together wouldn't all fit on the device."
                ),
                systemImage: "externaldrive.badge.exclamationmark"
            )
        case .failed(let error):
            let failure = UserMessage(error)
            return UserMessage(
                title: title, message: failure.message, systemImage: failure.systemImage,
                needsSignIn: failure.needsSignIn)
        }
    }

    private static func download(_ error: DownloadError) -> UserMessage {
        switch error {
        case .notAllowed:
            UserMessage(
                title: String(
                    localized: "Downloads Are Off", bundle: .module,
                    comment: "Title when the server doesn't let the user download."),
                message: String(
                    localized:
                        "Your server doesn't allow downloads for your account. Its administrator can turn them on.",
                    bundle: .module,
                    comment: "Explanation when the server doesn't let the user download."
                ),
                systemImage: "arrow.down.circle"
            )
        case .notEnoughSpace:
            UserMessage(
                title: String(
                    localized: "Not Enough Space", bundle: .module,
                    comment: "Title when a download wouldn't fit on the device."),
                message: String(
                    localized:
                        "There isn't enough space on this device for this video. Free up some space and try again.",
                    bundle: .module,
                    comment: "Explanation when a download wouldn't fit on the device."
                ),
                systemImage: "externaldrive.badge.exclamationmark"
            )
        case .storeUnavailable:
            UserMessage(
                title: String(
                    localized: "Can't Save Downloads", bundle: .module,
                    comment: "Title when the list of downloads can't be read or saved."),
                message: String(
                    localized: "Fakeflix couldn't update its downloads on this device. Try again in a moment.",
                    bundle: .module,
                    comment: "Explanation when the list of downloads can't be read or saved."
                )
            )
        }
    }

    private static let unexpected = UserMessage(
        title: String(localized: "Something Went Wrong", bundle: .module, comment: "Title for an unexpected failure."),
        message: String(
            localized: "The server sent an answer Fakeflix didn't expect. Try again in a moment.",
            bundle: .module,
            comment: "Explanation for an unexpected failure."
        )
    )

    /// The message when the server doesn't answer, naming it when `serverName` is given.
    private static func unreachable(serverName: String?) -> UserMessage {
        let title =
            if let serverName {
                String(
                    localized: "Can't Reach \(serverName)", bundle: .module,
                    comment: "Title when a server doesn't answer at any of its addresses. The argument is its name.")
            } else {
                String(
                    localized: "Can't Reach the Server", bundle: .module,
                    comment: "Title when the server doesn't answer.")
            }
        return UserMessage(
            title: title,
            message: String(
                localized: "Check that the server is running and that you're connected to the internet.",
                bundle: .module,
                comment: "Explanation when the server doesn't answer."
            ),
            systemImage: "wifi.exclamationmark"
        )
    }
}
