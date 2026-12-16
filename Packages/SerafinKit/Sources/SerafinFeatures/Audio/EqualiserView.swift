import SerafinPlayback
import SwiftUI

#if os(iOS)

    /// The equaliser: on or off, a preset, and the six bands to drag, with the curve they make drawn across them.
    struct EqualiserView: View {
        @Bindable private var equaliser = Equaliser.shared

        var body: some View {
            List {
                Section {
                    Toggle(isOn: $equaliser.isOn) {
                        Text(String(localized: "Equaliser", bundle: .module, comment: "Switch that turns the equaliser on."))
                    }
                } footer: {
                    Text(
                        String(
                            localized:
                                "Shapes how music sounds on this device, from bass on the left to treble on the right. Songs the server has to convert play without it.",
                            bundle: .module, comment: "Explanation under the equaliser switch."))
                }
                Section {
                    bands
                        .padding(.vertical, 12)
                        .opacity(equaliser.isOn ? 1 : 0.4)
                        .disabled(!equaliser.isOn)
                }
                Section {
                    ForEach(Equaliser.Preset.allCases) { preset in
                        Button {
                            equaliser.choose(preset)
                            if !equaliser.isOn { equaliser.isOn = true }
                        } label: {
                            HStack {
                                Text(preset.title).foregroundStyle(.primary)
                                Spacer()
                                if equaliser.isOn, equaliser.preset == preset {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                } header: {
                    Text(String(localized: "Presets", bundle: .module, comment: "Heading over equaliser presets."))
                }
            }
            .navigationTitle(String(localized: "Equaliser", bundle: .module, comment: "Screen title."))
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: equaliser.preset)
        }

        private var bands: some View {
            ZStack {
                EqualiserCurve(gains: equaliser.gains)
                    .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .padding(.horizontal, 22)
                    .frame(height: GainSlider.height)
                    .padding(.bottom, 28)
                    .allowsHitTesting(false)
                HStack(spacing: 0) {
                    ForEach(Equaliser.frequencies.indices, id: \.self) { index in
                        VStack(spacing: 8) {
                            GainSlider(gain: $equaliser.gains[index], label: Self.label(Equaliser.frequencies[index]))
                            Text(Self.label(Equaliser.frequencies[index]))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }

        static func label(_ frequency: Float) -> String {
            frequency >= 1000
                ? String(format: frequency.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0fk" : "%.1fk", frequency / 1000)
                : String(format: "%.0f", frequency)
        }
    }

    /// One band's gain, dragged up or down, in whole decibels.
    private struct GainSlider: View {
        @Binding var gain: Float
        let label: String
        static let height: CGFloat = 180

        var body: some View {
            let range = Equaliser.range
            let fraction = CGFloat((gain - range.lowerBound) / (range.upperBound - range.lowerBound))
            ZStack(alignment: .bottom) {
                Capsule().fill(.quaternary).frame(width: 4)
                Circle()
                    .fill(.tint)
                    .frame(width: 22, height: 22)
                    .shadow(radius: 2, y: 1)
                    .offset(y: -(fraction * (Self.height - 22)))
            }
            .frame(width: 44, height: Self.height)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let y = min(max(0, Self.height - 11 - value.location.y), Self.height - 22)
                        let new = range.lowerBound + Float(y / (Self.height - 22)) * (range.upperBound - range.lowerBound)
                        let rounded = new.rounded()
                        if rounded != gain { gain = rounded }
                    }
            )
            .sensoryFeedback(.selection, trigger: gain)
            .accessibilityElement()
            .accessibilityLabel(
                String(localized: "\(label) hertz", bundle: .module, comment: "Equaliser band, such as 60 hertz."))
            .accessibilityValue(
                String(localized: "\(Int(gain)) decibels", bundle: .module, comment: "Equaliser band's gain."))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: gain = min(range.upperBound, gain + 1)
                case .decrement: gain = max(range.lowerBound, gain - 1)
                @unknown default: break
                }
            }
        }
    }

    /// A smooth line through the bands' gains, so the shape of the sound shows at a glance.
    private struct EqualiserCurve: Shape {
        var gains: [Float]

        func path(in rect: CGRect) -> Path {
            let range = Equaliser.range
            guard gains.count > 1 else { return Path() }
            let points = gains.enumerated().map { index, gain in
                CGPoint(
                    x: rect.minX + rect.width * CGFloat(index) / CGFloat(gains.count - 1),
                    y: rect.maxY - 11
                        - (rect.height - 22) * CGFloat((gain - range.lowerBound) / (range.upperBound - range.lowerBound)))
            }
            var path = Path()
            path.move(to: points[0])
            for i in 1..<points.count {
                let previous = points[i - 1]
                let point = points[i]
                let middle = (previous.x + point.x) / 2
                path.addCurve(
                    to: point, control1: CGPoint(x: middle, y: previous.y), control2: CGPoint(x: middle, y: point.y))
            }
            return path
        }
    }

    extension Equaliser.Preset {
        var title: String {
            switch self {
            case .flat: String(localized: "Flat", bundle: .module, comment: "Equaliser preset.")
            case .bassBooster: String(localized: "Bass Booster", bundle: .module, comment: "Equaliser preset.")
            case .bassReducer: String(localized: "Bass Reducer", bundle: .module, comment: "Equaliser preset.")
            case .trebleBooster: String(localized: "Treble Booster", bundle: .module, comment: "Equaliser preset.")
            case .trebleReducer: String(localized: "Treble Reducer", bundle: .module, comment: "Equaliser preset.")
            case .vocalBooster: String(localized: "Vocal Booster", bundle: .module, comment: "Equaliser preset.")
            case .spokenWord: String(localized: "Spoken Word", bundle: .module, comment: "Equaliser preset.")
            case .acoustic: String(localized: "Acoustic", bundle: .module, comment: "Equaliser preset.")
            case .electronic: String(localized: "Electronic", bundle: .module, comment: "Equaliser preset.")
            case .hipHop: String(localized: "Hip-Hop", bundle: .module, comment: "Equaliser preset.")
            case .pop: String(localized: "Pop", bundle: .module, comment: "Equaliser preset.")
            case .rock: String(localized: "Rock", bundle: .module, comment: "Equaliser preset.")
            case .loudness: String(localized: "Loudness", bundle: .module, comment: "Equaliser preset.")
            }
        }
    }

#endif
