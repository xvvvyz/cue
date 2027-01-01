import Foundation

// What the server sends. One snapshot holds everything the app shows, so it can
// be kept on disk and used without a connection.

struct Snapshot: Codable, Equatable {
    var day: String
    var ready: Bool
    var busy: Busy?
    var error: String?
    var reply: Reply?
    var targets: Macros?
    /// Bedtime, in minutes.
    var bed: Int?
    /// What the watch says about today.
    var health: Health?
    var tasks: [CueTask]
    var kitchen: [Stock]
    var trends: Trends?
    var profile: Profile?
    var program: Program?
    var plan: PlanInfo?
    var rewards: Rewards?
    var trips: [Trip]?
    /// Those still to be run, soonest first, with the training up to each.
    var races: [Race]?
    /// The weights they want to lift one day.
    var liftGoals: [LiftGoal]?
    /// Waking time today, in minutes: later or earlier than usual after a flight.
    var wake: Int?
    /// The easy week that is on or coming.
    var deload: Span?
    var cycle: Cycle?
    var revision: String?

    var news: News? { reply.map { News(id: $0.id, text: $0.text) } ?? error.map { News(id: $0, text: $0, isError: true) } }
}

struct Span: Codable, Equatable {
    var from: String
    var to: String
}

struct Race: Codable, Equatable, Identifiable {
    /// Seven days that end on the weekday of the race.
    struct Week: Codable, Equatable {
        var to: String
        var phase: String
        /// The long run, in metres. None in the week of the race.
        var long: Double
    }
    var id: String
    var name: String
    var day: String
    /// Minutes after midnight.
    var start: Int
    var meters: Double
    /// Seconds to finish in.
    var target: Double?
    /// False while the day is a guess, from "in July".
    var sure: Bool
    /// From the server: the weeks up to it, and what they come to.
    var weeks: [Week]?
    var line: String?
}

/// A weight they want to lift one day, for so many reps.
struct LiftGoal: Codable, Equatable, Identifiable {
    /// The exercise. There is one goal for each.
    var name: String
    var weight: Double
    var reps: Int
    var unit: String
    /// From the server: what they could lift now for as many reps, what that was each time, and the days it still takes.
    var now: Double?
    var points: [Point]?
    var days: Int?
    var isDone: Bool?
    /// Whether the program has the exercise at all.
    var isPlanned: Bool?
    var id: String { name }

    /// What the server takes for one.
    var isPossible: Bool { weight > 0 && weight <= 2000 && (1...30).contains(reps) }

    /// Where they are.
    var standing: String {
        guard isDone != true else { return String(localized: "You did it") }
        return now.map { String(localized: "Now about \(Format.amount($0.rounded(), unit))") } ?? String(localized: "Do it once to see how near you are")
    }

    /// How long it still takes, once that can be told.
    var time: String? {
        guard isDone != true, let days else { return nil }
        let weeks = max(1, Int((Double(days) / 7).rounded()))
        return days == 0 ? String(localized: "Ready to try") : Format.count(weeks, "About 1 week at this pace", "About \(weeks) weeks at this pace")
    }
}

/// What they are working toward, and the days a week they have for it.
struct Goals: Codable, Equatable {
    var goal: String
    var races: [Race]
    var lifts: [LiftGoal]?
    var liftsPerWeek: Int
    var runsPerWeek: Int
    var weeklyRunKm: Double?

    /// To start from when there is nothing to go by.
    static func standard(for parts: [Part]) -> Goals {
        Goals(goal: "recomp", races: [], liftsPerWeek: parts.contains(.lift) ? 3 : 0, runsPerWeek: parts.contains(.run) ? 3 : 0)
    }
}

struct Trip: Codable, Equatable, Identifiable {
    var id: String
    var place: String
    /// The day of setting off, and the day of getting home.
    var leave: String
    var back: String
    var gym: String
    var kitchen: Bool
    var forWork: Bool
    var notes: String
}

