import AVKit
import JellyfinAPI
import SerafinCore
import SerafinDesign
import SerafinPlayback
import SwiftUI

// The audio screens use iOS-only navigation and controls; the package's macOS build, for tests, leaves them out.
#if os(iOS)

/// The mini player docked above the tab bar while music or a book plays.
struct AudioMiniPlayer: View {
    @Bindable var audio: AudioEngine
    @Binding var showsPlayer: Bool
    @Environment(\.artwork) private var artwork
    @State private var thumbnail: Image?

    var body: some View {
        MiniPlayer(
            title: title,
            subtitle: subtitle,
            artwork: thumbnail,
            artworkAspectRatio: 1,
            isPlaying: audio.isPlaying,
            playPause: { audio.togglePlayPause() },
            close: { audio.stop() },
            open: { showsPlayer = true }
        )
        .task(id: audio.current?.albumID ?? audio.current?.id) {
            guard let item = audio.current else { return }
            thumbnail = await NowPlayingThumbnail.image(of: item, artwork: artwork)
        }
    }

    private var title: String {
        switch audio.kind {
        case .music: audio.current?.name ?? ""
        case .audiobook: audio.bookTitle ?? audio.current?.name ?? ""
        }
    }

    private var subtitle: String? {
        if let failure = audio.failure { return failure.message }
        switch audio.kind {
        case .music: return audio.current?.albumArtist ?? audio.current?.artists?.first
        case .audiobook: return audio.currentChapter?.displayTitle ?? audio.bookAuthor
        }
    }
}

/// The full-screen audio player: cover, scrubber, controls, and for a book its speed, sleep timer and chapters.
struct AudioPlayerView: View {
    @Bindable var audio: AudioEngine
    @Environment(\.dismiss) private var dismiss
    /// Where the scrubber is while it's dragged or the player catches up, in seconds into the span.
    @State private var scrubbing: Double?
    @State private var showsList = false
    @State private var playTaps = 0

