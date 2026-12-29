import AppIntents
import Foundation
import JellyfinAPI
import SerafinCore
import SerafinPlayback

#if os(iOS)

    /// Turns one of the app's switches on or off.
    public struct ChangeSettingIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Change a Setting", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Turns one of Fakeflix's settings on or off, such as Smart Downloads, Skip Intros or the DJ's voice.",
                comment: "Description of the Change a Setting shortcut."),
            categoryName: LocalizedStringResource(
                "Settings", comment: "Group of actions in the Shortcuts app."))
        /// It changes things, or shows them, that a locked iPhone shouldn't.
        public static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

        /// Which setting to change.
        @Parameter(
            title: LocalizedStringResource(
                "Setting", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Which setting to change.", comment: "Explains a shortcut's option."))
        public var setting: SettingChoice

        /// Whether it's on, off, or the other way from now.
        @Parameter(
            title: LocalizedStringResource(
                "State", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether it's on, off, or the other way from now.", comment: "Explains a shortcut's option."),
            default: .toggle)
        public var state: SwitchChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Turn \(\.$setting) \(\.$state)")
        }

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            if let key = setting.key {
                let defaults = UserDefaults.standard
                let current = defaults.object(forKey: key) as? Bool ?? setting.isOnByDefault
                defaults.set(state.value(from: current), forKey: key)
            } else {
                Equaliser.shared.isOn = state.value(from: Equaliser.shared.isOn)
            }
            return .result()
        }
    }

    /// Caps how much data video streams use.
    public struct SetStreamingQualityIntent: AppIntent {
        public static let title = LocalizedStringResource(
            "Set Streaming Quality", comment: "Title of a shortcut.")
        public static let description = IntentDescription(
            LocalizedStringResource(
                "Sets the most data Fakeflix's video streams use, on Wi-Fi or on mobile data. It applies from the next video.",
                comment: "Description of the Set Streaming Quality shortcut."),
            categoryName: LocalizedStringResource(
                "Settings", comment: "Group of actions in the Shortcuts app."))
        /// It changes things, or shows them, that a locked iPhone shouldn't.
        public static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

        /// The most data a stream uses.
        @Parameter(
            title: LocalizedStringResource(
                "Quality", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "The most data a stream uses.", comment: "Explains a shortcut's option."),
            default: .maximum)
        public var quality: StreamingQualityChoice

        /// Whether this is for Wi-Fi or mobile data.
        @Parameter(
            title: LocalizedStringResource(
                "Network", comment: "Name of a shortcut's option."),
            description: LocalizedStringResource(
                "Whether this is for Wi-Fi or mobile data.", comment: "Explains a shortcut's option."),
            default: .cellular)
        public var network: NetworkChoice

        public static var parameterSummary: some ParameterSummary {
            Summary("Set streaming quality to \(\.$quality) on \(\.$network)")
        }

        @Dependency private var session: AppSession

        /// Creates the intent.
        public init() {}

        @MainActor public func perform() async throws -> some IntentResult {
            await session.load()
            guard let server = session.account?.server else { throw IntentError.signedOut }
            let key = PlaybackQuality.key(onCellular: network == .cellular, server: server.id)
            UserDefaults.standard.set(quality.quality.rawValue, forKey: key)
            return .result()
        }
    }

#endif
