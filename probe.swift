import AppIntents
#if canImport(AppIntents, _version: 27.3)
#warning("version 27.3 reached")
#endif
#if compiler(>=6.4)
#warning("compiler 6.4 reached")
#endif
#if compiler(>=6.4.3)
#warning("compiler 6.4.3 reached")
#endif

#if canImport(AppIntents, _version: 27.3)
@AppIntent(.tool)
#endif
public struct ProbeIntent: AppIntent {
    public static let title: LocalizedStringResource = "Probe"
    public static let description = IntentDescription("Does a thing.")
    @Parameter(title: "Length") public var minutes: Measurement<UnitDuration>
    @Parameter(title: "Speed", inclusiveRange: (0.5, 3.0)) public var speed: Double
    public init() {}
    public func perform() async throws -> some IntentResult & ReturnsValue<String?> & ProvidesDialog {
        .result(value: "a", dialog: "ok")
    }
}
#if canImport(AppIntents, _version: 27.3)
@AppIntent(.tool)
#endif
public struct ProbeAudioIntent: AudioPlaybackIntent {
    public static let title: LocalizedStringResource = "Probe"
    public init() {}
    public func perform() async throws -> some IntentResult { .result() }
}
