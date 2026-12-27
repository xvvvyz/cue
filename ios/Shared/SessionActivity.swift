import ActivityKit
import AppIntents
import Foundation

/// A workout on the lock screen and in the Dynamic Island.
struct SessionActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// "Bench Press", or the step of a run.
        var title: String
        /// "Set 3 of 5, 165 lb", or the pace.
        var line: String
        /// A run's distance, with its unit. Nobody knows it on a treadmill.
        var distance: String?
        /// Counts down to the end of a set that is held for time.
        var holdEnds: Date?
        /// Counts down to the end of a rest, which may be the one after that.
        var restEnds: Date?
        /// Counts up from here while a run is moving; nil while it is paused.
        var runningSince: Date?
        /// The time to show while nothing counts.
        var frozen: String?
        /// How much of the workout is done, from 0 to 1.
        var progress: Double?
        /// What the button for the next set says. Nil when there is none left.
        var button: String?
        var isPaused = false

        /// When what is shown stops being true. The system draws it again then, with the app asleep.
        var changes: Date? { [holdEnds, restEnds].compactMap(\.self).filter { $0 > .now }.min() }
        var isHolding: Bool { holdEnds.map { $0 > .now } ?? false }
        var isResting: Bool { !isHolding && restEnds.map { $0 > .now } ?? false }
    }
    var kind: String
    var isRun: Bool { kind == "run" }
    var symbol: String { isRun ? "figure.run" : "dumbbell.fill" }
}

/// A button on the lock screen during a workout. It runs in the app, without opening it.
struct SessionIntent: LiveActivityIntent {
    enum Move: String { case log, more, pause, resume }

    static let title: LocalizedStringResource = "Workout"
    static let isDiscoverable = false
    /// Set by the app.
    @MainActor static var act: ((Move) async -> Void)?

    @Parameter(title: "Move") var move: String

    init() {}
    init(_ move: Move) { self.move = move.rawValue }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let move = Move(rawValue: move) { await Self.act?(move) }
        return .result()
    }
}
