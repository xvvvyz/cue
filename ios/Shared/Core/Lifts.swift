import Foundation

/// A lifting workout on record.
struct LiftItem: Codable, Equatable, Identifiable, Hashable {
    struct Entry: Codable, Equatable, Hashable {
        var name: String
        var weight: Double
        var target: Int
        /// Of each set. For one held for time, seconds.
        var reps: [Int]
        /// What each set was done with, where they differ.
        var weights: [Double]?
        /// As the program has it, for what it still knows.
        var equipment: String?
        var timed: Bool?

        var isTimed: Bool { timed == true }
        func load(_ set: Int) -> Double { weights.flatMap { $0.indices.contains(set) ? $0[set] : nil } ?? weight }
        /// The heaviest set that was done.
        var top: Double { reps.indices.filter { reps[$0] > 0 }.map(load).max() ?? weight }
        var moved: Double { LiftItem.moved(reps, load, timed: isTimed, equipment: equipment) }
        var line: String { LiftItem.line(reps, timed: isTimed) }
    }
    var id: String
    var day: String
    var name: String
    var startedAt: Double
    var endedAt: Double
    var unit: String
    var deload: Bool
    var exercises: [Entry]

    var seconds: Double { (endedAt - startedAt) / 1000 }
    var moved: Double { exercises.reduce(0) { $0 + $1.moved } }
    var sets: Int { exercises.reduce(0) { $0 + $1.reps.count { $0 > 0 } } }
    var reps: Int { exercises.filter { !$0.isTimed }.reduce(0) { $0 + $1.reps.reduce(0, +) } }
    /// What the workout is about: the weight moved, or without any, the reps.
    var amount: (value: String, name: String) { moved > 0 ? (Int(moved).formatted(), "\(unit) lifted") : (reps.formatted(), "reps") }

    /// As it is sent, to be put right.
    var result: LiftResult {
        LiftResult(startedAt: startedAt, endedAt: endedAt, exercises: exercises.map { .init(name: $0.name, weight: $0.weight, target: $0.target, reps: $0.reps, weights: $0.weights) }, deload: deload)
    }

    /// Weight times reps. A dumbbell's weight is that of one, and there are two.
    static func moved(_ reps: [Int], _ load: (Int) -> Double, timed: Bool, equipment: String?) -> Double {
        timed ? 0 : reps.indices.reduce(0) { $0 + load($1) * Double(reps[$1]) } * (equipment == "dumbbell" ? 2 : 1)
    }

    /// "5×5", or "5, 5, 4" with some missed.
    static func line(_ reps: [Int], timed: Bool) -> String {
        let did = reps.filter { $0 > 0 }
        guard let first = did.first else { return "Not done" }
        return (did.count == reps.count && Set(did).count == 1 ? "\(did.count)×\(first)" : did.map(String.init).joined(separator: ", ")) + (timed ? " s" : "")
    }
}

/// Every one of them, the latest first.
struct Lifts: Codable, Equatable {
    var lifts: [LiftItem]

    /// By month, for a list that gets long. Those of another year say which.
    func months(today: String) -> [(name: String, lifts: [LiftItem])] {
        var out: [(key: Substring, name: String, lifts: [LiftItem])] = []
        for lift in lifts {
            let key = lift.day.prefix(7)
            if out.last?.key != key { out.append((key, Moment.date(day: lift.day, minute: 720)?.formatted(key.prefix(4) == today.prefix(4) ? .dateTime.month(.wide) : .dateTime.month(.wide).year()) ?? String(key), [])) }
            out[out.count - 1].lifts.append(lift)
        }
        return out.map { ($0.name, $0.lifts) }
    }
}
