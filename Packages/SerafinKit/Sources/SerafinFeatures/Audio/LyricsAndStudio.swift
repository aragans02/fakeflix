import JellyfinAPI
import Nuke
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The lyrics view and Studio Mode use iOS-only presentation; the package's macOS build, for tests, leaves them out.
#if os(iOS)
    import UIKit

    /// Loads the lyrics of the song playing, and says which line is being sung.
    @Observable @MainActor final class LyricsModel {
        private(set) var lines: Loadable<[SongLyric]> = .loading
        private var songID: String?

        /// Loads `song`'s lyrics, unless they're loaded already.
        func load(_ song: BaseItemDto?, library: LibraryRepository?) async {
            guard let id = song?.id, id != songID, let library else { return }
            songID = id
            lines = .loading
            do {
                let found = try await library.lyrics(of: id)
                guard songID == id else { return }
                lines = .loaded(found)
            } catch {
                guard songID == id else { return }
                lines = .failed(UserMessage(error).message)
            }
        }

        /// The line being sung at `position`, if the lyrics are timed.
        func current(at position: Duration) -> Int? {
            guard case .loaded(let lines) = lines else { return nil }
            return lines.lastIndex { line in line.start.map { $0 <= position + .milliseconds(200) } ?? false }
        }
    }

    /// The song's lyrics in place of the cover: the line being sung lit, the rest dimmed, scrolling along. Tapping a
    /// timed line plays from it.
    struct LyricsView: View {
        let audio: AudioEngine
        @Environment(\.audioLibrary) private var library
        @State private var model = LyricsModel()

        var body: some View {
            Group {
                switch model.lines {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                case .loaded(let lines) where !lines.isEmpty:
                    lyrics(lines)
                case .failed, .loaded:
                    ContentUnavailableView(
                        String(localized: "No Lyrics", bundle: .module, comment: "Shown when a song has no lyrics."),
                        systemImage: "quote.bubble")
                }
            }
            .task(id: audio.current?.id) { await model.load(audio.current, library: library) }
        }

        private func lyrics(_ lines: [SongLyric]) -> some View {
            let current = model.current(at: audio.position)
            return ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { offset, line in
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.title2.bold())
                                .foregroundStyle(.primary)
                                .opacity(current == nil || offset == current ? 1 : 0.4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                                .onTapGesture {
                                    if let start = line.start { Task { await audio.seek(to: start) } }
                                }
                                .id(offset)
                        }
                    }
                    .padding(.vertical, 140)
                }
                .scrollIndicators(.hidden)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                            .init(color: .black, location: 0.85), .init(color: .clear, location: 1),
                        ], startPoint: .top, endPoint: .bottom)
                }
                .onChange(of: current) { _, line in
                    guard let line else { return }
                    withAnimation(.snappy) { proxy.scrollTo(line, anchor: .center) }
                }
                // Opened part way through a song, it starts at the line being sung.
                .task {
                    guard let current else { return }
                    proxy.scrollTo(current, anchor: .center)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(String(localized: "Lyrics", bundle: .module, comment: "Lyrics view."))
        }
    }

    /// Full-screen playback: a slowly moving gradient in the cover's colours, the cover, the title and the line being
    /// sung. Tap to show or hide the controls.
    struct StudioModeView: View {
        @Bindable var audio: AudioEngine
        @Environment(\.dismiss) private var dismiss
        @Environment(\.artwork) private var artwork
        @Environment(\.audioLibrary) private var library
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var palette: [Color] = Self.fallbackPalette
        @State private var lyrics = LyricsModel()
        @State private var showsControls = true

        private static let fallbackPalette: [Color] = [
            Color(red: 0.25, green: 0.05, blue: 0.08), Color(red: 0.08, green: 0.05, blue: 0.2),
            Color(red: 0.05, green: 0.05, blue: 0.06),
        ]

        var body: some View {
            ZStack {
                TimelineView(.animation(paused: reduceMotion || !audio.isPlaying)) { context in
                    MeshGradient(
                        width: 3, height: 3,
                        points: Self.points(at: context.date.timeIntervalSinceReferenceDate),
                        colors: (0..<9).map { palette[$0 % palette.count] })
                }
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 1.2), value: palette)
                VStack(spacing: 28) {
                    Spacer(minLength: 0)
                    AudioCover(item: audio.current, cornerRadius: 24, pixels: Artwork.nowPlayingPixels, shape: .own)
                        .frame(maxWidth: 380)
                        .shadow(color: .black.opacity(0.45), radius: 40, y: 20)
                        .scaleEffect(audio.isPlaying ? 1 : 0.9)
                        .animation(.spring(.bouncy), value: audio.isPlaying)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(audio.current?.name ?? "")
                            .font(.largeTitle.bold())
                        Text(audio.current.map(AudioEngine.artists(of:)) ?? "")
                            .font(.title3)
                            .opacity(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(2)
                    lyricLine
                    Spacer(minLength: 0)
                    if showsControls {
                        controls.transition(.opacity)
                    }
                }
                .foregroundStyle(.white)
                .padding(32)
            }
            .overlay(alignment: .topTrailing) {
                if showsControls {
                    Button(role: .close) { dismiss() }
                        .buttonStyle(.glass)
                        .padding()
                        .transition(.opacity)
                }
            }
            .contentShape(.rect)
            .onTapGesture { withAnimation(.snappy) { showsControls.toggle() } }
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .task(id: audio.current?.id) {
                // Side by side, so the colours don't wait for a server that's slow to find lyrics.
                async let colours: Void = loadPalette()
                await lyrics.load(audio.current, library: library)
                await colours
            }
            .onChange(of: audio.isActive) { _, active in
                if !active { dismiss() }
            }
        }

        @ViewBuilder private var lyricLine: some View {
            if case .loaded(let lines) = lyrics.lines, let current = lyrics.current(at: audio.position),
                !lines[current].text.isEmpty
            {
                Text(lines[current].text)
                    .font(.title.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(current)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .animation(.easeInOut(duration: 0.35), value: current)
            }
        }

        private var controls: some View {
            HStack(spacing: 48) {
                Button {
                    audio.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .accessibilityLabel(String(localized: "Previous", bundle: .module, comment: "Button."))
                }
                Button {
                    audio.togglePlayPause()
                } label: {
                    Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 48))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityLabel(
                            audio.isPlaying
                                ? String(localized: "Pause", bundle: .module, comment: "Button that pauses playback.")
                                : String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
                }
                Button {
                    audio.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .accessibilityLabel(String(localized: "Next", bundle: .module, comment: "Button."))
                }
            }
            .font(.largeTitle)
            .buttonStyle(.plain)
        }

        /// The gradient's grid: corners fixed, the middle points drifting slowly.
        static func points(at time: TimeInterval) -> [SIMD2<Float>] {
            let t = Float(time.truncatingRemainder(dividingBy: 10_000))
            return [
                [0, 0], [0.5 + 0.15 * sin(t * 0.31), 0], [1, 0],
                [0, 0.5 + 0.15 * cos(t * 0.27)], [0.5 + 0.2 * sin(t * 0.43), 0.5 + 0.2 * cos(t * 0.37)],
                [1, 0.5 + 0.15 * sin(t * 0.33)],
                [0, 1], [0.5 + 0.15 * cos(t * 0.29), 1], [1, 1],
            ]
        }

        private func loadPalette() async {
            guard let artwork, let item = audio.current,
                let request = artwork.request(.poster, of: item, width: 120, scale: 1),
                let image = try? await artwork.pipeline.image(for: request), let cgImage = image.cgImage
            else {
                // No cover to take them from: the plain colours, not the last song's.
                if !Task.isCancelled { palette = Self.fallbackPalette }
                return
            }
            let colours = await Task.detached(priority: .utility) { ArtworkPalette.colours(of: cgImage) }.value
            guard !Task.isCancelled else { return }
            palette = colours.isEmpty ? Self.fallbackPalette : colours
        }
    }

    /// A few colours from a cover, deepened so white text stays readable on them.
    enum ArtworkPalette {
        /// The colours of a 3 by 3 sample of `image`, most colourful first.
        static func colours(of image: CGImage) -> [Color] {
            let side = 3
            var pixels = [UInt8](repeating: 0, count: side * side * 4)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                        bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            guard drawn else { return [] }
            let colours: [(colour: Color, saturation: CGFloat)] = (0..<(side * side)).map { index in
                let base = index * 4
                let colour = UIColor(
                    red: CGFloat(pixels[base]) / 255, green: CGFloat(pixels[base + 1]) / 255,
                    blue: CGFloat(pixels[base + 2]) / 255, alpha: 1)
                var hue: CGFloat = 0
                var saturation: CGFloat = 0
                var brightness: CGFloat = 0
                colour.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
                let deep = Color(
                    hue: hue, saturation: min(1, max(saturation, 0.35) * 1.1), brightness: min(brightness, 0.55) * 0.9)
                return (deep, saturation)
            }
            return colours.sorted { $0.saturation > $1.saturation }.map(\.colour)
        }
    }
#endif
