import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

/// Makes and keeps the moving covers: the layers the player draws, and the looping videos the Lock Screen shows.
///
/// A video is made once for each cover and kept in Caches, so an album heard again costs nothing. Only the processor
/// draws the frames, since iOS stops an app in the background, as when the phone is locked, from using the GPU.
public actor CoverLoops {
    /// The store the app shares.
    public static let shared = CoverLoops()

    /// A looping video and its first frame, both on disk.
    public struct Loop: Sendable, Equatable {
        /// What tells this loop from others.
        public let id: String
        /// The first frame, for while the video loads.
        public let still: URL
        /// The video.
        public let video: URL
    }

    /// The folder in Caches.
    private let folder: URL
    /// How many videos are kept, a few megabytes each. The ones not used for longest go first.
    private let limit: Int
    /// The layers of the last few covers: this song's and the next one's.
    private var layers: [(id: String, layers: CoverMotion.Layers)] = []
    private var layerTasks: [String: Task<CoverMotion.Layers?, Never>] = [:]
    private var videoTasks: [String: Task<Loop?, Never>] = [:]
    /// The last video being made. The next waits for it, so there's only ever one.
    private var lastVideo: Task<Loop?, Never>?

    /// Creates a store that keeps up to `limit` videos in `folder`.
    init(
        folder: URL = .cachesDirectory.appending(path: "uk.aragan.fakeflix.covers", directoryHint: .isDirectory),
        limit: Int = 30
    ) {
        self.folder = folder
        self.limit = limit
    }

    /// The layers of `cover`, known by `id`, for drawing it as it moves.
    public func layers(of cover: CGImage, id: String) async -> CoverMotion.Layers? {
        if let known = layers.first(where: { $0.id == id }) { return known.layers }
        if let running = layerTasks[id] { return await running.value }
        let task = Task.detached(priority: .utility) { CoverMotion.layers(of: cover) }
        layerTasks[id] = task
        let made = await task.value
        layerTasks[id] = nil
        if let made {
            layers.append((id, made))
            if layers.count > 3 { layers.removeFirst() }
        }
        return made
    }

    /// The looping video of `cover`, known by `id`: the one on disk, or else a new one. Nil when it can't be made, or
    /// shouldn't be now because the phone is hot or saving power.
    public func loop(of cover: CGImage, id: String, shape: CoverMotion.Shape) async -> Loop? {
        let name = Self.fileName(id, shape)
        if let kept = kept(name) { return kept }
        if let running = videoTasks[name] { return await running.value }
        let process = ProcessInfo.processInfo
        guard !process.isLowPowerModeEnabled, process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
        else { return nil }
        let previous = lastVideo
        let task = Task { () -> Loop? in
            _ = await previous?.value
            guard let layers = await layers(of: cover, id: id) else { return nil }
            return await make(name, of: layers, shape: shape)
        }
        videoTasks[name] = task
        lastVideo = task
        let loop = await task.value
        videoTasks[name] = nil
        return loop
    }

    /// Deletes every video.
    public func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Files

    /// A file name for a picture's ID, which has characters a file name can't.
    static func fileName(_ id: String, _ shape: CoverMotion.Shape) -> String {
        let plain = id.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        return "\(String(plain))-\(shape.rawValue)-1"
    }

    private func files(_ name: String) -> Loop {
        Loop(
            id: name, still: folder.appending(path: "\(name).jpg"), video: folder.appending(path: "\(name).mp4"))
    }

    private func kept(_ name: String) -> Loop? {
        let loop = files(name)
        let manager = FileManager.default
        guard manager.fileExists(atPath: loop.video.path), manager.fileExists(atPath: loop.still.path) else {
            return nil
        }
        try? manager.setAttributes([.modificationDate: Date.now], ofItemAtPath: loop.video.path)
        return loop
    }

    private func make(_ name: String, of layers: CoverMotion.Layers, shape: CoverMotion.Shape) async -> Loop? {
        let loop = files(name)
        let manager = FileManager.default
        let draft = folder.appending(path: "\(name)-draft.mp4")
        do {
            // Readable while the phone is locked, which is when the Lock Screen needs them.
            #if os(iOS)
                let attributes: [FileAttributeKey: Any] = [
                    .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
                ]
            #else
                let attributes: [FileAttributeKey: Any] = [:]
            #endif
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
            try? manager.removeItem(at: draft)
            try await Self.render(layers, shape: shape, still: loop.still, video: draft)
            try? manager.removeItem(at: loop.video)
            try manager.moveItem(at: draft, to: loop.video)
            try manager.setAttributes(attributes, ofItemAtPath: loop.video.path)
            try manager.setAttributes(attributes, ofItemAtPath: loop.still.path)
            forgetOldest()
            return loop
        } catch {
            try? manager.removeItem(at: draft)
            Logger.playback.error("Could not make a moving cover: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Deletes the videos not used for longest, past the limit.
    private func forgetOldest() {
        let manager = FileManager.default
        let found = try? manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        let videos = (found ?? []).filter { $0.pathExtension == "mp4" }
        guard videos.count > limit else { return }
        let dated = videos.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
        for (url, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(videos.count - limit) {
            try? manager.removeItem(at: url)
            try? manager.removeItem(at: url.deletingPathExtension().appendingPathExtension("jpg"))
        }
    }

    // MARK: - Drawing

    /// Why a video couldn't be made.
    enum Failure: Error {
        case drawing, encoding
    }

    private static let framesPerSecond: Int32 = 30

    /// Draws one loop into a video file at `video`, and its first frame into a JPEG at `still`.
    @concurrent private static func render(
        _ layers: CoverMotion.Layers, shape: CoverMotion.Shape, still: URL, video: URL
    ) async throws {
        guard let canvas = CoverMotion.canvas(layers, shape: shape) else { throw Failure.drawing }
        let size = shape.size
        let writer = try AVAssetWriter(outputURL: video, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 3_000_000],
            ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
            ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.encoding }
        writer.startSession(atSourceTime: .zero)
        let count = Int(CoverMotion.period * Double(framesPerSecond))
        for frame in 0..<count {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure.encoding }
                try await Task.sleep(for: .milliseconds(4))
            }
            let pose = CoverMotion.Pose(at: Double(frame) / Double(framesPerSecond))
            let isWritten = try autoreleasepool {
                let buffer = try draw(pose, canvas: canvas, layers: layers, shape: shape, pool: adaptor.pixelBufferPool)
                if frame == 0 { try saveStill(buffer, to: still) }
                return adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: framesPerSecond))
            }
            guard isWritten else { throw writer.error ?? Failure.encoding }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.encoding }
    }

    private static func draw(
        _ pose: CoverMotion.Pose, canvas: CGImage, layers: CoverMotion.Layers, shape: CoverMotion.Shape,
        pool: CVPixelBufferPool?
    ) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made
        else { throw Failure.drawing }
        try withContext(on: buffer) {
            CoverMotion.draw(pose, canvas: canvas, layers: layers, shape: shape, in: $0)
        }
        return buffer
    }

    private static func withContext(on buffer: CVPixelBuffer, _ body: (CGContext) throws -> Void) throws {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
                height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CoverMotion.colourSpace,
                bitmapInfo: CoverMotion.bitmapInfo)
        else { throw Failure.drawing }
        context.interpolationQuality = .low
        try body(context)
    }

    private static func saveStill(_ buffer: CVPixelBuffer, to url: URL) throws {
        try withContext(on: buffer) { context in
            guard let image = context.makeImage(),
                let file = CGImageDestinationCreateWithURL(
                    url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw Failure.drawing }
            CGImageDestinationAddImage(
                file, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { throw Failure.drawing }
        }
    }
}
