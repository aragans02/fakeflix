import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import os

/// Makes and keeps the looping videos of moving covers, which the player and the Lock Screen both show.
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
        /// The picture's shape, which says where in it the cover is.
        public let shape: CoverMotion.Shape
    }

    /// The folder in Caches.
    private let folder: URL
    /// How many videos are kept, a few megabytes each. The ones not used for longest go first.
    private let limit: Int
    private let framesPerSecond: Int32
    /// Whether a cover on which nothing stands out is left still.
    private let needsSubject: Bool
    /// The covers found to have nothing standing out, so they aren't looked at again until the app next starts.
    private var stillCovers: Set<String> = []
    private var videoTasks: [String: Task<Loop?, Never>] = [:]
    /// The last video being made. The next waits for it, so there's only ever one.
    private var lastVideo: Task<Loop?, Never>?

    /// Creates a store that keeps up to `limit` videos in `folder`.
    init(
        folder: URL = .cachesDirectory.appending(path: "uk.aragan.fakeflix.covers", directoryHint: .isDirectory),
        limit: Int = 30, framesPerSecond: Int32 = 30, needsSubject: Bool = true
    ) {
        self.folder = folder
        self.limit = limit
        self.framesPerSecond = framesPerSecond
        self.needsSubject = needsSubject
    }

    /// The looping video of `cover`, known by `id`: the one on disk, or else a new one. Nil when nothing on
    /// the cover stands out, when it can't be made, or when it shouldn't be now because the phone is hot or saving power.
    public func loop(of cover: CGImage, id: String, shape: CoverMotion.Shape) async -> Loop? {
        let name = Self.fileName(id, shape)
        if let kept = kept(name, shape) { return kept }
        if stillCovers.contains(name) { return nil }
        if let running = videoTasks[name] { return await running.value }
        let process = ProcessInfo.processInfo
        guard !process.isLowPowerModeEnabled, process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
        else { return nil }
        let previous = lastVideo
        let task = Task { () -> Loop? in
            _ = await previous?.value
            return await make(name, of: cover, shape: shape)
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
        return "\(String(plain))-\(shape.rawValue)-2"
    }

    private func files(_ name: String, _ shape: CoverMotion.Shape) -> Loop {
        Loop(
            id: name, still: folder.appending(path: "\(name).jpg"), video: folder.appending(path: "\(name).mp4"),
            shape: shape)
    }

    private func kept(_ name: String, _ shape: CoverMotion.Shape) -> Loop? {
        let loop = files(name, shape)
        let manager = FileManager.default
        guard manager.fileExists(atPath: loop.video.path), manager.fileExists(atPath: loop.still.path) else {
            return nil
        }
        try? manager.setAttributes([.modificationDate: Date.now], ofItemAtPath: loop.video.path)
        return loop
    }

    private func make(_ name: String, of cover: CGImage, shape: CoverMotion.Shape) async -> Loop? {
        let loop = files(name, shape)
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
            try await Self.render(
                cover, shape: shape, framesPerSecond: framesPerSecond, needsSubject: needsSubject, still: loop.still, video: draft)
            try? manager.removeItem(at: loop.video)
            try manager.moveItem(at: draft, to: loop.video)
            try manager.setAttributes(attributes, ofItemAtPath: loop.video.path)
            try manager.setAttributes(attributes, ofItemAtPath: loop.still.path)
            forgetOldest()
            return loop
        } catch Failure.nothingStandsOut {
            stillCovers.insert(name)
            return nil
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
        case drawing, encoding, nothingStandsOut
    }

    /// Draws one loop into a video file at `video`, and its first frame into a JPEG at `still`.
    @concurrent private static func render(
        _ cover: CGImage, shape: CoverMotion.Shape, framesPerSecond: Int32, needsSubject: Bool, still: URL,
        video: URL
    ) async throws {
        guard let picture = try CoverMotion.Picture(cover: cover, shape: shape) else { throw Failure.drawing }
        guard picture.hasSubject || !needsSubject else { throw Failure.nothingStandsOut }
        let size = shape.size
        let writer = try AVAssetWriter(outputURL: video, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                // Said outright, so the video's colours match the still cover's.
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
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
                let buffer = try draw(pose, of: picture, pool: adaptor.pixelBufferPool)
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
        _ pose: CoverMotion.Pose, of picture: CoverMotion.Picture, pool: CVPixelBufferPool?
    ) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made
        else { throw Failure.drawing }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer), CVPixelBufferGetWidth(buffer) == picture.width,
            CVPixelBufferGetHeight(buffer) == picture.height
        else { throw Failure.drawing }
        picture.draw(pose, into: base, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer))
        return buffer
    }

    private static func saveStill(_ buffer: CVPixelBuffer, to url: URL) throws {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
                height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CoverMotion.colourSpace,
                bitmapInfo: CoverMotion.bitmapInfo),
            let image = context.makeImage(),
            let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.drawing }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { throw Failure.drawing }
    }
}
