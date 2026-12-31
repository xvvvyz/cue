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
        /// The sets before those, which are none of the weight moved. Not known for older workouts.
        var warmups: [LiftSet]?
        /// When each of them was done, in epoch milliseconds, where that was kept.
        var at: [Double?]?
        var warmAt: [Double?]?
        /// As the program has it, for what it still knows.
        var equipment: String?
        var timed: Bool?

        /// One set, and when it was done where that was kept.
        struct Done { var set: LiftSet; var at: Double? }
        var workSets: [Done] { reps.indices.map { Done(set: LiftSet(weight: load($0), reps: reps[$0]), at: Self.time($0, in: at)) } }
        var warmSets: [Done] { (warmups ?? []).enumerated().map { Done(set: $1, at: Self.time($0, in: warmAt)) } }
        private static func time(_ i: Int, in times: [Double?]?) -> Double? { times.flatMap { $0.indices.contains(i) ? $0[i] : nil } }

        var isTimed: Bool { timed == true }
        var hasWeight: Bool { top > 0 || equipment != "bodyweight" }
        func load(_ set: Int) -> Double { weights.flatMap { $0.indices.contains(set) ? $0[set] : nil } ?? weight }
        /// The heaviest set that was done.
        var top: Double { reps.indices.filter { reps[$0] > 0 }.map(load).max() ?? weight }
        var moved: Double { LiftItem.moved(reps, load, timed: isTimed, equipment: equipment) }
        var line: String {
            let sets = LiftItem.line(reps, timed: isTimed)
            guard let n = warmups?.count, n > 0 else { return sets }
            return sets + " · " + Format.count(n, "1 warm-up", "\(n) warm-ups")
        }

        /// With other sets than were kept. The working weight is that of the heaviest one, unless it was not before.
        func corrected(warmups: [Done], sets: [Done]) -> Entry {
            var new = self
            let warm = warmups.filter { $0.set.reps > 0 }, loads = sets.map(\.set.weight)
            if !warm.isEmpty || self.warmups != nil { new.warmups = warm.map(\.set) }
            new.reps = sets.map(\.set.reps)
            if weights != nil || Set(loads).count > 1 { new.weights = loads }
            if weights == nil || weights?.max() == weight { new.weight = loads.max() ?? weight }
            if at != nil { new.at = sets.map(\.at) }
            if warmAt != nil { new.warmAt = warm.map(\.at) }
            return new
        }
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
    var amount: (value: String, name: String) { moved > 0 ? (Format.amount(Int(moved).formatted(), unit), String(localized: "lifted")) : (reps.formatted(), String(localized: "reps")) }

    /// As it is sent, to be put right.
    var result: LiftResult {
        LiftResult(startedAt: startedAt, endedAt: endedAt, exercises: exercises.map { .init(name: $0.name, weight: $0.weight, target: $0.target, reps: $0.reps, weights: $0.weights, warmups: $0.warmups, at: $0.at, warmAt: $0.warmAt) }, deload: deload)
    }

    /// Every set, to find on the heart rate of the workout.
    var marks: [Pulse.Mark] {
        exercises.flatMap { e -> [Pulse.Mark] in
            func marks(_ times: [Double?]?, isMinor: Bool, _ name: (Int) -> LocalizedStringResource) -> [Pulse.Mark] {
                (times ?? []).enumerated().compactMap { i, at in at.map { .init(seconds: ($0 - startedAt) / 1000, name: "\(e.name), \(String(localized: name(i + 1)))", group: e.name, isMinor: isMinor) } }
            }
            return marks(e.warmAt, isMinor: true) { "warm-up \($0)" } + marks(e.at, isMinor: false) { "set \($0)" }
        }
        .sorted { $0.seconds < $1.seconds }
    }

    /// Weight times reps. A dumbbell's weight is that of one, and there are two.
    static func moved(_ reps: [Int], _ load: (Int) -> Double, timed: Bool, equipment: String?) -> Double {
        timed ? 0 : reps.indices.reduce(0) { $0 + load($1) * Double(reps[$1]) } * (equipment == "dumbbell" ? 2 : 1)
    }

    /// "5×5", or "5, 5, 4" with some missed.
    static func line(_ reps: [Int], timed: Bool) -> String {
        let did = reps.filter { $0 > 0 }
        guard let first = did.first else { return String(localized: "Not done") }
        return (did.count == reps.count && Set(did).count == 1 ? "\(did.count)×\(first)" : did.map(String.init).joined(separator: ", ")) + (timed ? "s" : "")
    }
}

/// Every one of them, the latest first.
struct Lifts: Codable, Equatable {
    var lifts: [LiftItem]
}
