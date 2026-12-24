import Foundation

/// What there is to be proud of, as the server works it out. It has every best so far, so a
/// record shows the moment it is set, with or without a connection.
struct Rewards: Codable, Equatable {
    struct Day: Codable, Equatable, Identifiable {
        var day: String
        /// Kept, missed, off (sick, away, nothing planned), or open: today, until it is kept.
        var state: String
        var id: String { day }
    }
    struct Streak: Codable, Equatable { var days: Int; var best: Int; var week: [Day] }
    struct Week: Codable, Equatable, Identifiable { var day: String; var minutes: Double; var id: String { day } }
    struct ThisWeek: Codable, Equatable { var workouts: Int; var left: Int; var lifted: Double; var meters: Double }
    struct Best: Codable, Equatable, Identifiable { var name: String; var weight: Double; var reps: Int; var timed: Bool; var day: String; var id: String { name } }
    struct Medal: Codable, Equatable, Identifiable, Hashable {
        var id: String
        var kind: String
        /// What is on it: "50".
        var value: String
        var name: String
        /// Under it, where the number on it need not be said again.
        var label: String?
        /// When it was earned. Until then, `share` is how much of it is done.
        var day: String?
        var share: Double
    }
    var streak: Streak
    var weeks: [Week]
    var week: ThisWeek
    /// The most weight moved in one workout.
    var most: Double
    var lifts: [Best]
    var records: [Running.Record]
    var longest: Running.Longest?
    /// The routes of the runs that hold a record, by run, in a square of 100.
    var routes: [String: [[Double]]]?
    /// The next few, closest first, then the earned ones, latest first.
    var medals: [Medal]

    var earned: [Medal] { medals.filter { $0.day != nil } }
}

extension Rewards.Best {
    /// "225 lb × 5", "12 reps", or "45 s".
    func line(_ unit: String) -> String {
        timed ? "\(reps) s" : weight > 0 ? "\(Format.number(weight)) \(unit) × \(reps)" : Format.reps(reps)
    }
}

/// A lift that beat the best there was, and what that was.
struct LiftRecord: Equatable, Identifiable {
    var new: Rewards.Best
    var old: Rewards.Best
    /// "up 5 lb".
    var gain: String
    var unit: String
    var id: String { new.name }

    /// Nil unless it is one.
    init?(_ e: LiftSession.Entry, over old: Rewards.Best?, unit: String, day: String) {
        guard let old, let gain = e.gain(over: old, unit: unit) else { return nil }
        new = Rewards.Best(name: e.plan.name, weight: e.best.weight, reps: e.best.reps, timed: e.plan.timed, day: day)
        self.old = old
        self.gain = gain
        self.unit = unit
    }
}

// MARK: - A workout

extension LiftSession.Entry {
    /// The best set: the heaviest, and of those the one with the most reps or seconds.
    var best: (weight: Double, reps: Int) {
        sets.indices.map { (load($0), sets[$0] ?? 0) }.filter { $0.1 > 0 }.max { $0 < $1 } ?? (weight, 0)
    }
    var top: Int { best.reps }
    var isFull: Bool { sets.indices.allSatisfy { (sets[$0] ?? 0) >= least($0) } }
    /// Of each set, none for one not done.
    var reps: [Int] { sets.map { $0 ?? 0 } }
    var moved: Double { LiftItem.moved(reps, load, timed: plan.timed, equipment: plan.equipment) }

    /// "Up 5 lb" or "1 more rep", once this beats the best there was. Nil the first time a lift is done.
    func gain(over old: Rewards.Best?, unit: String) -> String? {
        guard let old, top > 0 else { return nil }
        let more = best.weight - old.weight
        if more > 0.01 { return String(localized: "up \(Format.number(more)) \(unit)") }
        guard abs(more) <= 0.01, top > old.reps else { return nil }
        let reps = top - old.reps
        return plan.timed ? String(localized: "\(reps) s longer") : Format.count(reps, "1 more rep", "\(reps) more reps")
    }
}

/// What a workout came to, for its last page.
struct LiftReport: Equatable {
    struct Row: Equatable {
        var name: String
        var weight: Double
        /// "5×5", or "5, 5, 4" with some missed.
        var sets: String
        var gain: String?
    }
    var title: String
    var moved: Double
    var sets: Int
    var reps: Int
    var seconds: Double
    var unit: String
    var rows: [Row]

    init(_ s: LiftSession, rewards: Rewards?, isTired: Bool = false, now: Date = Date()) {
        let done = s.entries.filter { $0.top > 0 }
        unit = s.unit
        seconds = now.timeIntervalSince(s.startedAt)
        sets = done.reduce(0) { $0 + $1.reps.count { $0 > 0 } }
        reps = done.filter { !$0.plan.timed }.reduce(0) { $0 + $1.reps.reduce(0, +) }
        moved = done.reduce(0) { $0 + $1.moved }
        rows = done.map { e in
            Row(
                name: e.plan.name, weight: e.best.weight, sets: LiftItem.line(e.reps, timed: e.plan.timed),
                gain: s.isDeload ? nil : e.gain(over: rewards?.lifts.first { $0.name == e.plan.name }, unit: s.unit)
            )
        }
        let records = rows.count { $0.gain != nil }
        title = if records > 0 { Format.count(records, "New record", "\(records) new records") }
            else if !s.isDeload, let most = rewards?.most, most > 0, moved > most { String(localized: "Your biggest workout yet") }
            else if isTired { String(localized: "You showed up tired") }
            else if s.isDeload { String(localized: "Deload done") }
            else if s.entries.allSatisfy(\.isFull) { String(localized: "Every rep done") }
            else { String(localized: "Workout done") }
    }
}

// MARK: - A run

/// What was special about a run, against all the ones before it.
struct RunHonors: Equatable {
    /// "Fastest 5K yet". Nil for a run like many others.
    var title: String?
    /// The distances it holds the record of.
    var keys: Set<String> = []

    private static let firsts: [String: LocalizedStringResource] = ["5k": "First 5K", "10k": "First 10K", "half": "First half marathon", "marathon": "First marathon"]
    private static let fastests: [String: LocalizedStringResource] = [
        "400m": "Fastest 400 m yet", "1k": "Fastest kilometer yet", "1mi": "Fastest mile yet", "5k": "Fastest 5K yet", "10k": "Fastest 10K yet", "half": "Fastest half marathon yet", "marathon": "Fastest marathon yet",
    ]

    init(meters: Double, efforts: [String: Double], before r: Rewards?) {
        // The first one ever has nothing to be compared with.
        guard let r, let longest = r.longest else { return }
        let best = Dictionary(r.records.map { ($0.key, $0.seconds) }) { a, _ in a }
        keys = Set(efforts.filter { e in best[e.key].map { e.value < $0 } ?? false }.map(\.key))
        let far = RunStats.distances.filter { $0.meters >= 5000 }
        let fastest = RunStats.distances.last { keys.contains($0.key) }
        if let first = far.last(where: { meters >= $0.meters && longest.meters < $0.meters }) { title = String(localized: Self.firsts[first.key]!) }
        else if meters > longest.meters + 50, (fastest?.meters ?? 0) < 5000 { title = String(localized: "Longest run yet") }
        else if let fastest { title = String(localized: Self.fastests[fastest.key]!) }
    }

    /// For one from the past: what it still holds.
    init(id: String, now r: Rewards?) { keys = Set((r?.records ?? []).filter { $0.id == id }.map(\.key)) }
}
