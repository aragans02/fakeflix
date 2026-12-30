import AVFoundation
import CoreGraphics
import Foundation
import os

/// Makes and keeps the videos of ``TallCover`` pictures.
///
/// iOS only shows a cover from edge to edge on the Lock Screen when it comes with a video, so each gets a short one in
/// which nothing changes. It's made when the Lock Screen first asks for it and kept in Caches.
public actor TallCovers {
    /// The store the app shares.
    public static let shared = TallCovers()

    /// The folder in Caches.
    private let folder: URL
    /// How many videos are kept. The ones not used for longest go first.
    private let limit: Int
    private var tasks: [String: Task<URL?, Never>] = [:]

    /// Creates a store that keeps up to `limit` videos in `folder`.
    init(
        folder: URL = .cachesDirectory.appending(path: "uk.aragan.fakeflix.tallcovers", directoryHint: .isDirectory),
        limit: Int = 100
    ) {
        self.folder = folder
        self.limit = limit
    }

    /// The tall picture of `cover`, made away from the caller.
    @concurrent static func picture(of cover: CGImage) async -> CGImage? { TallCover.picture(of: cover) }

    /// The still video of `picture`, known by `id`: the one on disk, or else a new one. Nil when it can't be made.
    func video(of picture: CGImage, id: String) async -> URL? {
        let video = folder.appending(path: "\(Self.fileName(id)).mp4")
        let manager = FileManager.default
        if manager.fileExists(atPath: video.path) {
            try? manager.setAttributes([.modificationDate: Date.now], ofItemAtPath: video.path)
            return video
        }
        if let running = tasks[id] { return await running.value }
        let task = Task { await make(video, of: picture) }
        tasks[id] = task
        let made = await task.value
        tasks[id] = nil
        return made
    }

    /// Deletes every video.
    public func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Files

    /// A file name for a picture's ID, which has characters a file name can't.
    static func fileName(_ id: String) -> String {
        String(id.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    private func make(_ video: URL, of picture: CGImage) async -> URL? {
        let manager = FileManager.default
        let draft = video.deletingPathExtension().appendingPathExtension("draft.mp4")
        do {
            // Readable while the phone is locked, which is when the Lock Screen needs it.
            #if os(iOS)
                let attributes: [FileAttributeKey: Any] = [
                    .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
                ]
            #else
                let attributes: [FileAttributeKey: Any] = [:]
            #endif
            // The videos of the moving covers that came before these.
            try? manager.removeItem(
                at: .cachesDirectory.appending(path: "uk.aragan.fakeflix.covers", directoryHint: .isDirectory))
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: attributes)
            try? manager.removeItem(at: draft)
            try await Self.write(picture, to: draft)
            try? manager.removeItem(at: video)
            try manager.moveItem(at: draft, to: video)
            try manager.setAttributes(attributes, ofItemAtPath: video.path)
            forgetOldest()
            return video
        } catch {
            try? manager.removeItem(at: draft)
            Logger.playback.error("Could not make a tall cover's video: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Deletes the videos not used for longest, past the limit.
    private func forgetOldest() {
        let manager = FileManager.default
        let videos =
            (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]))
            ?? []
        guard videos.count > limit else { return }
        let dated = videos.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            return (url, values?.contentModificationDate ?? .distantPast)
        }
        for (url, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(videos.count - limit) {
            try? manager.removeItem(at: url)
        }
    }

    // MARK: - The video

    /// Why a video couldn't be made.
    enum Failure: Error {
        case drawing, encoding
    }

    private static let seconds = 10
    private static let framesPerSecond = 10

    /// Writes a video at `url` that shows `picture` and nothing else.
    @concurrent private static func write(_ picture: CGImage, to url: URL) async throws {
        let (width, height) = (picture.width, picture.height)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                // Said outright, so the video's colours match the cover's.
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                // Room for one sharp first frame. The rest repeat it, so the file stays small. With a single key frame,
                // its sharpness changes, by very little, only where the video starts again.
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 12_000_000,
                    AVVideoMaxKeyFrameIntervalKey: seconds * framesPerSecond,
                ],
            ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
            ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.encoding }
        writer.startSession(atSourceTime: .zero)
        let frame = try frame(of: picture, pool: adaptor.pixelBufferPool)
        for number in 0..<(seconds * framesPerSecond) {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure.encoding }
                try await Task.sleep(for: .milliseconds(4))
            }
            let time = CMTime(value: CMTimeValue(number), timescale: CMTimeScale(framesPerSecond))
            guard adaptor.append(frame, withPresentationTime: time) else { throw writer.error ?? Failure.encoding }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.encoding }
    }

    private static func frame(of picture: CGImage, pool: CVPixelBufferPool?) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made
        else { throw Failure.drawing }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: picture.width, height: picture.height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: TallCover.colourSpace,
                bitmapInfo: TallCover.bitmapInfo)
        else { throw Failure.drawing }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        return buffer
    }
}
