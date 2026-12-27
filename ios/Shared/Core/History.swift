import Foundation

/// A night, on the day it ended.
struct Night: Codable, Equatable, Identifiable {
    var day: String
    var minutes: Double
    var bedAt: Double?
    var wokeAt: Double?
    var hrv: Double?
    var restingHr: Double?
    var id: String { day }

    /// A moment in minutes from the midnight it woke up after: before that is below zero.
    private func minute(_ at: Double?, _ calendar: Calendar) -> Double? {
        guard let at, let midnight = Moment.date(day: day, calendar: calendar) else { return nil }
        return (at / 1000 - midnight.timeIntervalSince1970) / 60
    }
    func bed(_ calendar: Calendar = .days) -> Double? { minute(bedAt, calendar) }
    func woke(_ calendar: Calendar = .days) -> Double? { minute(wokeAt, calendar) }
}

struct Sleep: Codable, Equatable {
    /// The oldest first.
    var nights: [Night]

    /// Those of the last days, today included.
    func last(_ days: Int, today: String) -> [Night] {
        let from = Moment.day(today, plus: 1 - days) ?? today
        return nights.filter { $0.day >= from && $0.day <= today }
    }
}

extension [Night] {
    /// Of those that say.
    func average(_ value: (Night) -> Double?) -> Double? {
        let all = compactMap(value)
        return all.isEmpty ? nil : all.reduce(0, +) / Double(all.count)
    }
}

/// Everything they did: in Cue, and what a watch or another app recorded.
struct Workouts: Codable, Equatable {
    struct Week: Codable, Equatable { var day: String; var minutes: Double; var count: Int }
    struct Entry: Codable, Equatable, Identifiable {
        var id: String
        var day: String
        /// `lift`, `run`, or what the watch calls it.
        var type: String
        var name: String
        var startedAt: Double
        /// Later than the seconds say when it was paused.
        var endedAt: Double?
        var seconds: Double
        var meters: Double?
        var hr: Double?
        var kcal: Double?
    }
    /// The last twelve, this one included.
    var weeks: [Week]
    /// The latest first.
    var workouts: [Entry]
}

/// Everything that was on the days gone by.
struct History: Codable, Equatable {
    var tasks: [CueTask]

    /// What the phone has of the last days is newer.
    func past(with live: [CueTask], today: String) -> [CueTask] {
        let known = Set(live.map(\.day))
        return (tasks.filter { !known.contains($0.day) }.map(\.inOurTime) + live).filter { $0.day < today }
    }
}

/// By month, for a list that gets long. Those of another year say which.
func byMonth<T>(_ all: [T], today: String, day: (T) -> String) -> [(name: String, items: [T])] {
    var out: [(key: Substring, name: String, items: [T])] = []
    for item in all {
        let on = day(item), key = on.prefix(7)
        if out.last?.key != key {
            let style = Date.FormatStyle(capitalizationContext: .beginningOfSentence), isThisYear = key.prefix(4) == today.prefix(4)
            out.append((key, Moment.date(day: on, minute: 720)?.formatted(isThisYear ? style.month(.wide) : style.month(.wide).year()) ?? String(key), []))
        }
        out[out.count - 1].items.append(item)
    }
    return out.map { ($0.name, $0.items) }
}
