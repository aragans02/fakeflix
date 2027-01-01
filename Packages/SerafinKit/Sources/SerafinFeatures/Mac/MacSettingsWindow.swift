#if targetEnvironment(macCatalyst)
    import SerafinCore
    import SerafinDesign
    import SwiftUI
    import UIKit

    /// Whether the app is light or dark, or follows the Mac.
    enum MacAppearance: String, CaseIterable, Identifiable {
        case system, light, dark

        static let key = "macAppearance"

        var id: Self { self }

        var scheme: ColorScheme? {
            switch self {
            case .system: nil
            case .light: .light
            case .dark: .dark
            }
        }

        /// Gives windows' title bars this appearance too. AppKit draws those, out of SwiftUI's reach, and would leave
        /// a title white on a light window when the Mac itself is dark.
        ///
        /// Only the bars are touched: with the whole app or window set, UIKit stops following the Mac afterwards.
        @MainActor func applyToTitleBars() {
            guard let applications = NSClassFromString("NSApplication") as? NSObject.Type,
                let app = applications.value(forKey: "sharedApplication") as? NSObject,
                let windows = app.value(forKey: "windows") as? [NSObject]
            else { return }
            let name: String? =
                switch self {
                case .system: nil
                case .light: "NSAppearanceNameAqua"
                case .dark: "NSAppearanceNameDarkAqua"
                }
            var look: Any?
            let named = NSSelectorFromString("appearanceNamed:")
            if let name, let appearances = NSClassFromString("NSAppearance") as? NSObject.Type,
                appearances.responds(to: named)
            {
                look = appearances.perform(named, with: name)?.takeUnretainedValue()
            }
            let button = NSSelectorFromString("standardWindowButton:")
            for window in windows where window.responds(to: button) {
                // The close button is number 0, which is what nil passes. Its superview is the bar.
                let close = window.perform(button, with: nil)?.takeUnretainedValue() as? NSObject
                (close?.value(forKey: "superview") as? NSObject)?.setValue(look, forKey: "appearance")
            }
        }

        var title: String {
            switch self {
            case .system: String(localized: "Automatic", bundle: .module, comment: "Appearance that follows the Mac's.")
            case .light: String(localized: "Light", bundle: .module, comment: "Appearance.")
            case .dark: String(localized: "Dark", bundle: .module, comment: "Appearance.")
            }
        }
    }

    /// Gives a window the appearance chosen in Settings.
    struct MacAppearanceStyle: ViewModifier {
        @AppStorage(MacAppearance.key) private var appearance = MacAppearance.system

        func body(content: Content) -> some View {
            content
                .preferredColorScheme(appearance.scheme)
                .task(id: appearance) {
                    appearance.applyToTitleBars()
                    // A window that's just opening gets its bar a moment later.
                    try? await Task.sleep(for: .milliseconds(400))
                    if !Task.isCancelled { appearance.applyToTitleBars() }
                }
        }
    }

    /// Settings in a window of its own, as a Mac app has them: its pages down the side, and one page beside them.
    public struct MacSettingsWindow: View {
        /// The window's name for `openWindow`.
        public static let id = "settings"
        /// The only value it's opened for, so asking again brings the same window forward.
        public static let only = "settings"

        @State private var pane: MacSettingsPane? = .general
        @State private var path: [Route] = []
        @Environment(AppSession.self) private var session
        @Environment(AppLock.self) private var lock: AppLock?
        @AppStorage(Accent.storageKey) private var accent = Accent.standard

        /// Creates the window's content. It expects the app's ``AppSession`` in the environment.
        public init() {}

        public var body: some View {
            NavigationSplitView {
                List(MacSettingsPane.allCases, selection: $pane) { pane in
                    Label(pane.title, systemImage: pane.symbol).tag(pane)
                }
                .listStyle(.sidebar)
                .navigationSplitViewColumnWidth(210)
                .navigationTitle(
                    String(localized: "Settings", bundle: .module, comment: "Title of the settings screen."))
            } detail: {
                TabStack(path: $path) {
                    MacSettingsPage(pane: pane ?? .general)
                }
                .id(pane)
                .environment(\.barStaysInWindow, false)
            }
            .navigationSplitViewStyle(.balanced)
            .onChange(of: pane) { path = [] }
            .tint(accent.color)
            .environment(\.accent, accent.color)
            .environment(\.audioLibrary, session.library)
            .environment(\.artwork, session.artwork)
            .environment(session.audio)
            .environment(session.audioDownloads)
            .environment(session.downloads)
            .modifier(MacAppearanceStyle())
            .background { MacSettingsWindowSetup() }
            .appLock(lock)
            .task { await session.refreshServerNames() }
        }
    }

    /// The pages of Settings on the Mac.
    enum MacSettingsPane: String, CaseIterable, Identifiable, Hashable {
        case general, accounts, video, music, books, downloads, data, privacy, about

        var id: Self { self }

        var title: String {
            switch self {
            case .general: String(localized: "General", bundle: .module, comment: "Settings page.")
            case .accounts: String(localized: "Accounts", bundle: .module, comment: "Settings page.")
            case .video: SettingsPage.video.title
            case .music: SettingsPage.music.title
            case .books: SettingsPage.books.title
            case .downloads: SettingsPage.downloads.title
            case .data: SettingsPage.data.title
            case .privacy: String(localized: "Privacy", bundle: .module, comment: "Settings section header.")
            case .about: String(localized: "About", bundle: .module, comment: "Settings section header.")
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .accounts: "person.crop.circle"
            case .video: SettingsPage.video.systemImage
            case .music: SettingsPage.music.systemImage
            case .books: SettingsPage.books.systemImage
            case .downloads: SettingsPage.downloads.systemImage
            case .data: SettingsPage.data.systemImage
            case .privacy: "lock"
            case .about: "info.circle"
            }
        }
    }

    /// General: how the app looks, and what Home does by itself.
    struct MacGeneralSettings: View {
        @AppStorage(MacAppearance.key) private var appearance = MacAppearance.system
        @AppStorage(Accent.storageKey) private var accent = Accent.standard
        @AppStorage(OpeningIntro.key) private var playsIntro = true
        @AppStorage(MacMediaStyle.key) private var mediaStyle = MacMediaStyle.logo
        @AppStorage(MacTrailer.playsKey) private var playsTrailers = true
        @AppStorage(MacTrailer.mutedKey) private var isMuted = true
        @AppStorage(MacCardControls.previewsKey) private var playsPreviews = true

        var body: some View {
            Section {
                Picker(selection: $appearance) {
                    ForEach(MacAppearance.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Appearance", bundle: .module, comment: "Settings row: light or dark.")
                }
                .pickerStyle(.segmented)
                Toggle(
                    String(
                        localized: "Opening Animation", bundle: .module,
                        comment: "Settings toggle: the animated F and its sound when Fakeflix opens."),
                    isOn: $playsIntro)
            }
            Section {
                AccentPicker(selection: $accent)
                ThemeToggles()
            } header: {
                Text(AccentColourView.title)
            }
            Section {
                MacMediaStylePicker(selection: $mediaStyle)
            } header: {
                Text("My Media", bundle: .module, comment: "Home row of the server's libraries.")
            } footer: {
                Text(
                    "Both colours end in your theme colour. Pictures shows something from each library, and changes daily.",
                    bundle: .module, comment: "Settings footer under the looks for Home's row of libraries.")
            }
            Section {
                Toggle(
                    String(localized: "Play Trailers on Home", bundle: .module, comment: "Settings switch."),
                    isOn: $playsTrailers)
                Toggle(
                    String(localized: "Start Trailers Without Sound", bundle: .module, comment: "Settings switch."),
                    isOn: $isMuted
                )
                .disabled(!playsTrailers)
                Toggle(
                    String(
                        localized: "Preview Films and Shows Under the Pointer", bundle: .module,
                        comment: "Settings switch: a card plays a few silent moments when the pointer rests on it."),
                    isOn: $playsPreviews)
            } header: {
                Text("Home", bundle: .module, comment: "Title of the home tab.")
            } footer: {
                Text(
                    "Trailers come from YouTube, which can see that this Mac asked for them.", bundle: .module,
                    comment: "Settings footer under the switches for trailers.")
            }
        }
    }

    /// A Settings window's size, and its title bar without a line under it.
    private struct MacSettingsWindowSetup: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView { Probe() }

        func updateUIView(_ view: UIView, context: Context) {}

        private final class Probe: UIView {
            override func didMoveToWindow() {
                super.didMoveToWindow()
                isUserInteractionEnabled = false
                guard let scene = window?.windowScene else { return }
                scene.title = String(
                    localized: "Settings", bundle: .module, comment: "Title of the settings screen.")
                scene.sizeRestrictions?.minimumSize = CGSize(width: 760, height: 520)
                scene.sizeRestrictions?.maximumSize = CGSize(width: 1000, height: 900)
            }
        }
    }
#endif
