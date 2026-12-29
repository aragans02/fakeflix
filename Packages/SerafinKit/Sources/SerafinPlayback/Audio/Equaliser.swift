import AVFoundation
import CoreAudio
import Foundation
import MediaToolbox
import Observation
import Synchronization

/// The music equaliser: six bands from bass to treble, each raised or lowered by up to 12 dB, with presets.
///
/// It works on the audio as AVPlayer decodes it, through an audio processing tap on each item, so it applies to files
/// streamed as they are and to downloads. Audio the server converts and sends over HLS can't be tapped, and plays as
/// it is.
@Observable @MainActor public final class Equaliser {
    /// The equaliser the app shares.
    public static let shared = Equaliser()

    /// The centre of each band, in hertz. The lowest and highest are shelves, the rest peaks.
    public nonisolated static let frequencies: [Float] = [60, 150, 400, 1000, 2400, 15000]
    /// How far a band can go, in decibels, either way.
    public nonisolated static let range: ClosedRange<Float> = -12...12

    /// The ready-made settings.
    public enum Preset: String, CaseIterable, Sendable, Identifiable {
        case flat, bassBooster, bassReducer, trebleBooster, trebleReducer, vocalBooster, spokenWord, acoustic,
            electronic, hipHop, pop, rock, loudness

        public var id: String { rawValue }

        /// Each band's gain, in decibels.
        public var gains: [Float] {
            switch self {
            case .flat: [0, 0, 0, 0, 0, 0]
            case .bassBooster: [6, 4, 1, 0, 0, 0]
            case .bassReducer: [-6, -4, -1, 0, 0, 0]
            case .trebleBooster: [0, 0, 0, 1, 4, 6]
            case .trebleReducer: [0, 0, 0, -1, -4, -6]
            case .vocalBooster: [-2, -1, 2, 4, 3, 0]
            case .spokenWord: [-4, -2, 2, 4, 3, -2]
            case .acoustic: [3, 2, 1, 1, 2, 2]
            case .electronic: [4, 3, 0, -1, 2, 4]
            case .hipHop: [5, 4, 1, -1, 1, 2]
            case .pop: [-1, 1, 3, 3, 1, -1]
            case .rock: [4, 2, -1, 0, 2, 4]
            case .loudness: [5, 2, 0, 0, 2, 5]
            }
        }
    }

    private static let onKey = "equaliser.on"
    private static let gainsKey = "equaliser.gains"

    /// Whether the equaliser shapes what plays.
    public var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.onKey)
            apply()
        }
    }

    /// Each band's gain, in decibels, lowest band first.
    public var gains: [Float] {
        didSet {
            let clamped = gains.map { min(max($0, Self.range.lowerBound), Self.range.upperBound) }
            if clamped != gains { gains = clamped }
            UserDefaults.standard.set(gains.map(Double.init), forKey: Self.gainsKey)
            apply()
        }
    }

    /// The preset the bands match, if any.
    public var preset: Preset? {
        Preset.allCases.first { $0.gains == gains }
    }

    private init() {
        isOn = UserDefaults.standard.bool(forKey: Self.onKey)
        let saved = (UserDefaults.standard.array(forKey: Self.gainsKey) as? [Double])?.map(Float.init)
        gains = saved?.count == Self.frequencies.count ? saved ?? [] : Preset.flat.gains
        apply()
    }

    /// Sets every band to `preset`'s.
    public func choose(_ preset: Preset) {
        gains = preset.gains
    }

    private func apply() {
        EqualiserProcessor.setGains(isOn ? gains : nil)
    }

    /// An audio mix that runs `track` through the equaliser and the filters it uses, or nil when a tap can't be made.
    nonisolated static func audioMix(for track: AVAssetTrack) -> (mix: AVAudioMix, processor: EqualiserProcessor)? {
        // Each item has filters of its own: two songs play at once in a crossfade, often at different sample rates.
        // The tap keeps its processor alive until it's finalised.
        let filters = EqualiserProcessor()
        let processor = Unmanaged.passRetained(filters)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: processor.toOpaque(),
            init: { _, clientInfo, storage in storage.pointee = clientInfo },
            finalize: { tap in
                Unmanaged<EqualiserProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                Unmanaged<EqualiserProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .prepare(format.pointee)
            },
            unprepare: { _ in },
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut)
                guard status == noErr else {
                    framesOut.pointee = 0
                    return
                }
                Unmanaged<EqualiserProcessor>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    .process(buffers, frames: Int(framesOut.pointee))
            })
        var tap: MTAudioProcessingTap?
        guard
            MTAudioProcessingTapCreate(
                kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
            let tap
        else { return nil }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return (mix, filters)
    }
}

/// Filters audio on the playback thread: one biquad per band per channel, in series, with a little gain taken off
/// first so a boosted band doesn't clip. Each item playing has one, with the gains shared between them all.
final class EqualiserProcessor: Sendable {
    /// The gains every processor uses, or nil when the equaliser is off, and a number that goes up when they change.
    private struct Settings {
        var gains: [Float]?
        var version = 0
    }

    private static let settings = Mutex(Settings())

    private struct Coefficients {
        var b0: Float, b1: Float, b2: Float, a1: Float, a2: Float
    }

    private struct State {
        /// The gains the filters were made for, or nil when the equaliser is off.
        var gains: [Float]?
        /// Which change of the shared gains that was.
        var version = -1
        var sampleRate: Double = 44_100
        var isFloat = false
        var isInterleaved = false
        var channels = 0
        var sections: [Coefficients] = []
        var preamp: Float = 1
        /// Two delay values per section per channel.
        var memory: [Float] = []
    }