struct Busy: Codable, Equatable {
    var kind: String
    var since: Double
    /// What it is doing: read, search, write or check, and on what.
    var step: String?
    var note: String?
    /// Seconds planning took last time.
    var usual: Double?
    /// Setting up without food, which is the part that takes minutes.
    var brief: Bool?

    var isPlanning: Bool { kind == "plan" || kind == "setup" }

    /// How many of the steps of planning are behind it.
    var stage: Int { ["read", "search", "write", "check"].firstIndex(of: step ?? "") ?? (kind == "setup" ? 0 : 1) }

    /// How far along it is by the clock, from 0 to 1. It slows down rather than claim to be done.
    func progress(at now: Double) -> Double {
        let t = max(0, now - since) / 1000 / max(30, usual ?? 240)
        return t < 0.8 ? t : 0.8 + 0.16 * (1 - exp(-(t - 0.8) * 2))
    }

    var title: String {
        switch kind {
        case "say": String(localized: "Thinking")
        case "receipt": String(localized: "Reading your receipt")
        default: String(localized: "Planning your food")
        }
    }
}

/// What there is to tell them: an answer, or what went wrong.
struct News: Equatable, Identifiable {
    var id: String
    var text: String
    var isError = false
}

struct Reply: Codable, Equatable, Identifiable {
    var id: String
    var text: String
    var at: Double
}

struct Health: Codable, Equatable {
    struct Readiness: Codable, Equatable {
        var level: String
        var line: String
    }
    var sleepMinutes: Double?
    var steps: Double?
    var readiness: Readiness?
}

struct Macros: Codable, Equatable {
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double

    static let zero = Macros(kcal: 0, protein: 0, carbs: 0, fat: 0)

    static func + (a: Macros, b: Macros) -> Macros {
        Macros(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat)
    }
}

struct Point: Codable, Equatable, Identifiable {
    var day: String
    var value: Double
    var id: String { day }
}

struct Trends: Codable, Equatable {
    struct Lift: Codable, Equatable, Identifiable {
        var name: String
        var weight: Double
        var points: [Point]
        var id: String { name }
    }
    var weight: [Point]
    var sleep: [Point]
    var run: [Point]
    var lifts: [Lift]
}

extension [Trends.Lift] {
    /// All of them added up, as each was by then, from the day there is something of every one.
    var together: [Point] {
        let from = compactMap { $0.points.first?.day }.max() ?? ""
        return Set(flatMap { $0.points.map(\.day) }).filter { $0 >= from }.sorted().map { day in
            Point(day: day, value: reduce(0) { $0 + ($1.points.last { $0.day <= day }?.value ?? 0) })
        }
    }
}

struct PlanInfo: Codable, Equatable {
    struct Store: Codable, Equatable {
        var name: String
        var address: String
        var why: String
    }
    var store: Store
    var end: String
}

struct Stock: Codable, Equatable, Identifiable {
    var key: String
    var name: String
    /// Grams, or servings of something cooked.
    var amount: Double
    var location: String
    var expires: String?
    var product: String?
    var packGrams: Double?
    var packLabel: String?
    var id: String { key }
    var isPortion: Bool { key.hasPrefix("portion:") }
}

/// What Cue can be used for, each without the others.
enum Part: String, Codable, CaseIterable, Identifiable {
    case food, lift, run, sleep
    var id: Self { self }

    var name: LocalizedStringResource {
        switch self {
        case .food: "Food"
        case .lift: "Lifting"
        case .run: "Running"
        case .sleep: "Sleep"
        }
    }

    var about: LocalizedStringResource {
        switch self {
        case .food: "Meals, groceries and cooking"
        case .lift: "Every set, rep and weight"
        case .run: "Every run, up to race day"
        case .sleep: "Wake, stretch and wind down"
        }
    }

    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .lift: "dumbbell.fill"
        case .run: "figure.run"
        case .sleep: "moon.fill"
        }
    }
}

