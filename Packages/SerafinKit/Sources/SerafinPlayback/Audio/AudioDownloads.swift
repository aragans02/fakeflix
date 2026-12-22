import Foundation
import JellyfinAPI
import Observation
import SerafinCore
import os

/// Songs and audiobook parts saved on the device, for listening with no connection.
///
/// Each account keeps its own folder in Application Support, with the files and an index of what each one is (the
/// server's item, so screens can list it with no server). Files come down in a background session, so an album or a
/// long book carries on while the app is closed. Files iOS plays as they are come exactly as stored; anything else
/// the server converts to MP3 first.
@Observable @MainActor public final class AudioDownloads {
    /// One saved item.
    public struct Saved: Codable, Hashable, Sendable {
        /// The server's item, as it was when saved.
        public var item: BaseItemDto
        /// The file's name in the account's folder.
        public let fileName: String
        /// The file's size, once it's here.
        public var bytes: Int64?
        /// When it was asked for.
        public let added: Date
        /// Whether the file has arrived.
        public var isComplete: Bool
    }

    /// A playlist or album downloaded as a whole, kept so it can be shown, in its order, with no connection.
    public struct SavedCollection: Codable, Hashable, Sendable {
        /// The playlist or album, as it was when saved.
        public var item: BaseItemDto
        /// Its songs' IDs, in order.
        public var songIDs: [String]
        /// When it was saved.
        public var added: Date
    }

    /// Everything saved or on its way, by item ID.
    public private(set) var saved: [String: Saved] = [:]
    /// The playlists and albums downloaded as a whole, by their ID.
    public private(set) var collections: [String: SavedCollection] = [:]
    /// How far each download on its way has got, from 0 to 1, by item ID.
    public private(set) var progress: [String: Double] = [:]
    /// The items whose download failed, to offer again.
    public private(set) var failed: Set<String> = []

    /// The key in `UserDefaults` for whether downloads may use mobile data, shared with film and show downloads.
    public static let cellularKey = "downloads.cellular"

    private let directory: URL
    private var client: JellyfinClient
    private let userID: String
    private static let logger = Logger(serafinCategory: "audio-downloads")

    /// Opens an account's saved audio, in `directory`.
    public init(client: JellyfinClient, userID: String, directory: URL) {
        self.client = client
        self.userID = userID
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
        loadCollections()
        AudioDownloadSession.shared.register(self, for: directory)
    }

