#if targetEnvironment(macCatalyst)
    import Darwin
    import Foundation
    import SerafinPlayback

    /// TEMPORARY: writes what kind of memory the app uses, for finding what grows.
    @MainActor enum MacMemoryLog {
        static var page = ""
        static var trailer = ""
        private static var task: Task<Void, Never>?

        static func start() {
            guard task == nil,
                let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            else { return }
            let file = folder.appending(path: "fakeflix-memory.log")
            FileManager.default.createFile(atPath: file.path, contents: nil)
            task = Task {
                while !Task.isCancelled {
                    if let handle = try? FileHandle(forWritingTo: file) {
                        _ = try? handle.seekToEnd()
                        try? handle.write(contentsOf: Data((line() + "\n").utf8))
                        try? handle.close()
                    }
                    try? await Task.sleep(for: .seconds(4))
                }
            }
        }

        private static func line() -> String {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            var zones = malloc_statistics_t()
            malloc_zone_statistics(nil, &zones)
            func mb(_ bytes: Int64) -> String { String(bytes / 1_048_576) }
            let time = Date.now.formatted(date: .omitted, time: .standard)
            return "\(time) footprint \(mb(Int64(info.phys_footprint))) internal \(mb(Int64(info.internal)))"
                + " compressed \(mb(Int64(info.compressed))) heap \(mb(Int64(zones.size_in_use)))"
                + " heapHeld \(mb(Int64(zones.size_allocated))) graphics \(mb(info.ledger_tag_graphics_footprint))"
                + " media \(mb(info.ledger_tag_media_footprint)) iosurfaceEtc \(mb(Int64(info.device)))"
                + " mpv \(MPVCount.live) made \(MPVCount.made) page \(page) trailer \(trailer)"
        }
    }
#endif
