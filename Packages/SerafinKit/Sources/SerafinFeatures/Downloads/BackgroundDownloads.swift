import SerafinCore
import SerafinPlayback

/// What the app delegate needs when iOS relaunches Fakeflix for its downloads.
public enum BackgroundDownloads {
    /// Waits until the downloads' background session named `identifier` has delivered its events, so finished files
    /// are saved before iOS suspends the app again. Returns at once for any other session.
    public static func eventsDelivered(forSession identifier: String) async {
        guard identifier == DownloadTransfers.backgroundIdentifier else {
            // Songs and books have a session of their own.
            await AudioBackgroundDownloads.eventsDelivered(forSession: identifier)
            return
        }
        await DownloadTransfers.backgroundEventsDelivered()
    }
}
