import BackgroundTasks
import SerafinFeatures
import SwiftUI
import UIKit

@main
struct SerafinApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session: AppSession
    @State private var lock: AppLock
    @State private var requests: AppRequests
    @Environment(\.scenePhase) private var phase

    init() {
        LaunchSignpost.begin()
        #if targetEnvironment(macCatalyst)
            // Mac Catalyst calls itself an iPad.
            let deviceName = "Mac"
        #else
            let deviceName = UIDevice.current.model
        #endif
        let session = AppSession.live(deviceName: deviceName)
        let lock = AppLock()
        let requests = AppRequests()
        _session = State(initialValue: session)
        _lock = State(initialValue: lock)
        _requests = State(initialValue: requests)
        // Before anything else, since Siri may start the app just to run an intent.
        SerafinIntents.register(session: session, lock: lock, requests: requests)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(lock)
                .environment(requests)
                .task { await session.load() }
        }
        #if targetEnvironment(macCatalyst)
            .commands { MacCommands(session: session) }
        #endif
        .onChange(of: phase) { _, phase in
            lock.appMoved(to: phase)
            if phase == .background {
                Self.scheduleRefresh()
                // Siri offers Continue Watching and Next Up for "Play … in Fakeflix", and watching changes them.
                SerafinShortcuts.updateAppShortcutParameters()
            }
        }
        // Now and then while Fakeflix is closed, the system lets it load each tab's first screen, so it opens with
        // today's lists even away from home.
        .backgroundTask(.appRefresh(AppSession.backgroundRefreshIdentifier)) { [session] in
            await Self.scheduleRefresh()
            await session.backgroundRefresh()
        }
        // Another account has another library, and the lock takes the titles away.
        .onChange(of: session.account) { SerafinShortcuts.updateAppShortcutParameters() }
        .onChange(of: lock.isEnabled) { SerafinShortcuts.updateAppShortcutParameters() }
        #if targetEnvironment(macCatalyst)
            WindowGroup(id: MacSettingsWindow.id, for: String.self) { _ in
                MacSettingsWindow()
                    .environment(session)
                    .environment(lock)
            }
            .defaultSize(width: 860, height: 640)
        #endif
    }

    /// Asks the system for a background refresh in a few hours' time.
    @MainActor private static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: AppSession.backgroundRefreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 3 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}
