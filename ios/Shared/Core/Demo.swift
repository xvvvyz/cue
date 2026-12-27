import Foundation

/// A made-up person's Cue, to look around in without a server. It answers what a server
/// would, as far as that takes no thinking.
struct Demo: Codable, Equatable {
    struct Refusal: Error { var text: String }

    /// The day it is for.
    var day: String
    var snapshot: Snapshot
    var running: Running
    /// The runs that have a route.
    var runs: [RunItem]
    var lifts: [LiftItem]
    /// Once it is turned on.
    var cycle: CycleLog?

    private static var noServer: String { String(localized: "This is the demo. On your own server, Cue takes it from here.") }

    /// Moved in time so that the day it was made on is today, with what comes before now done.
    init(_ data: Data, now: Moment, calendar: Calendar = .days) throws {
        struct Made: Codable { var day: String; var midnight: Double }
        let made = try JSONDecoder().decode(Made.self, from: data)
        let later = Moment.days(from: made.day, to: now.day)
        let after = (Moment.date(day: now.day, calendar: calendar)?.timeIntervalSince1970 ?? 0) * 1000 - made.midnight
        var days: [Substring: String] = [:]
        // Days are also in the names of things, and moments are milliseconds.
        let text = String(decoding: data, as: UTF8.self)
            .replacing(#/\b20\d\d-\d\d-\d\d\b/#) { m in
                if let known = days[m.output] { return known }
                let new = Moment.date(day: String(m.output), minute: 720, calendar: calendar).flatMap { calendar.date(byAdding: .day, value: later, to: $0) }.map { Moment.name($0, calendar) } ?? String(m.output)
                days[m.output] = new
                return new
            }
            .replacing(#/\b1[78]\d{11}\b/#) { m in String(Int((Double(m.output) ?? 0) + after)) }
        self = try JSONDecoder().decode(Demo.self, from: Data(text.utf8))
        for i in snapshot.tasks.indices {
            let t = snapshot.tasks[i]
            // The workout stays, being the best of it to try.
            guard t.day == now.day, t.minute + max(t.minutes, 15) <= now.minute, !["lift", "run"].contains(t.kind) else { continue }
            snapshot.tasks[i].status = .done
            snapshot.tasks[i].doneAt = (Moment.date(day: t.day, minute: t.minute, calendar: calendar)?.timeIntervalSince1970 ?? 0) * 1000
        }
        snapshot.revision = UUID().uuidString
    }

    private var workouts: Workouts {
        let all = lifts.map { Workouts.Entry(id: $0.id, day: $0.day, type: "lift", name: $0.name, startedAt: $0.startedAt, endedAt: $0.endedAt, seconds: $0.seconds) }
            + running.runs.map { Workouts.Entry(id: $0.id, day: $0.day, type: "run", name: $0.name, startedAt: $0.startedAt, endedAt: $0.endedAt, seconds: $0.seconds, meters: $0.meters, hr: $0.hr, kcal: $0.kcal) }
        let weeks = running.weeks.map { week in
            let of = all.filter { (0..<7).contains(Moment.days(from: week.day, to: $0.day)) }
            return Workouts.Week(day: week.day, minutes: of.reduce(0) { $0 + $1.seconds / 60 }, count: of.count)
        }
        return Workouts(weeks: weeks, workouts: all.sorted { $0.startedAt > $1.startedAt })
    }

    /// Up about when they mean to be, and to bed as long before that as they slept.
    private var sleep: Sleep {
        Sleep(nights: (snapshot.trends?.sleep ?? []).enumerated().map { i, p in
            let up = Moment.date(day: p.day, minute: (snapshot.profile?.wake ?? 390) + i * 7 % 23 - 9)?.epoch ?? 0
            return Night(day: p.day, minutes: p.value, bedAt: up - (p.value + 18) * 60_000, wokeAt: up, hrv: 52 + Double(i * 11 % 17), restingHr: 51 + Double(i * 5 % 6))
        })
    }

    /// Nil when there is nothing new.
    mutating func answer(_ path: String, _ body: Data?) throws -> Data? {
        func read<T: Decodable>(_ type: T.Type = T.self) throws -> T { try JSONDecoder().decode(T.self, from: body ?? Data()) }
        func send(_ value: some Encodable) throws -> Data { try JSONEncoder().encode(value) }
        let url = URLComponents(string: path), query = url?.queryItems?.first?.value

        switch url?.path ?? path {
        case "state": return query == snapshot.revision ? nil : try send(snapshot)
        case "runs": return try send(running)
        case "lifts": return try send(Lifts(lifts: lifts))
        case "workouts": return try send(workouts)
        case "sleep": return try send(sleep)
        case "history": return try send(History(tasks: []))
        case "cycle":
            guard body != nil else { return try send(cycle ?? CycleLog(days: [], periods: [])) }
            struct Change: Decodable { var on: Bool?; var hormonal: Bool?; var ended: Bool?; var rough: Bool?; var erase: Bool?; var days: [CycleLog.Day]?; var imported: [CycleLog.Day]? }
            let new = try read(Change.self)
            if new.erase == true { cycle = nil; snapshot.cycle = nil; break }
            if new.on == false { snapshot.cycle = nil; break }
            let changed = (new.imported ?? []) + (new.days ?? []) + (new.ended == true ? [.init(day: day, flow: 0)] : [])
            // Three periods to look at, four weeks apart.
            var days = (cycle?.days ?? [74, 46, 18].flatMap { start in (0..<5).map { CycleLog.Day(day: later($0 - start), flow: 3) } }).flows
            for d in changed { days[d.day] = d.flow }
            cycle = CycleLog(days: .init(flows: days))
            var now = Cycle(cycle!, today: day)
            now.hormonal = new.hormonal ?? snapshot.cycle?.hormonal ?? false
            now.rough = new.rough ?? snapshot.cycle?.rough ?? false
            snapshot.cycle = now
        case "run":
            guard let run = (runs + running.runs).first(where: { $0.id == query || $0.task == query }) else { throw Refusal(text: String(localized: "That run is gone.")) }
            return try send(run)
        case "act": for action in try read([String: [Action]].self)["actions"] ?? [] { apply(action) }
        case "profile": try change(with: body)
        case "program":
            struct Change: Decodable { var deload: Bool?; var deloadEvery: Int?; var bar: Double?; var gear: Gear? }
            let new = try read(Change.self)
            if let n = new.deloadEvery { snapshot.program?.deloadEvery = n }
            if let bar = new.bar { snapshot.program?.bar = bar }
            if let gear = new.gear { snapshot.program?.gear = gear.plates == nil && gear.dumbbells == nil ? nil : gear }
            if let isOn = new.deload { snapshot.deload = isOn ? Span(from: day, to: later(6)) : nil }
        case "trip":
            struct Change: Decodable { var trip: Trip?; var remove: String? }
            let new = try read(Change.self)
            var trips = (snapshot.trips ?? []).filter { $0.id != new.trip?.id && $0.id != new.remove }
            if var trip = new.trip {
                if trip.id.isEmpty { trip.id = UUID().uuidString }
                trips.append(trip)
            }
            snapshot.trips = trips.sorted { $0.leave < $1.leave }
        case "goals/preview": return body
        case "goals":
            let new = try read(Goals.self)
            snapshot.races = new.races
            snapshot.liftGoals = new.lifts
            snapshot.profile?.goal = new.goal
            snapshot.profile?.liftsPerWeek = new.liftsPerWeek
            snapshot.profile?.runsPerWeek = new.runsPerWeek
        case "receipt":
            struct Scan: Decodable { var task: String? }
            if let task = try read(Scan.self).task { apply(Action(op: "done", task: task)) } else { say(Self.noServer) }
        case "say", "plan": say(Self.noServer)
        case "dismiss": snapshot.reply = nil; snapshot.error = nil
        case "apple": break
        default: throw Refusal(text: Self.noServer)
        }
        snapshot.revision = UUID().uuidString
        return try send(snapshot)
    }

    private func later(_ days: Int) -> String { Moment.day(day, plus: days) ?? day }

    private mutating func say(_ text: String) {
        snapshot.reply = Reply(id: UUID().uuidString, text: text, at: Date().epoch)
    }

    private mutating func change(with body: Data?) throws {
        func fields(_ data: Data) throws -> [String: Any] { try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:] }
        let new = try fields(JSONEncoder().encode(snapshot.profile)).merging(fields(body ?? Data())) { $1 }
        snapshot.profile = try JSONDecoder().decode(Profile.self, from: JSONSerialization.data(withJSONObject: new))
    }

