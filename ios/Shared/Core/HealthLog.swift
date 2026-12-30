import Foundation

/// What Apple Health has, as it is sent to the server. All of the last month each time, so there is
/// little to keep track of; the server takes in what it does not have. The years before go once.
struct HealthLog: Codable, Equatable {
    struct Night: Codable, Equatable {
        var bedAt: Double
        var wokeAt: Double
        var minutes: Double
        var hrv: Double?
    }
    struct Day: Codable, Equatable {
        var day: String
        var restingHr: Double?
        var steps: Double?
    }
    struct Weight: Codable, Equatable {
        var at: Double
        var kg: Double
    }
    struct Run: Codable, Equatable {
        var id: String
        var startedAt: Double
        var endedAt: Double
        var meters: Double
        var seconds: Double
        var hr: Double?
        var kcal: Double?
        var climb: Double?
        /// It was indoors.
        var treadmill: Bool?
    }
    /// Anything but a run. What was lifted in it Health does not know.
    struct Workout: Codable, Equatable {
        var id: String
        var type: String
        var name: String
        var startedAt: Double
        var endedAt: Double
        var seconds: Double
        var meters: Double?
        var hr: Double?
        var kcal: Double?
    }

    var nights: [Night] = []
    var days: [Day] = []
    var weights: [Weight] = []
    var runs: [Run] = []
    var workouts: [Workout] = []
}

/// Puts stretches of sleep together into nights.
enum Nights {
    /// Two apps may have recorded the same night, so what overlaps counts once. Naps are left out.
    static func from(asleep: [DateInterval], hrv: [(at: Date, ms: Double)] = [], calendar: Calendar = .days) -> [HealthLog.Night] {
        var stretches: [DateInterval] = []
        for next in asleep.sorted(by: { $0.start < $1.start }) {
            if let last = stretches.last, next.start <= last.end {
                stretches[stretches.count - 1].end = max(last.end, next.end)
            } else {
                stretches.append(next)
            }
        }
        var sleeps: [[DateInterval]] = []
        for next in stretches {
            // Up for less than two hours is still the same night.
            if let last = sleeps.last?.last, next.start.timeIntervalSince(last.end) < 2 * 3600 {
                sleeps[sleeps.count - 1].append(next)
            } else {
                sleeps.append([next])
            }
        }
        func length(_ sleep: [DateInterval]) -> Double { sleep.reduce(0) { $0 + $1.duration } }
        return Dictionary(grouping: sleeps.filter { length($0) >= 3 * 3600 }) { Moment.name($0.last!.end, calendar) }
            .values.map { $0.max { length($0) < length($1) }! }
            .map { sleep in
                let start = sleep.first!.start, end = sleep.last!.end
                let during = hrv.filter { $0.at >= start && $0.at <= end }.map(\.ms)
                return HealthLog.Night(
                    bedAt: start.epoch, wokeAt: end.epoch,
                    minutes: (length(sleep) / 60).rounded(), hrv: during.isEmpty ? nil : during.reduce(0, +) / Double(during.count)
                )
            }
            .sorted { $0.wokeAt < $1.wokeAt }
    }
}