struct Profile: Codable, Equatable {
    struct Work: Codable, Equatable {
        var days: [Int]
        var start: Int
        var end: Int
    }
    var units: String
    var goal: String
    var wake: Int
    var sleepNeed: Int
    var train: String
    var work: Work?
    var liftsPerWeek: Int
    var runsPerWeek: Int
    var shopDay: Int
    var weightKg: Double
    var zip: String
    var food: String
    var kitchen: String
    var notes: [String]
    /// What they do not use Cue for, out of food and sleep.
    var off: [Part]?
    /// Days a week of exercise that Cue does not plan.
    var exerciseDays: Int?
    var sex: String?
    var birthYear: Int?
    var heightCm: Double?

    /// Lifting and running are off at no days a week.
    func plans(_ part: Part) -> Bool {
        switch part {
        case .lift: liftsPerWeek > 0
        case .run: runsPerWeek > 0
        case .food, .sleep: off?.contains(part) != true
        }
    }
    var trains: Bool { plans(.lift) || plans(.run) }
    var isImperial: Bool { units == "imperial" }
}

/// One working set, where they are not all alike.
struct WorkSet: Codable, Equatable {
    /// Of the working weight.
    var percent: Double
    var reps: Int
    /// That many or more: as many as you can.
    var plus: Bool?
    /// Seconds to rest after it, where that is not the usual.
    var rest: Int?
    /// Exactly what it is done with, where they chose it for the day.
    var weight: Double?

    /// "5", or "5+" for as many as you can.
    fileprivate var said: String { "\(reps)" + (plus == true ? "+" : "") }
}

/// The sets of an exercise, in the program or on the day.
protocol SetScheme {
    var sets: Int { get }
    var reps: Int { get }
    var repsMax: Int? { get }
    var timed: Bool { get }
    var work: [WorkSet]? { get }
}

extension SetScheme {
    /// "5×5", "3×8–12", "3×60s", "12, 10, 8, 6", or "1×5, 3×8".
    var scheme: String {
        guard let work, !work.isEmpty else { return "\(sets)×\(reps)" + (repsMax.map { "–\($0)" } ?? "") + (timed ? "s" : "") }
        var groups: [(count: Int, reps: String)] = []
        for set in work {
            if groups.last?.reps == set.said { groups[groups.count - 1].count += 1 } else { groups.append((1, set.said)) }
        }
        let isMixed = groups.contains { $0.count > 1 }
        return groups.map { isMixed ? "\($0.count)×\($0.reps)" : $0.reps }.joined(separator: ", ") + (timed ? "s" : "")
    }
}

struct Exercise: Codable, Equatable, SetScheme {
    var name: String
    var equipment: String
    var sets: Int
    var reps: Int
    var repsMax: Int?
    var timed: Bool
    var rest: Int
    var work: [WorkSet]?
    /// False on a day that leaves the working weight as it is.
    var raises: Bool?
}

struct Program: Codable, Equatable {
    struct Workout: Codable, Equatable {
        var name: String
        var exercises: [Exercise]
    }
    struct Lift: Codable, Equatable {
        var weight: Double
        var increment: Double
    }
    var name: String
    var unit: String
    var bar: Double
    var workouts: [Workout]
    var lifts: [String: Lift]
    var next: Int
    var deloadEvery: Int?
    var gear: Gear?
    var warmup: [Rack.Warmup]?

    var rack: Rack { Rack(bar: bar, unit: unit, gear: gear, warmup: warmup) }
    func exercise(_ name: String) -> Exercise? { workouts.flatMap(\.exercises).first { $0.name == name } }
}

// MARK: - Tasks

struct Item: Codable, Equatable, Hashable {
    var name: String
    var amount: String

    /// Where it is kept which of the two they want.
    static let byWeightKey = "byWeight"
    /// "1⅔ cups · 235 g" as one of the two: as it is measured in a kitchen, or what that weighs.
    func shown(byWeight: Bool) -> Item {
        guard let gap = amount.range(of: " · ", options: .backwards) else { return self }
        return Item(name: name, amount: String(byWeight ? amount[gap.upperBound...] : amount[..<gap.lowerBound]))
    }
    var hasBoth: Bool { shown(byWeight: true) != shown(byWeight: false) }
}