    private let state = Mutex(State())
    private let heard = Mutex(0)

    /// How many buffers with any sound in them have come out, for noticing when none do.
    var buffersHeard: Int { heard.withLock { $0 } }

    /// Sets the gains for everything playing and everything after it.
    static func setGains(_ gains: [Float]?) {
        settings.withLock { settings in
            settings.gains = gains
            settings.version += 1
        }
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        state.withLock { s in
            s.sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 44_100
            s.isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0 && format.mBitsPerChannel == 32
            s.isInterleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
            s.channels = Int(format.mChannelsPerFrame)
            s.memory = []
            Self.recompute(&s)
        }
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        filter(list, frames: frames)
        let isFloat = state.withLock { $0.isFloat }
        let hasSound = UnsafeMutableAudioBufferListPointer(list).contains { buffer in
            guard isFloat, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return !isFloat }
            let count = min(frames * max(1, Int(buffer.mNumberChannels)), Int(buffer.mDataByteSize) / 4)
            return UnsafeBufferPointer(start: data, count: count).contains { $0 != 0 }
        }
        if frames > 0, hasSound { heard.withLock { $0 += 1 } }
    }

    private func filter(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let settings = Self.settings.withLock { $0 }
        state.withLock { s in
            if s.version != settings.version {
                s.version = settings.version
                s.gains = settings.gains
                Self.recompute(&s)
            }
            guard s.gains != nil, s.isFloat, !s.sections.isEmpty, frames > 0 else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            let sectionCount = s.sections.count
            var channel = 0
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let stride = max(1, Int(buffer.mNumberChannels))
                for lane in 0..<stride {
                    let c = channel + lane
                    guard c < s.channels else { break }
                    var i = lane
                    while i < frames * stride {
                        var x = data[i] * s.preamp
                        for k in 0..<sectionCount {
                            let q = s.sections[k]
                            let m = (c * sectionCount + k) * 2
                            let y = q.b0 * x + s.memory[m]
                            s.memory[m] = q.b1 * x - q.a1 * y + s.memory[m + 1]
                            s.memory[m + 1] = q.b2 * x - q.a2 * y
                            x = y
                        }
                        data[i] = x
                        i += stride
                    }
                }
                channel += stride
            }
            // A sample that isn't a number stays in the filters, and everything after it would be silent.
            if !s.memory.allSatisfy(\.isFinite) {
                for m in s.memory.indices { s.memory[m] = 0 }
                for buffer in buffers {
                    if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
                }
            }
        }
    }

    private static func recompute(_ s: inout State) {
        guard let gains = s.gains, gains.contains(where: { $0 != 0 }) else {
            s.sections = []
            s.memory = []
            return
        }
        let nyquist = Float(s.sampleRate / 2)
        var sections: [Coefficients] = []
        for (index, frequency) in Equaliser.frequencies.enumerated() where frequency < nyquist * 0.95 {
            let gain = index < gains.count ? gains[index] : 0
            let kind: Kind =
                index == 0 ? .lowShelf : index == Equaliser.frequencies.count - 1 ? .highShelf : .peak
            sections.append(coefficients(kind, frequency: frequency, gain: gain, sampleRate: Float(s.sampleRate)))
        }
        s.sections = sections
        s.preamp = pow(10, -max(0, gains.max() ?? 0) / 20)
        // Kept while a band is dragged, since starting the filters from nothing clicks.
        let count = max(1, s.channels) * sections.count * 2
        if s.memory.count != count { s.memory = Array(repeating: 0, count: count) }
    }

    private enum Kind { case lowShelf, peak, highShelf }

    /// The Audio EQ Cookbook's filters (Robert Bristow-Johnson), normalised so a0 is 1.
    private static func coefficients(_ kind: Kind, frequency: Float, gain: Float, sampleRate: Float) -> Coefficients
    {
        let a = pow(10, gain / 40)
        let w0 = 2 * Float.pi * frequency / sampleRate
        let cosw = cos(w0)
        let sinw = sin(w0)
        var b0: Float, b1: Float, b2: Float, a0: Float, a1: Float, a2: Float
        switch kind {
        case .peak:
            let alpha = sinw / (2 * 1.0)
            b0 = 1 + alpha * a
            b1 = -2 * cosw
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cosw
            a2 = 1 - alpha / a
        case .lowShelf, .highShelf:
            let alpha = sinw / 2 * sqrt(2)
            let root = 2 * sqrt(a) * alpha
            if kind == .lowShelf {
                b0 = a * ((a + 1) - (a - 1) * cosw + root)
                b1 = 2 * a * ((a - 1) - (a + 1) * cosw)
                b2 = a * ((a + 1) - (a - 1) * cosw - root)
                a0 = (a + 1) + (a - 1) * cosw + root
                a1 = -2 * ((a - 1) + (a + 1) * cosw)
                a2 = (a + 1) + (a - 1) * cosw - root
            } else {
                b0 = a * ((a + 1) + (a - 1) * cosw + root)
                b1 = -2 * a * ((a - 1) + (a + 1) * cosw)
                b2 = a * ((a + 1) + (a - 1) * cosw - root)
                a0 = (a + 1) - (a - 1) * cosw + root
                a1 = 2 * ((a - 1) - (a + 1) * cosw)
                a2 = (a + 1) - (a - 1) * cosw - root
            }
        }
        return Coefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }
}
