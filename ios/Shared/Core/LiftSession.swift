import Foundation

/// A workout under way. It is saved after every tap, so closing the app loses nothing.
struct LiftSession: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var plan: LiftDetail.Entry
        var weight: Double
        var warmups: [LiftSet]
        /// Warm-up sets done.
        var warmed = 0
        /// Where the rest of the warm-up was left out.
        var skipped: Int?
        /// The warm-up sets that were really done.
        var warm: Int { min(warmed, skipped ?? warmed) }
        /// Reps of each set, nil until it is done.
        var sets: [Int?]
        /// When each set was done, in epoch milliseconds, as far as they have been. Likewise for the warm-up.
        var times: [Double?]?
        var warmTimes: [Double?]?
        /// The weight of each set, where they differ.
        var loads: [Double]?
        var isDone: Bool { !sets.contains { $0 == nil } }
        var next: Int? { sets.firstIndex { $0 == nil } }
        /// Starting on the working sets ends the warm-up, finished or not.
        var isWarming: Bool { warmed < warmups.count && sets.allSatisfy { $0 == nil } }
        /// What is on the bar for the set that is next.
        var loaded: Double { isWarming ? warmups[warmed].weight : next.map(load) ?? loads?.max() ?? weight }
        func load(_ set: Int) -> Double { loads?[set] ?? weight }
        func loaded(_ look: Look?) -> Double { look.map { $0.isWarmup ? warmups[$0.set].weight : load($0.set) } ?? loaded }
        var share: Double {
            let all = warmups.count + sets.count
            let done = (isWarming ? warmed : isStarted ? warmups.count : warmed) + sets.count { $0 != nil }
            return Double(done) / Double(max(1, all))
        }
        var isStarted: Bool { sets.contains { $0 != nil } }
        /// Reps to do, or seconds to hold, in the set that is next.
        var goal: Int { goal(next ?? 0) }
        func goal(_ set: Int) -> Int { plan.work?[set].reps ?? plan.repsMax ?? plan.reps }
        /// Reps that make it a full set.
        func least(_ set: Int) -> Int { plan.work?[set].reps ?? plan.reps }
        /// As many as you can, so how many it was has to be said.
        func isOpen(_ set: Int) -> Bool { plan.work?[set].plus == true && !plan.timed }
        /// Seconds to rest after a set, while there are others to do.
        func rest(after set: Int) -> Int { set < sets.count - 1 ? plan.work?[set].rest ?? plan.rest : plan.rest }
    }
    /// A set that is looked at while another is next, to see what is on the bar for it.
    struct Look: Equatable { var entry: Int; var isWarmup: Bool; var set: Int }
    /// A set held for time: whose it is, and when it is over.
    struct Hold: Codable, Equatable { var entry: Int; var ends: Date }
    var task: String
    var workout: String
    var unit: String
    var startedAt: Date
    var entries: [Entry]
    var current = 0
    var restEnds: Date?
    var hold: Hold?
    var bar: Double
    var gear: Gear?
    var warmup: [Rack.Warmup]?
    var isDeload: Bool
    /// The workout at full weight, while it is made a deload here.
    var full: [Entry]?

    init(task: String, detail: LiftDetail, rack: Rack? = nil, now: Date = Date()) {
        self.task = task
        workout = detail.workout
        unit = detail.unit
        startedAt = now
        let rack = rack ?? .standard(detail.unit)
        bar = rack.bar
        gear = rack.gear
        warmup = rack.warmup
        isDeload = detail.deload ?? false
        entries = detail.exercises.map { Entry(plan: $0, weight: $0.weight, warmups: $0.warmups, sets: Array(repeating: nil, count: $0.sets), loads: $0.loads(at: $0.weight, rack)) }
    }

    var rack: Rack { Rack(bar: bar, unit: unit, gear: gear, warmup: warmup) }
    var isDone: Bool { entries.allSatisfy(\.isDone) }
    var hasAny: Bool { entries.contains { $0.sets.contains { ($0 ?? 0) > 0 } } }
    var isStarted: Bool { entries.contains { $0.isStarted || $0.warmed > 0 } }
    /// When the last set was done.
    var lastDone: Date? { entries.flatMap { ($0.times ?? []).compactMap(\.self) }.max().map { Date(timeIntervalSince1970: $0 / 1000) } }
    /// The next exercise with sets left, looking onward from the current one first.
    var upNext: Int? {
        let order = Array(current..<entries.count) + Array(0..<current)
        return order.first { !entries[$0].isDone }
    }

    /// To the next exercise with sets left, once this one is done.
    mutating func goOn() { if entries[current].isDone, let next = upNext { current = next } }

    /// Does the next set of the current exercise in full, and starts the rest. One that is
    /// held for time starts first, and a second press lets go early.
    mutating func log(_ reps: Int? = nil, now: Date = Date()) {
        guard entries.indices.contains(current), entries[current].next != nil else { return }
        let plan = entries[current].plan
        if entries[current].isWarming {
            entries[current].warmTimes = Self.stamped(entries[current].warmTimes, entries[current].warmed, now)
            entries[current].warmed += 1
            // Changing the plates is rest enough, until the real weight.
            restEnds = entries[current].isWarming ? nil : now.addingTimeInterval(TimeInterval(min(90, plan.rest)))
            return
        }
        let goal = entries[current].goal
        guard plan.timed else { return record(reps ?? goal, in: current, at: now) }
        if let hold, hold.entry == current {
            record(min(goal, max(0, goal - Int(hold.ends.timeIntervalSince(now).rounded()))), in: current, at: now)
        } else {
            hold = Hold(entry: current, ends: now.addingTimeInterval(TimeInterval(goal)))
            restEnds = nil
        }
    }

    /// Counts a held set once its time is up, and the rest from that moment, however much later this is.
    mutating func settle(now: Date = Date()) {
        if let hold, hold.ends <= now { record(entries[hold.entry].goal, in: hold.entry, at: hold.ends) }
    }

    private mutating func record(_ reps: Int, in entry: Int, at time: Date) {
        hold = nil
        guard let set = entries[entry].next else { return }
        entries[entry].sets[set] = reps
        entries[entry].times = Self.stamped(entries[entry].times, set, time)
        startRest(after: set, of: entry, at: time)
        if current == entry { goOn() }
    }

    /// With the moment one was done, or without when it no longer is.
    private static func stamped(_ times: [Double?]?, _ i: Int, _ at: Date?) -> [Double?] {
        var times = times ?? []
        while times.count <= i { times.append(nil) }
        times[i] = at?.epoch
        return times
    }

    private mutating func startRest(after set: Int, of entry: Int, at time: Date) {
        let rest = entries[entry].rest(after: set)
        // With the exercise over there is nothing to rest for: getting to the next one is rest enough.
        restEnds = entries[entry].isDone || rest == 0 ? nil : time.addingTimeInterval(TimeInterval(rest))
    }

    /// The look, while it is at another set than the one that is next anyway.
    func shown(_ look: Look?, of entry: Int) -> Look? {
        guard let look, look.entry == entry, entries.indices.contains(entry) else { return nil }
        let e = entries[entry]
        guard look.isWarmup else { return e.isWarming && look.set < e.sets.count ? look : nil }
        return look.set < e.warmups.count && !(e.isWarming && look.set == e.warmed) ? look : nil
    }

    /// A warm-up set further on is done, and with it those before.
    mutating func log(warmup set: Int, now: Date = Date()) {
        guard entries[current].isWarming, set < entries[current].warmups.count else { return }
        entries[current].warmed = set
        log(now: now)
    }

    /// Tapping a warm-up set: done up to there, or no longer.
    mutating func tapWarmup(_ entry: Int, _ set: Int, now: Date = Date()) {
        let e = entries[entry]
        entries[entry].skipped = nil
        let isDone = e.skipped == nil && e.warmed <= set
        entries[entry].warmed = e.skipped.map { min($0, set) } ?? (isDone ? set + 1 : set)
        if isDone { entries[entry].warmTimes = Self.stamped(e.warmTimes, set, now) } else { entries[entry].warmTimes = e.warmTimes.map { Array($0.prefix(set)) } }
    }
    mutating func skipWarmup() {
        guard entries[current].isWarming else { return }
        entries[current].skipped = entries[current].warmed
        entries[current].warmed = entries[current].warmups.count
    }

    /// A new working weight, with the warm-up that leads to it.
    mutating func load(_ entry: Int, _ weight: Double) {
        let e = entries[entry]
        entries[entry].weight = max(e.plan.equipment == "barbell" ? bar : 0, weight)
        // Sets that are done were done with what they were done with.
        entries[entry].loads = e.plan.loads(at: entries[entry].weight, rack)?.enumerated().map { i, new in e.sets[i] != nil ? e.load(i) : new }
        guard e.plan.equipment == "barbell", !e.plan.timed, !e.isStarted else { return }
        entries[entry].warmups = Array(e.warmups.prefix(e.warm) + rack.leadUp(e.plan, to: entries[entry].load(0), at: entry).dropFirst(e.warm))
        entries[entry].warmed = e.skipped == nil ? e.warmed : entries[entry].warmups.count
    }

    /// A little more or less on the bar. Where the sets differ it is for the one that is next,
    /// unless that is the heaviest: the others follow from it.
    mutating func adjust(_ entry: Int, up: Bool) {
        let e = entries[entry], rack = rack
        func next(_ weight: Double) -> Double { rack.next(weight, up: up, e.plan.equipment) }
        guard let loads = e.loads, let work = e.plan.work else { return load(entry, next(e.weight)) }
        let set = e.next ?? loads.indices.max { loads[$0] < loads[$1] }!
        if work[set].percent == 100, !e.isDone { return load(entry, next(e.weight)) }
        entries[entry].loads![set] = next(loads[set])
        if work[set].percent == 100 { entries[entry].weight = entries[entry].loads![set] }
    }

    /// Ten percent off one lift, which is where it goes on from next time.
    mutating func ease(_ entry: Int) { load(entry, share(0.9, of: entry)) }

    /// Makes what is left of the workout a deload: 70% of the weight, and fewer sets.
    mutating func makeDeload() {
        full = entries
        isDeload = true
        for i in entries.indices where !entries[i].isStarted {
            let count = Int((Double(entries[i].sets.count) * 0.6).rounded(.up))
            entries[i].plan.sets = count
            entries[i].plan.work = entries[i].plan.work?.prefix(count).map { WorkSet(percent: $0.percent, reps: $0.reps, rest: $0.rest) }
            load(i, share(0.7, of: i))
            entries[i].plan.repsMax = nil
            entries[i].plan.note = ""
            entries[i].sets = Array(repeating: nil, count: entries[i].plan.sets)
        }
    }

    mutating func undoDeload() {
        guard let full else { return }
        for i in entries.indices where !entries[i].isStarted { entries[i] = full[i] }
        self.full = nil
        isDeload = false
    }

    private func share(_ part: Double, of entry: Int) -> Double {
        rack.fit(entries[entry].weight * part, entries[entry].plan.equipment)
    }

    /// Tapping a set: an open one is done in full, a done one loses a rep, and below zero it opens again.
    mutating func tap(_ entry: Int, _ set: Int, now: Date = Date()) {
        let plan = entries[entry].plan
        if hold?.entry == entry { hold = nil }
        if let reps = entries[entry].sets[set] {
            let less = plan.timed ? reps - 10 : reps - 1
            entries[entry].sets[set] = less < 0 ? nil : less
            if less < 0 { entries[entry].times = Self.stamped(entries[entry].times, set, nil) }
            if less >= 0 { restLonger(ifMissed: set, of: entry, at: now) }
        } else {
            put(entry, set, entries[entry].goal(set), now: now)
        }
    }

    /// Says how many reps a set was, or that it is still to do.
    mutating func put(_ entry: Int, _ set: Int, _ reps: Int?, now: Date = Date()) {
        let old = entries[entry].sets[set], least = entries[entry].least(set), rest = TimeInterval(entries[entry].rest(after: set))
        if hold?.entry == entry { hold = nil }
        entries[entry].sets[set] = reps
        if old == nil || reps == nil { entries[entry].times = Self.stamped(entries[entry].times, set, reps == nil ? nil : now) }
        guard let reps else { return }
        if old == nil { startRest(after: set, of: entry, at: now) }
        restLonger(ifMissed: set, of: entry, at: now)
        // It was not missed after all.
        if let old, old < least, reps >= least, let ends = restEnds { restEnds = min(ends, now.addingTimeInterval(rest)) }
    }

    /// A missed rep earns a longer rest: five minutes where it is three.
    private mutating func restLonger(ifMissed set: Int, of entry: Int, at now: Date) {
        let e = entries[entry]
        guard !e.plan.timed, let reps = e.sets[set], reps < e.least(set), let ends = restEnds, ends > now else { return }
        restEnds = max(ends, now.addingTimeInterval(TimeInterval(e.plan.rest) * 5 / 3))
    }

    /// Leaves sets out, which are then none of the reps. There is nothing to rest from, and with
    /// none left it goes on to the next exercise.
    mutating func skip(_ entry: Int, _ sets: [Int]) {
        if hold?.entry == entry { hold = nil }
        for set in sets where entries[entry].sets[set] == nil { entries[entry].sets[set] = 0 }
        if entries[entry].isDone { restEnds = nil }
        if current == entry { goOn() }
    }

    /// Everything done as planned, for a workout that was only ticked off.
    mutating func fill() {
        for i in entries.indices { entries[i].sets = entries[i].sets.indices.map { entries[i].least($0) } }
    }

    /// One for each set, or nothing when none is known.
    private static func whole(_ times: [Double?]?, _ count: Int) -> [Double?]? {
        guard let times, times.prefix(count).contains(where: { $0 != nil }) else { return nil }
        return (0..<count).map { $0 < times.count ? times[$0] : nil }
    }

    func result(now: Date = Date()) -> LiftResult {
        LiftResult(
            startedAt: startedAt.epoch, endedAt: now.epoch,
            exercises: entries.map { .init(name: $0.plan.name, weight: $0.weight, target: $0.plan.reps, reps: $0.sets.map { $0 ?? 0 }, weights: $0.loads, warmups: Array($0.warmups.prefix($0.warm)), at: Self.whole($0.times, $0.sets.count), warmAt: Self.whole($0.warmTimes, $0.warm)) },
            deload: isDeload
        )
    }
}
