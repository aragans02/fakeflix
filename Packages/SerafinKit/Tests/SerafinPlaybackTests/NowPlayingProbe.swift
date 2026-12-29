#if canImport(UIKit)
    import AVFoundation
    import MediaPlayer
    import Testing

    @Suite(.serialized) @MainActor struct NowPlayingProbe {
        private func tone(_ name: String, seconds: Int) throws -> URL {
            let url = FileManager.default.temporaryDirectory.appending(path: "\(name).wav")
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
            buffer.frameLength = 44_100
            for c in 0..<2 { for i in 0..<44_100 { buffer.floatChannelData![c][i] = sin(Float(i) * 0.05) * 0.2 } }
            for _ in 0..<seconds { try file.write(from: buffer) }
            return url
        }

        private func item(_ url: URL, _ title: String, length: Double) -> AVPlayerItem {
            let item = AVPlayerItem(url: url)
            item.nowPlayingInfo = [
                MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
                MPMediaItemPropertyTitle: title, MPMediaItemPropertyPlaybackDuration: length,
                MPNowPlayingInfoPropertyPlaybackQueueIndex: 0, MPNowPlayingInfoPropertyPlaybackQueueCount: 2,
            ]
            return item
        }

        private func show(_ step: String, _ session: MPNowPlayingSession) {
            func line(_ info: [String: Any]?) -> String {
                guard let info else { return "nil" }
                return "title=\(info[MPMediaItemPropertyTitle] ?? "-") length=\(info[MPMediaItemPropertyPlaybackDuration] ?? "-") elapsed=\(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] ?? "-") rate=\(info[MPNowPlayingInfoPropertyPlaybackRate] ?? "-") keys=\(info.count)"
            }
            print("PROBE \(step) | active=\(session.isActive) | session: \(line(session.nowPlayingInfoCenter.nowPlayingInfo)) | default: \(line(MPNowPlayingInfoCenter.default().nowPlayingInfo))")
        }

        @Test func automatic() async throws {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let one = try tone("one", seconds: 40)
            let two = try tone("two", seconds: 50)
            for overlap in [false, true] {
                let a = AVPlayer()
                let b = AVPlayer()
                a.replaceCurrentItem(with: item(one, "One", length: 40))
                let session = MPNowPlayingSession(players: [a])
                session.automaticallyPublishesNowPlayingInfo = true
                a.playImmediately(atRate: 1)
                print("PROBE became active \(await session.becomeActiveIfPossible())")
                try await Task.sleep(for: .seconds(3))
                show("first song, overlap \(overlap)", session)
                b.replaceCurrentItem(with: item(two, "Two", length: 50))
                try await Task.sleep(for: .seconds(2))
                session.addPlayer(b)
                session.removePlayer(a)
                b.playImmediately(atRate: 1)
                b.currentItem?.nowPlayingInfo = b.currentItem?.nowPlayingInfo
                if !overlap {
                    a.pause()
                    a.replaceCurrentItem(with: nil)
                }
                for second in [1, 3] {
                    try await Task.sleep(for: .seconds(2))
                    show("after swap \(second)s, overlap \(overlap)", session)
                }
                if overlap {
                    a.pause()
                    a.replaceCurrentItem(with: nil)
                    try await Task.sleep(for: .seconds(2))
                    show("after fade, overlap \(overlap)", session)
                }
                session.addPlayer(a)
                session.removePlayer(b)
                a.replaceCurrentItem(with: item(one, "One again", length: 40))
                a.playImmediately(atRate: 1)
                b.pause()
                b.replaceCurrentItem(with: nil)
                try await Task.sleep(for: .seconds(3))
                show("swapped back, overlap \(overlap)", session)
                a.pause()
            }
        }

        @Test func byHand() async throws {
            let a = AVPlayer()
            let b = AVPlayer()
            let session = MPNowPlayingSession(players: [a, b])
            session.automaticallyPublishesNowPlayingInfo = false
            a.replaceCurrentItem(with: AVPlayerItem(url: try tone("one", seconds: 40)))
            a.playImmediately(atRate: 1)
            print("PROBE by hand became active \(await session.becomeActiveIfPossible())")
            session.nowPlayingInfoCenter.nowPlayingInfo = [
                MPMediaItemPropertyTitle: "By hand", MPMediaItemPropertyPlaybackDuration: 40.0,
                MPNowPlayingInfoPropertyElapsedPlaybackTime: 7.0, MPNowPlayingInfoPropertyPlaybackRate: 1.0,
            ]
            try await Task.sleep(for: .seconds(2))
            show("by hand", session)
            b.replaceCurrentItem(with: AVPlayerItem(url: try tone("two", seconds: 40)))
            b.playImmediately(atRate: 1)
            a.pause()
            a.replaceCurrentItem(with: nil)
            try await Task.sleep(for: .seconds(2))
            show("by hand, other player", session)
        }
    }
#endif
