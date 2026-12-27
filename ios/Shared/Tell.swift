import AppIntents

/// Opens the box to say something in, from Control Center, the lock screen, the Action button or Siri.
struct TellIntent: AppIntent {
    static let title: LocalizedStringResource = "Tell Cue something"
    static let supportedModes: IntentModes = .foreground(.immediate)
    /// Set by the app, which is where this runs.
    @MainActor static var open: (() -> Void)?

    @MainActor
    func perform() async throws -> some IntentResult {
        Self.open?()
        return .result()
    }
}

extension String {
    /// The symbol for telling Cue something, wherever that is. A bubble is Cue saying something.
    static let tell = "square.and.pencil"
}