    private mutating func apply(_ a: Action) {
        let task = snapshot.tasks.first { $0.id == a.task }
        snapshot.tasks = snapshot.tasks.applying([a], rack: snapshot.program?.rack)
        switch a.op {
        case "done":
            if let lift = a.lift, let task { add(lift, for: task) }
            if let run = a.run { add(run, id: a.id, task: task) }
            if let kg = a.weightKg {
                snapshot.profile?.weightKg = kg
                snapshot.trends?.weight.removeAll { $0.day == day }
                snapshot.trends?.weight.append(Point(day: day, value: kg))
            }
        case "run": if let run = a.run { add(run, id: a.id, task: nil) }
        case "undo":
            lifts.removeAll { $0.id == a.task }
            if let run = running.runs.first(where: { $0.task != nil && $0.task == a.task }) { remove(run) }
        case "drop":
            guard let run = running.runs.first(where: { $0.id == a.key }) else { return }
            remove(run)
            if let task = run.task { snapshot.tasks = snapshot.tasks.applying([Action(op: "undo", task: task)]) }
        case "fix":
            guard let i = lifts.firstIndex(where: { $0.id == a.key }), let new = a.lift, new.exercises.count == lifts[i].exercises.count else { return }
            for (n, e) in new.exercises.enumerated() {
                lifts[i].exercises[n].weight = e.weight
                lifts[i].exercises[n].reps = e.reps
                lifts[i].exercises[n].weights = e.weights
                lifts[i].exercises[n].warmups = e.warmups
            }
        case "stock":
            guard let i = snapshot.kitchen.firstIndex(where: { $0.key == a.key }), let amount = a.amount else { return }
            if amount > 0 { snapshot.kitchen[i].amount = amount } else { snapshot.kitchen.remove(at: i) }
        default: break
        }
    }