struct MealDetail: Codable, Equatable {
    var slot: String
    var macros: Macros
    var items: [Item]
    var steps: [String]
    /// Something to order, not to make.
    var out: Bool?
}

struct PrepDetail: Codable, Equatable {
    var items: [Item]
    var steps: [String]
    var storage: String
}

struct ShopDetail: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var food: String
        var name: String
        var product: String
        var packs: Int
        var packLabel: String
        var price: Double?
        var section: String
        /// In season near them.
        var season: Bool?
        var id: String { food }
    }
    struct Market: Codable, Equatable {
        var name: String
        var address: String
        var when: String
    }
    var store: String
    var address: String
    var why: String
    var total: Double
    var items: [Entry]
    /// For who likes to go: everything is at the store too.
    var market: Market?

    /// The parts of a store, in the order it is walked: fresh first, frozen last. From the server they are always in English.
    private static let walk: [(section: String, name: LocalizedStringResource)] = [
        ("Produce", "Produce"), ("Bakery", "Bakery"), ("Meat", "Meat"), ("Seafood", "Seafood"), ("Dairy", "Dairy"), ("Pantry", "Pantry"), ("Spices", "Spices"), ("Frozen", "Frozen"),
    ]

    var sections: [(name: String, items: [Entry])] {
        func rank(_ s: String) -> Int { Self.walk.firstIndex { s.localizedCaseInsensitiveContains($0.section) } ?? 5 }
        return Dictionary(grouping: items, by: \.section)
            .sorted { (rank($0.key), $0.key) < (rank($1.key), $1.key) }
            .map { section, items in (Self.walk.first { $0.section == section }.map { String(localized: $0.name) } ?? section, items) }
    }
}

struct LiftSet: Codable, Hashable {
    var weight: Double
    var reps: Int

    /// What the server takes for one.
    var isPossible: Bool { weight <= 2000 && reps <= 7200 }
}

struct LiftDetail: Codable, Equatable {
    struct Entry: Codable, Equatable, SetScheme {
        var name: String
        var equipment: String
        var sets: Int
        var reps: Int
        var repsMax: Int?
        var timed: Bool
        var rest: Int
        var weight: Double
        var warmups: [LiftSet]
        var note: String
        var work: [WorkSet]?

        /// Weight that can be changed, or none that matters.
        var hasWeight: Bool { weight > 0 || equipment != "bodyweight" }

        /// What each set is done with, for a working weight. Nil when it is the same for all of them.
        func loads(at weight: Double, _ rack: Rack) -> [Double]? {
            guard let work, weight > 0, work.contains(where: { $0.percent != 100 }) else { return nil }
            return work.map { ($0.weight.flatMap { weight == self.weight ? $0 : nil }) ?? rack.load(weight, percent: $0.percent, equipment) }
        }

        /// Every set with what it is done with.
        func each(_ rack: Rack) -> [LiftSet] {
            let loads = loads(at: weight, rack)
            return (0..<(work?.count ?? sets)).map { LiftSet(weight: loads?[$0] ?? weight, reps: work?[$0].reps ?? reps) }
        }
    }
    var workout: String
    var unit: String
    var exercises: [Entry]
    /// Lighter on purpose.
    var deload: Bool?
    /// As it was, where they changed it for the day.
    var planned: [Entry]?

    /// "5×5  225lb", by the heaviest set.
    func amount(_ e: Entry) -> String {
        guard let most = e.each(.standard(unit)).map(\.weight).max(), most > 0 else { return e.scheme }
        return "\(e.scheme)  \(Format.amount(most, unit))"
    }
}

/// What a treadmill is set to, in km/h and percent.
struct Belt: Codable, Equatable {
    /// What it is for. The parts of a run with the same one change together.
    var of: String
    var speed: Double
    var incline: Double

    /// Metres a second.
    var pace: Double { speed / 3.6 }
    func isSet(like other: Belt?) -> Bool { other?.speed == speed && other?.incline == incline }

