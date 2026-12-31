#if targetEnvironment(macCatalyst)
    import Foundation
    import Libmpv
    import UIKit

    /// What mpv tells the player, in the order it happened.
    enum MPVEvent: Sendable {
        case position(Double)
        case duration(Double)
        case bufferedTo(Double)
        case paused(Bool)
        case waiting(Bool)
        /// The first picture of a file is ready, or the one a seek landed on.
        case restarted
        case ended
        case failed
    }

    /// One mpv player drawing into a Metal layer.
    ///
    /// mpv is thread-safe. Its events are read on a queue of their own and arrive in ``events``. The layer and the
    /// handle live until ``shutDown()``, which must run before the last reference goes.
    final class MPVCore: @unchecked Sendable {
        let layer: MPVLayer
        let events: AsyncStream<MPVEvent>

        private let continuation: AsyncStream<MPVEvent>.Continuation
        private let queue = DispatchQueue(label: "uk.aragan.fakeflix.mpv", qos: .userInitiated)
        private let lock = NSLock()
        private var handle: OpaquePointer?

        /// Starts mpv, or returns nil when it can't start.
        ///
        /// - Parameter isPreview: Whether it only shows a few moments without sound, and so reads little ahead.
        @MainActor init?(authorization: String?, isPreview: Bool = false) {
            guard let handle = mpv_create() else { return nil }
            let layer = MPVLayer()
            self.layer = layer
            self.handle = handle
            (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)

            var window = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
            mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &window)
            let options = [
                "vo": "gpu-next", "gpu-api": "vulkan", "gpu-context": "moltenvk", "hwdec": "videotoolbox",
                // The app draws its own controls, and nothing in the user's own mpv settings applies here.
                "config": "no", "osc": "no", "osd-level": "0", "input-default-bindings": "no", "terminal": "no",
                "ytdl": "no", "load-scripts": "no", "keep-open": "yes", "video-rotate": "no", "pause": "yes",
                "cache": "yes",
                // Enough for a slow moment on the way from the server, without holding much of the film in memory.
                "demuxer-max-bytes": "64MiB", "demuxer-max-back-bytes": "16MiB",
                "network-timeout": "20", "sub-auto": "no",
                // mpv accepts any certificate unless told otherwise.
                "tls-verify": "yes", "tls-ca-file": "/etc/ssl/cert.pem",
            ]
            for (name, value) in options {
                mpv_set_option_string(handle, name, value)
            }
            if isPreview {
                let preview = [
                    "aid": "no", "sid": "no", "panscan": "1", "hr-seek": "no", "demuxer-max-bytes": "24MiB",
                    "demuxer-max-back-bytes": "1MiB", "demuxer-readahead-secs": "6", "pause": "no",
                ]
                for (name, value) in preview {
                    mpv_set_option_string(handle, name, value)
                }
            }
            // The sign-in travels in a header rather than in the address, so it can't end up in a log.
            if let authorization {
                Self.appendHeader("Authorization: \(authorization)", to: handle)
            }
            mpv_request_log_messages(handle, "v")  // TEMPORARY
            guard mpv_initialize(handle) >= 0 else {
                mpv_terminate_destroy(handle)
                self.handle = nil
                continuation.finish()
                return nil
            }
            for name in ["time-pos", "duration", "demuxer-cache-time"] {
                mpv_observe_property(handle, 0, name, MPV_FORMAT_DOUBLE)
            }
            for name in ["pause", "paused-for-cache", "eof-reached"] {
                mpv_observe_property(handle, 0, name, MPV_FORMAT_FLAG)
            }
            mpv_set_wakeup_callback(handle, Self.wakeUp, Unmanaged.passUnretained(self).toOpaque())
        }

        /// Adds one header to every request. The value holds commas, so it goes in as one list item.
        private static func appendHeader(_ header: String, to handle: OpaquePointer) {
            header.withCString { text in
                var item = mpv_node()
                item.format = MPV_FORMAT_STRING
                item.u.string = UnsafeMutablePointer(mutating: text)
                withUnsafeMutablePointer(to: &item) { items in
                    var list = mpv_node_list(num: 1, values: items, keys: nil)
                    withUnsafeMutablePointer(to: &list) { lists in
                        var node = mpv_node()
                        node.format = MPV_FORMAT_NODE_ARRAY
                        node.u.list = lists
                        _ = mpv_set_option(handle, "http-header-fields", MPV_FORMAT_NODE, &node)
                    }
                }
            }
        }

        /// Loads `url`, paused, from `start` seconds in.
        func load(_ url: URL, start: Double) {
            set("start", start > 0 ? String(format: "%.3f", start) : "none")
            command(["loadfile", url.absoluteString, "replace"])
        }

        func seek(to seconds: Double) {
            command(["seek", String(format: "%.3f", seconds), "absolute+exact"])
        }

        func set(_ name: String, _ value: String) {
            withHandle { _ = mpv_set_property_string($0, name, value) }
        }

        func command(_ arguments: [String]) {
            withHandle { Self.run(arguments, on: $0) }
        }

        /// Stops mpv and waits for it to let go of the layer.
        func shutDown() {
            lock.lock()
            let ending = handle
            handle = nil
            lock.unlock()
            guard let ending else { return }
            mpv_set_wakeup_callback(ending, nil, nil)
            // Events already being read finish first. mpv may need the main thread to let go of the layer, so the
            // rest happens off it, holding on to the layer.
            queue.async { [self] in
                mpv_terminate_destroy(ending)
                continuation.finish()
                _ = layer
                // What mpv let go of goes back to the Mac now, rather than staying with the app.
                malloc_zone_pressure_relief(nil, 0)
            }
        }

        private func withHandle(_ body: (OpaquePointer) -> Void) {
            lock.lock()
            defer { lock.unlock() }
            if let handle { body(handle) }
        }

        private static func run(_ arguments: [String], on handle: OpaquePointer) {
            var pointers: [UnsafePointer<CChar>?] = arguments.map { UnsafePointer(strdup($0)) }
            pointers.append(nil)
            defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
            _ = mpv_command_async(handle, 0, &pointers)
        }

        /// mpv has events to read. It calls this from threads of its own, so this can't belong to the main actor, as
        /// a closure written in the initializer would.
        private nonisolated static let wakeUp: @convention(c) @Sendable (UnsafeMutableRawPointer?) -> Void = {
            context in
            guard let context else { return }
            Unmanaged<MPVCore>.fromOpaque(context).takeUnretainedValue().wake()
        }

        private func wake() {
            queue.async { [weak self] in self?.readEvents() }
        }

        private func readEvents() {
            while true {
                lock.lock()
                guard let handle, let event = mpv_wait_event(handle, 0)?.pointee else {
                    lock.unlock()
                    return
                }
                let found = Self.event(from: event)
                Self.note(event)
                lock.unlock()
                if event.event_id == MPV_EVENT_NONE { return }
                if let found { continuation.yield(found) }
            }
        }

        /// TEMPORARY: keeps what mpv says of decoding and drawing.
        private static func note(_ event: mpv_event) {
            guard event.event_id == MPV_EVENT_LOG_MESSAGE,
                let message = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee
            else { return }
            let from = String(cString: message.prefix)
            guard from.hasPrefix("vd") || from.hasPrefix("vo") || from.contains("hwdec") || from == "vf",
                let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            else { return }
            let file = folder.appending(path: "fakeflix-video.log")
            let line = Data("\(from): \(String(cString: message.text))".utf8)
            if let handle = try? FileHandle(forWritingTo: file) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: line)
                try? handle.close()
            } else {
                try? line.write(to: file)
            }
        }

        private static func event(from event: mpv_event) -> MPVEvent? {
            switch event.event_id {
            case MPV_EVENT_PLAYBACK_RESTART:
                return .restarted
            case MPV_EVENT_END_FILE:
                let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee
                return end?.reason == MPV_END_FILE_REASON_ERROR ? .failed : nil
            case MPV_EVENT_PROPERTY_CHANGE:
                guard let property = event.data?.assumingMemoryBound(to: mpv_event_property.self).pointee,
                    let data = property.data
                else { return nil }
                switch String(cString: property.name) {
                case "time-pos": return .position(data.assumingMemoryBound(to: Double.self).pointee)
                case "duration": return .duration(data.assumingMemoryBound(to: Double.self).pointee)
                case "demuxer-cache-time": return .bufferedTo(data.assumingMemoryBound(to: Double.self).pointee)
                case "pause": return .paused(data.assumingMemoryBound(to: Int32.self).pointee != 0)
                case "paused-for-cache": return .waiting(data.assumingMemoryBound(to: Int32.self).pointee != 0)
                case "eof-reached": return data.assumingMemoryBound(to: Int32.self).pointee != 0 ? .ended : nil
                default: return nil
                }
            default:
                return nil
            }
        }
    }

    /// The layer mpv draws into.
    final class MPVLayer: CAMetalLayer {
        /// MoltenVK sets a 1 by 1 drawable to finish a frame early, which would flicker and can stick.
        override var drawableSize: CGSize {
            get { super.drawableSize }
            set {
                if newValue.width > 1, newValue.height > 1 { super.drawableSize = newValue }
            }
        }
    }
#endif