    /// The folder for an account's saved audio.
    public static func directory(serverID: String, userID: String) -> URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        return support.appending(path: "AudioDownloads/\(serverID)-\(userID)", directoryHint: .isDirectory)
    }

    /// Uses another address of the same server for downloads from now on.
    public func reconnect(client: JellyfinClient) {
        self.client = client
    }

    // MARK: - Asking

    /// The saved file for an item, if it has arrived.
    public func fileURL(for itemID: String) -> URL? {
        guard let entry = saved[itemID], entry.isComplete else { return nil }
        let url = directory.appending(path: entry.fileName)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    /// Whether an item's file is on the device.
    public func isDownloaded(_ itemID: String?) -> Bool {
        itemID.map { saved[$0]?.isComplete == true } ?? false
    }

    /// Whether an item is on its way. One that failed isn't, so it can be asked for again.
    public func isDownloading(_ itemID: String?) -> Bool {
        guard let itemID, let entry = saved[itemID] else { return false }
        return !entry.isComplete && !failed.contains(itemID)
    }

    /// Whether every one of `items` is on the device.
    public func areDownloaded(_ items: [BaseItemDto]) -> Bool {
        !items.isEmpty && items.allSatisfy { isDownloaded($0.id) }
    }

    /// Whether any of `items` is on its way or saved.
    public func hasAny(of items: [BaseItemDto]) -> Bool {
        items.contains { $0.id.map { saved[$0] != nil } ?? false }
    }

    /// The songs on the device, newest first.
    public var songs: [BaseItemDto] {
        saved.values.filter { $0.isComplete && $0.item.type == .audio }.sorted { $0.added > $1.added }.map(\.item)
    }

    /// The audiobooks on the device, put together from their saved parts.
    public var books: [Audiobook] {
        Audiobook.grouping(saved.values.filter { $0.isComplete && $0.item.type == .audioBook }.map(\.item))
    }

    /// The playlists downloaded as a whole that still have songs on the device, newest first, each with the songs that
    /// are here, in order.
    public var savedPlaylists: [(playlist: BaseItemDto, songs: [BaseItemDto])] {
        collections.values
            .filter { $0.item.type == .playlist }
            .sorted { $0.added > $1.added }
            .compactMap { entry in
                let songs = entry.songIDs.compactMap { id in saved[id].flatMap { $0.isComplete ? $0.item : nil } }
                return songs.isEmpty ? nil : (entry.item, songs)
            }
    }

    /// The songs of a playlist or album downloaded as a whole that are on the device, in order, or nil if it wasn't
    /// downloaded as a whole.
    public func savedSongs(of collectionID: String?) -> [BaseItemDto]? {
        guard let collectionID, let entry = collections[collectionID] else { return nil }
        return entry.songIDs.compactMap { id in saved[id].flatMap { $0.isComplete ? $0.item : nil } }
    }

    /// Remembers `collection` as downloaded as a whole, with `songs` in order.
    public func remember(_ collection: BaseItemDto, songs: [BaseItemDto]) {
        guard let id = collection.id else { return }
        collections[id] = SavedCollection(item: collection, songIDs: songs.compactMap(\.id), added: .now)
        saveCollections()
    }

    /// How much room the saved audio takes.
    public var usedBytes: Int64 {
        saved.values.compactMap(\.bytes).reduce(0, +)
    }

    // MARK: - Changing

    /// Starts downloading `items`, leaving any already saved or on their way.
    public func download(_ items: [BaseItemDto]) {
        for item in items {
            guard let id = item.id, saved[id] == nil || failed.contains(id), let (url, fileName) = source(of: item)
            else { continue }
            failed.remove(id)
            saved[id] = Saved(item: item, fileName: fileName, bytes: nil, added: .now, isComplete: false)
            progress[id] = 0
            var request = URLRequest(url: url)
            request.allowsCellularAccess = UserDefaults.standard.bool(forKey: Self.cellularKey)
            AudioDownloadSession.shared.start(request, itemID: id, fileName: fileName, directory: directory)
            if item.type == .audioBook { saveDetails(of: id) }
        }
        save()
    }

    /// Keeps a book part's full details with its download, for its chapters, which lists leave out, so they're there
    /// with no connection.
    private func saveDetails(of id: String) {
        let client = client
        let userID = userID
        Task { [weak self] in
            guard let detailed = try? await client.send(Paths.getItem(itemID: id, userID: userID)).value else { return }
            guard let self, var entry = self.saved[id] else { return }
            entry.item = detailed
            self.saved[id] = entry
            self.save()
        }
    }

    /// A downloaded item's saved details, for when the server can't be asked.
    public func savedItem(_ id: String) -> BaseItemDto? { saved[id]?.item }

    /// Deletes items' files, or stops their downloads.
    public func delete(_ itemIDs: [String]) {
        for id in itemIDs {
            if let entry = saved.removeValue(forKey: id) {
                try? FileManager.default.removeItem(at: directory.appending(path: entry.fileName))
            }
            progress[id] = nil
            failed.remove(id)
            AudioDownloadSession.shared.cancel(itemID: id, directory: directory)
        }
        save()
        // A playlist or album with none of its songs left is forgotten.
        let before = collections.count
        collections = collections.filter { $0.value.songIDs.contains { saved[$0] != nil } }
        if collections.count != before { saveCollections() }
    }

    /// Deletes everything saved for this account.
    public func deleteAll() {
        delete(Array(saved.keys))
    }

    // MARK: - From the session

    func progressed(_ itemID: String, fraction: Double) {
        guard saved[itemID] != nil else { return }
        progress[itemID] = fraction
    }

    func arrived(_ itemID: String, bytes: Int64?) {
        guard var entry = saved[itemID] else { return }
        entry.isComplete = true
        entry.bytes = bytes
        saved[itemID] = entry
        progress[itemID] = nil
        save()
    }

    /// Marks the downloads iOS no longer knows about as failed, so they're offered again rather than waiting for ever:
    /// those that failed, or were dropped, in an earlier run of the app.
    ///
    /// - Parameters:
    ///   - running: The items still being downloaded.
    ///   - candidates: The items to look at, as they were before the running ones were listed.
    func markMissing(running: Set<String>, among candidates: Set<String>) {
        for id in candidates.subtracting(running) where isDownloading(id) { failed(id) }
    }

    func failed(_ itemID: String) {
        guard saved[itemID]?.isComplete == false else { return }
        progress[itemID] = nil
        failed.insert(itemID)
    }

    // MARK: - Files

    /// Where to fetch an item from, and the name its file is saved under.
    private func source(of item: BaseItemDto) -> (URL, String)? {
        guard let id = item.id, ItemID.isPlain(id), let token = client.accessToken else { return nil }
        let base = client.configuration.url
        let container = (item.container?.split(separator: ",").first.map(String.init)
            ?? item.path?.split(separator: ".").last.map(String.init))?.lowercased()
        var components: URLComponents?
        let fileExtension: String
        if AudioEngine.mimeType(of: item) != nil, let container {
            components = URLComponents(url: base.appending(path: "Audio/\(id)/stream"), resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "static", value: "true")]
            // An M4B is an M4A by another name, which iOS opens without being told what it is.
            fileExtension = ["m4b", "mp4", "aac"].contains(container) ? "m4a" : container
        } else {
            components = URLComponents(url: base.appending(path: "Audio/\(id)/stream.mp3"), resolvingAgainstBaseURL: false)
            components?.queryItems = [
                URLQueryItem(name: "AudioCodec", value: "mp3"), URLQueryItem(name: "AudioBitRate", value: "320000"),
            ]
            fileExtension = "mp3"
        }
        components?.queryItems? += [
            URLQueryItem(name: "DeviceId", value: client.configuration.deviceID),
            URLQueryItem(name: "ApiKey", value: token),
        ]
        guard let url = components?.url else { return nil }
        return (url, "\(id).\(fileExtension)")
    }

    private var indexFile: URL { directory.appending(path: "index.json") }

    private func load() {
        guard let data = try? Data(contentsOf: indexFile),
            let entries = try? JSONDecoder().decode([String: Saved].self, from: data)
        else { return }
        saved = entries
        // Files that arrived while the app was closed: the session moved them in, the index didn't hear.
        for (id, entry) in entries where !entry.isComplete {
            let file = directory.appending(path: entry.fileName)
            if let size = (try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false)))?[.size]
                as? Int64
            {
                saved[id]?.isComplete = true
                saved[id]?.bytes = size
            }
        }
        save()
    }

    private var collectionsFile: URL { directory.appending(path: "collections.json") }

    private func loadCollections() {
        guard let data = try? Data(contentsOf: collectionsFile),
            let entries = try? JSONDecoder().decode([String: SavedCollection].self, from: data)
        else { return }
        collections = entries
    }

    private func saveCollections() {
        do {
            let data = try JSONEncoder().encode(collections)
            try data.write(to: collectionsFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.logger.error("Could not save the downloaded playlists: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(saved)
            try data.write(to: indexFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Self.logger.error("Could not save the audio downloads: \(error.localizedDescription, privacy: .private)")
        }
    }
}

/// The background session audio downloads run in, shared by every account. Each task says where its file goes, so a
/// file that finishes while the app is closed still lands in its account's folder.
final class AudioDownloadSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let identifier = "uk.aragan.fakeflix.audio-downloads"
    @MainActor static let shared = AudioDownloadSession()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// The stores to tell, by folder path. Touched on the main actor only.
    @MainActor private var stores: [String: WeakStore] = [:]
    /// Called once the session has delivered what happened while the app was closed.
    @MainActor private var finishedEvents: [CheckedContinuation<Void, Never>] = []

    private struct WeakStore {
        weak var store: AudioDownloads?
    }

    @MainActor func register(_ store: AudioDownloads, for directory: URL) {
        stores[Self.key(directory.path(percentEncoded: false))] = WeakStore(store: store)
        let waiting = Set(store.saved.filter { !$0.value.isComplete }.keys)
        let key = Self.key(directory.path(percentEncoded: false))
        let session = session
        guard !waiting.isEmpty else { return }
        Task { [weak store] in
            let running = await session.allTasks.compactMap(Self.parts(of:)).filter { Self.key($0.folder) == key }
            // What finished while the app was closed is told first.
            try? await Task.sleep(for: .seconds(2))
            store?.markMissing(running: Set(running.map(\.itemID)), among: waiting)
        }
    }

    /// What tells one account's folder from another's: its name. The path before it changes when the app is
    /// installed again, as it is every week with a free Apple ID, while downloads asked for before carry on.
    private static func key(_ folder: String) -> String {
        URL(filePath: folder, directoryHint: .isDirectory).lastPathComponent
    }

    /// Where the folder named in a task is now.
    private static func current(_ folder: String) -> URL {
        let named = URL(filePath: folder, directoryHint: .isDirectory)
        guard !FileManager.default.fileExists(atPath: folder),
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return named }
        return support.appending(path: "AudioDownloads/\(named.lastPathComponent)", directoryHint: .isDirectory)
    }

    @MainActor func start(_ request: URLRequest, itemID: String, fileName: String, directory: URL) {
        let task = session.downloadTask(with: request)
        task.taskDescription = [directory.path(percentEncoded: false), itemID, fileName].joined(separator: "\n")
        task.resume()
    }

    @MainActor func cancel(itemID: String, directory: URL) {
        let key = Self.key(directory.path(percentEncoded: false))
        session.getAllTasks { tasks in
            for task in tasks {
                guard let parts = Self.parts(of: task) else { continue }
                if Self.key(parts.folder) == key, parts.itemID == itemID { task.cancel() }
            }
        }
    }

    /// Waits until the session has delivered the events iOS relaunched the app for.
    @MainActor func eventsDelivered() async {
        _ = session
        await withCheckedContinuation { finishedEvents.append($0) }
    }

    private static func parts(of task: URLSessionTask) -> (folder: String, itemID: String, fileName: String)? {
        let parts = task.taskDescription?.split(separator: "\n").map(String.init) ?? []
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let parts = Self.parts(of: downloadTask), totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in self.stores[Self.key(parts.folder)]?.store?.progressed(parts.itemID, fraction: fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let parts = Self.parts(of: downloadTask) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            Task { @MainActor in self.stores[Self.key(parts.folder)]?.store?.failed(parts.itemID) }
            return
        }
        // The file must move now: iOS deletes it once this returns.
        let folder = Self.current(parts.folder)
        let destination = folder.appending(path: parts.fileName)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            Task { @MainActor in self.stores[Self.key(parts.folder)]?.store?.failed(parts.itemID) }
            return
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: destination.path(percentEncoded: false)))?[.size]
            as? Int64
        Task { @MainActor in self.stores[Self.key(parts.folder)]?.store?.arrived(parts.itemID, bytes: bytes) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error, (error as? URLError)?.code != .cancelled, let parts = Self.parts(of: task) else { return }
        Task { @MainActor in self.stores[Self.key(parts.folder)]?.store?.failed(parts.itemID) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            let waiting = self.finishedEvents
            self.finishedEvents = []
            waiting.forEach { $0.resume() }
        }
    }
}

/// What the app delegate needs when iOS relaunches Fakeflix for its audio downloads.
public enum AudioBackgroundDownloads {
    /// Waits until the audio session named `identifier` has delivered its events. Returns at once for any other.
    @MainActor public static func eventsDelivered(forSession identifier: String) async {
        guard identifier == AudioDownloadSession.identifier else { return }
        await AudioDownloadSession.shared.eventsDelivered()
    }
}