    /// One press of the button, which is a tenth in the unit it counts in, or half a percent.
    func faster(_ by: Double, imperial: Bool) -> Belt {
        let unit = Format.unitMeters(imperial) / 1000
        return Belt(of: of, speed: min(25, max(0.5, ((speed / unit * 10).rounded() + by) / 10)) * unit, incline: incline)
    }
    func steeper(_ by: Double) -> Belt { Belt(of: of, speed: speed, incline: min(15, max(0, incline + by / 2))) }
}

/// For how long it was set to that.
struct Lap: Codable, Equatable {
    var of: String
    var speed: Double
    var incline: Double
    var seconds: Double
}

struct RunDetail: Codable, Equatable {
    struct Step: Codable, Equatable {
        var kind: String
        var label: String
        var seconds: Double?
        var meters: Double?
        var cue: String
        /// For when it is run on a treadmill.
        var belt: Belt?

        /// Seconds it takes, where that is known before.
        var time: Double? { seconds ?? belt.flatMap { b in meters.map { $0 / b.pace } } }
    }
    var run: String
    var meters: Double
    var steps: [Step]
    /// They run on one these days.
    var treadmill: Bool?
    /// As it was, where they changed it for the day.
    var planned: [Step]?

    /// Every part says what to set a treadmill to.
    var hasBelt: Bool { !steps.isEmpty && steps.allSatisfy { ($0.belt?.speed ?? 0) > 0 } }
}

struct StretchDetail: Codable, Equatable {
    struct Hold: Codable, Equatable {
        var name: String
        var cue: String
        var seconds: Int
        var sides: Bool
    }
    var holds: [Hold]
    /// As it was, where they changed it for the day.
    var planned: [Hold]?
}

enum Detail: Codable, Equatable {
    case meal(MealDetail)
    case prep(PrepDetail)
    case shop(ShopDetail)
    case lift(LiftDetail)
    case run(RunDetail)
    case stretch(StretchDetail)
    case weigh(last: Double)
    case simple(steps: [String])

    private enum Key: String, CodingKey { case type, steps, last }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        switch try box.decode(String.self, forKey: .type) {
        case "meal": self = .meal(try MealDetail(from: decoder))
        case "prep": self = .prep(try PrepDetail(from: decoder))
        case "shop": self = .shop(try ShopDetail(from: decoder))
        case "lift": self = .lift(try LiftDetail(from: decoder))
        case "run": self = .run(try RunDetail(from: decoder))
        case "stretch": self = .stretch(try StretchDetail(from: decoder))
        case "weigh": self = .weigh(last: try box.decode(Double.self, forKey: .last))
        // A kind from a newer server still shows, as its title and steps.
        default: self = .simple(steps: (try? box.decode([String].self, forKey: .steps)) ?? [])
        }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        switch self {
        case .meal(let d): try box.encode("meal", forKey: .type); try d.encode(to: encoder)
        case .prep(let d): try box.encode("prep", forKey: .type); try d.encode(to: encoder)
        case .shop(let d): try box.encode("shop", forKey: .type); try d.encode(to: encoder)
        case .lift(let d): try box.encode("lift", forKey: .type); try d.encode(to: encoder)
        case .run(let d): try box.encode("run", forKey: .type); try d.encode(to: encoder)
        case .stretch(let d): try box.encode("stretch", forKey: .type); try d.encode(to: encoder)
        case .weigh(let last): try box.encode("weigh", forKey: .type); try box.encode(last, forKey: .last)
        case .simple(let steps): try box.encode("simple", forKey: .type); try box.encode(steps, forKey: .steps)
        }
    }
}

struct CueTask: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case todo, done, skipped }
    var id: String
    var day: String
    /// Minutes after midnight of `day`. Past 1440 is the small hours that follow.
    var minute: Int
    var until: Int
    var minutes: Int
    var kind: String
    var title: String
    var note: String
    var detail: Detail
    var status: Status
    var doneAt: Double?
}