    /// Filed under its task, so that undoing one takes the other along.
    private mutating func add(_ lift: LiftResult, for task: CueTask) {
        lifts.insert(LiftItem(
            id: task.id, day: day, name: task.title, startedAt: lift.startedAt, endedAt: lift.endedAt, unit: snapshot.program?.unit ?? "lb", deload: lift.deload == true,
            exercises: lift.exercises.map { e in
                let known = snapshot.program?.exercise(e.name)
                return .init(name: e.name, weight: e.weight, target: e.target, reps: e.reps, weights: e.weights, warmups: e.warmups, equipment: known?.equipment, timed: known?.timed)
            }
        ), at: 0)
    }

    private mutating func add(_ run: RunResult, id: String, task: CueTask?) {
        let new = RunItem(
            id: id, day: day, name: task?.title ?? (run.treadmill == true ? String(localized: "Treadmill run") : String(localized: "Run")), startedAt: run.startedAt, endedAt: run.endedAt, meters: run.meters, seconds: run.seconds,
            treadmill: run.treadmill == true, mapped: run.points.count > 1, climb: run.climb, incline: run.incline, hr: run.hr, kcal: run.kcal, task: task?.id
        )
        running.runs.insert(new, at: 0)
        count(new, 1)
        var whole = new
        whole.points = run.points
        whole.efforts = run.efforts
        runs.insert(whole, at: 0)
    }

    private mutating func remove(_ run: RunItem) {
        running.runs.removeAll { $0.id == run.id }
        runs.removeAll { $0.id == run.id }
        count(run, -1)
    }

    private mutating func count(_ run: RunItem, _ sign: Double) {
        func add(_ sum: inout Running.Sum) {
            sum.meters += sign * run.meters
            sum.seconds += sign * run.seconds
            sum.climb += sign * (run.climb ?? 0)
            sum.runs += Int(sign)
        }
        add(&running.year)
        add(&running.total)
        guard let i = running.weeks.lastIndex(where: { $0.day <= run.day }) else { return }
        running.weeks[i].meters += sign * run.meters
        running.weeks[i].seconds += sign * run.seconds
        running.weeks[i].climb += sign * (run.climb ?? 0)
        running.weeks[i].runs += Int(sign)
    }
}