    var body: some View {
        VStack(spacing: 20) {
            Capsule()
                .fill(.secondary.opacity(0.5))
                .frame(width: 40, height: 5)
                .padding(.top, 8)
            Spacer(minLength: 0)
            AudioCover(item: audio.current, cornerRadius: 16, symbol: isBook ? "book.closed" : "music.note")
                .frame(maxWidth: 340)
                .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
                .scaleEffect(audio.isPlaying || isBook ? 1 : 0.86)
                .animation(.spring(.bouncy), value: audio.isPlaying)
            Spacer(minLength: 0)
            titles
            scrubber
            controls
            bottomRow
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 16)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background { backdrop }
        .sheet(isPresented: $showsList) {
            NavigationStack {
                Group {
                    if isBook { ChapterList(audio: audio) } else { QueueList(audio: audio) }
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .close) { showsList = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: audio.isActive) { _, active in
            if !active { dismiss() }
        }
    }

    private var isBook: Bool { audio.kind == .audiobook }

    private var backdrop: some View {
        AudioCover(item: audio.current, cornerRadius: 0)
            .scaledToFill()
            .blur(radius: 60)
            .opacity(0.6)
            .overlay(Color.black.opacity(0.25))
            .ignoresSafeArea()
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(isBook ? (audio.currentChapter?.displayTitle ?? audio.current?.name ?? "") : (audio.current?.name ?? ""))
                .font(.title3.bold())
                .lineLimit(2)
            Text(isBook ? [audio.bookTitle, audio.bookAuthor].compactMap { $0 }.joined(separator: " · ")
                : [audio.current?.albumArtist ?? audio.current?.artists?.first, audio.current?.album]
                    .compactMap { $0 }.joined(separator: " · "))
                .font(.body)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if !audio.diagnostics.isEmpty {
                // Temporary, while audiobook streaming is being checked.
                Text(audio.diagnostics)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let failure = audio.failure {
                Label(failure.message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The span the scrubber covers: the chapter in a book, the song otherwise.
    private var span: (start: Duration, end: Duration) {
        if isBook, let chapter = audio.currentChapter, chapter.part == audio.index {
            return (chapter.start, max(audio.end(of: chapter), chapter.start + .seconds(1)))
        }
        return (.zero, max(audio.duration, .seconds(1)))
    }

    private var scrubber: some View {
        let span = span
        let length = (span.end - span.start) / .seconds(1)
        let elapsed = scrubbing ?? ((audio.position - span.start) / .seconds(1))
        return VStack(spacing: 4) {
            Scrubber(
                value: min(max(elapsed, 0), length), length: max(length, 1),
                onChange: { scrubbing = $0 },
                onEnd: { seek(to: span.start + .milliseconds(Int64($0 * 1000))) })
            HStack {
                Text(AudioTime.clock(.milliseconds(Int64(elapsed * 1000))))
                Spacer()
                if isBook {
                    Text(bookLeft)
                    Spacer()
                }
                Text("-" + AudioTime.clock(.milliseconds(Int64(max(0, length - elapsed) * 1000))))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    /// Moves playback, keeping the scrubber where it was let go until the player gets there.
    private func seek(to target: Duration) {
        scrubbing = (target - span.start) / .seconds(1)
        Task {
            await audio.seek(to: target)
            scrubbing = nil
        }
    }

    private var bookLeft: String {
        let left = audio.bookDuration - audio.bookPosition
        let rate = Double(audio.rate)
        let adjusted = rate > 0 ? left / rate : left
        return String(
            localized: "\(AudioTime.length(adjusted)) left", bundle: .module, comment: "Time left in a book.")
    }

    private var controls: some View {
        HStack {
            if isBook {
                control("backward.end.fill", String(localized: "Previous Chapter", bundle: .module, comment: "Button.")) { audio.previous() }
                Spacer()
                control("gobackward.15", String(localized: "Back 15 Seconds", bundle: .module, comment: "Button.")) { Task { await audio.skip(by: .zero - AudioEngine.skipBack) } }
            } else {
                control("backward.fill", String(localized: "Previous", bundle: .module, comment: "Button.")) { audio.previous() }
            }
            Spacer()
            Button {
                playTaps += 1
                audio.togglePlayPause()
            } label: {
                Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 44))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 72, height: 72)
                    .overlay {
                        if audio.isBuffering { ProgressView().controlSize(.large).offset(y: 52) }
                    }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: playTaps)
            .accessibilityLabel(
                audio.isPlaying
                    ? String(localized: "Pause", bundle: .module, comment: "Button that pauses playback.")
                    : String(localized: "Play", bundle: .module, comment: "Button that starts playback."))
            Spacer()
            if isBook {
                control("goforward.30", String(localized: "Forward 30 Seconds", bundle: .module, comment: "Button.")) { Task { await audio.skip(by: AudioEngine.skipForward) } }
                Spacer()
                control("forward.end.fill", String(localized: "Next Chapter", bundle: .module, comment: "Button.")) { audio.next() }
            } else {
                control("forward.fill", String(localized: "Next", bundle: .module, comment: "Button.")) { audio.next() }
                    .disabled(!audio.hasNext)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private func control(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title)
                .frame(width: 52, height: 52)
                .contentShape(.rect)
        }
        .accessibilityLabel(label)
    }

    private var bottomRow: some View {
        HStack {
            if isBook {
                speedMenu
                Spacer()
                sleepMenu
                Spacer()
            }
            RoutePicker()
                .frame(width: 44, height: 44)
            Spacer()
            Button {
                showsList = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(
                isBook
                    ? String(localized: "Chapters", bundle: .module, comment: "Button that lists chapters.")
                    : String(localized: "Up Next", bundle: .module, comment: "Button that shows the queue."))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }

    private var speedMenu: some View {
        Menu {
            Picker(selection: Binding(get: { audio.rate }, set: { audio.setRate($0) })) {
                ForEach(AudioEngine.rates, id: \.self) { rate in
                    Text(Self.rateText(rate)).tag(rate)
                }
            } label: {
                EmptyView()
            }
        } label: {
            Text(Self.rateText(audio.rate))
                .font(.headline.monospacedDigit())
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(String(localized: "Playback Speed", bundle: .module, comment: "Menu of speeds."))
    }

    static func rateText(_ rate: Float) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    private var sleepMenu: some View {
        Menu {
            if audio.sleepDeadline != nil || audio.sleepsAtChapterEnd {
                Button(role: .destructive) {
                    audio.setSleepTimer(minutes: nil)
                } label: {
                    Label(
                        String(localized: "Turn Off Timer", bundle: .module, comment: "Cancels the sleep timer."),
                        systemImage: "moon.zzz")
                }
            }
            Button(String(localized: "End of Chapter", bundle: .module, comment: "Sleep timer choice.")) {
                audio.setSleepTimer(minutes: nil, atChapterEnd: true)
            }
            ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { minutes in
                Button(String(localized: "\(minutes) Minutes", bundle: .module, comment: "Sleep timer choice.")) {
                    audio.setSleepTimer(minutes: minutes)
                }
            }
        } label: {
            Group {
                if let deadline = audio.sleepDeadline {
                    Text(timerInterval: Date.now...deadline, countsDown: true)
                        .font(.headline.monospacedDigit())
                } else {
                    Image(systemName: audio.sleepsAtChapterEnd ? "moon.zzz.fill" : "moon.zzz")
                        .font(.title3)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(audio.sleepDeadline != nil || audio.sleepsAtChapterEnd ? AnyShapeStyle(.tint)
                : AnyShapeStyle(.secondary))
        }
        .accessibilityLabel(String(localized: "Sleep Timer", bundle: .module, comment: "Menu of sleep timers."))
    }
}

/// The player's timeline. It reads drags itself rather than through a slider: inside a sheet, the sheet's own swipe
/// can take the touch from a slider, which then never says the drag ended, and so never moves playback.
private struct Scrubber: View {
    let value: Double
    let length: Double
    let onChange: (Double) -> Void
    let onEnd: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let shown = dragged ?? value
            let fraction = min(max(shown / length, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.secondary.opacity(0.3))
                    .frame(height: dragged == nil ? 6 : 10)
                Capsule()
                    .fill(.tint)
                    .frame(width: max(width * fraction, 6), height: dragged == nil ? 6 : 10)
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.25), radius: 3)
                    .frame(width: dragged == nil ? 14 : 22)
                    .offset(x: width * fraction - (dragged == nil ? 7 : 11))
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let seconds = min(max(drag.location.x / width, 0), 1) * length
                        dragged = seconds
                        onChange(seconds)
                    }
                    .onEnded { drag in
                        let seconds = min(max(drag.location.x / width, 0), 1) * length
                        dragged = nil
                        onEnd(seconds)
                    }
            )
            .animation(.snappy(duration: 0.15), value: dragged == nil)
        }
        .frame(height: 30)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Position", bundle: .module, comment: "The player's timeline."))
        .accessibilityValue(AudioTime.clock(.milliseconds(Int64(value * 1000))))
        .accessibilityAdjustableAction { direction in
            let step = min(30, length / 20)
            switch direction {
            case .increment: onEnd(min(length, value + step))
            case .decrement: onEnd(max(0, value - step))
            @unknown default: break
            }
        }
    }
}

/// A book's chapters, the current one marked, each starting playback there.
private struct ChapterList: View {
    let audio: AudioEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollViewReader { proxy in
            List(audio.chapters) { chapter in
                Button {
                    audio.jump(to: chapter)
                    dismiss()
                } label: {
                    HStack {
                        Text(chapter.displayTitle)
                            .foregroundStyle(
                                chapter.id == audio.currentChapter?.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        Spacer()
                        Text(AudioTime.clock(audio.end(of: chapter) - chapter.start))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .id(chapter.id)
            }
            .onAppear {
                if let current = audio.currentChapter { proxy.scrollTo(current.id, anchor: .center) }
            }
        }
        .navigationTitle(String(localized: "Chapters", bundle: .module, comment: "Title of the chapter list."))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The songs queued, the one playing marked, each playing from there.
private struct QueueList: View {
    let audio: AudioEngine

    var body: some View {
        ScrollViewReader { proxy in
            List(Array(audio.queue.enumerated()), id: \.offset) { offset, song in
                Button {
                    audio.jump(to: offset)
                } label: {
                    HStack(spacing: 12) {
                        AudioCover(item: song, cornerRadius: 6).frame(width: 40)
                        VStack(alignment: .leading) {
                            Text(song.name ?? "")
                                .foregroundStyle(offset == audio.index ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                                .lineLimit(1)
                            Text(song.albumArtist ?? song.artists?.first ?? "")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .opacity(offset < audio.index ? 0.5 : 1)
                .id(offset)
            }
            .onAppear { proxy.scrollTo(audio.index, anchor: .top) }
        }
        .navigationTitle(String(localized: "Up Next", bundle: .module, comment: "Title of the queue."))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// AirPlay and Bluetooth output picker.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.tintColor = .secondaryLabel
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
#endif
