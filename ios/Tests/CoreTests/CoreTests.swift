import Foundation
import Testing
@testable import Core

let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

func task(_ id: String, day: String = "2026-12-22", _ minute: Int, until: Int, kind: String = "meal", status: CueTask.Status = .todo) -> CueTask {
    CueTask(id: id, day: day, minute: minute, until: until, minutes: 10, kind: kind, title: id, note: "", detail: .simple(steps: []), status: status, doneAt: nil)
}

/// What the app brings along is made by a real server, so it stands for what one sends.
private func demo(_ now: Moment) throws -> Demo {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Cue/demo.json")
    return try Demo(Data(contentsOf: url), now: now)
}

@Test func readsWhatTheServerSends() throws {
    let s = try demo(Moment(day: "2026-12-24", minute: 300)).snapshot
    #expect(s.ready && s.tasks.count > 30)
    #expect(Set(s.tasks.map(\.kind)).isSuperset(of: ["meal", "shop", "prep", "lift", "run", "stretch", "sleep", "wake", "weigh"]))
    for t in s.tasks { if case .simple = t.detail { #expect(["wake", "sleep"].contains(t.kind)) } }
    let again = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(s))
    #expect(again == s)
}

@Test func theDemoIsAlwaysToday() throws {
    let d = try demo(Moment(day: "2028-02-28", minute: 800))
    #expect(d.day == "2028-02-28" && d.snapshot.day == d.day)
    // The day before, the leap day and the ones after.
    #expect(Set(d.snapshot.tasks.map(\.day)).isSuperset(of: ["2028-02-27", "2028-02-28", "2028-02-29", "2028-03-05"]))
    let today = d.snapshot.tasks.filter { $0.day == d.day }
    #expect(today.allSatisfy { $0.id.hasPrefix("2028") || $0.kind == "prep" })
    #expect(today.first { $0.kind == "shop" }?.status == .done && today.first { $0.kind == "lift" }?.status == .todo)
    #expect(today.last?.status == .todo)
    #expect(Moment(Date(timeIntervalSince1970: d.lifts[0].startedAt / 1000)).day == d.lifts[0].day)
    #expect(d.lifts.count > 20 && d.lifts[0].day < d.day && d.runs.allSatisfy { ($0.points?.count ?? 0) > 100 })
}

@Test func theDemoAnswersLikeAServer() throws {
    var d = try demo(Moment(day: "2027-05-05", minute: 1000))
    func body(_ value: some Encodable) throws -> Data { try JSONEncoder().encode(value) }
    func act(_ a: Action) throws { _ = try d.answer("act", body(["actions": [a]])) }
    #expect(try d.answer("state?revision=\(d.snapshot.revision!)", nil) == nil)
    #expect(try JSONDecoder().decode(Snapshot.self, from: d.answer("state?revision=", nil)!) == d.snapshot)

    // A workout goes on record, can be put right, and goes again when it is undone.
    let task = d.snapshot.tasks.first { $0.day == d.day && $0.kind == "lift" }!, count = d.lifts.count
    try act(Action(op: "done", task: task.id, lift: LiftResult(startedAt: 0, endedAt: 3_600_000, exercises: [.init(name: "Squat", weight: 200, target: 5, reps: [5, 5, 5])])))
    var lifts = try JSONDecoder().decode(Lifts.self, from: d.answer("lifts", nil)!).lifts
    #expect(lifts.count == count + 1 && lifts[0].moved == 3000 && lifts[0].exercises[0].equipment == "barbell")
    lifts[0].exercises[0].reps[2] = 4
    try act(Action(op: "fix", lift: lifts[0].result, key: lifts[0].id))
    #expect(d.lifts[0].moved == 2800 && d.lifts[0].exercises[0].line == "5, 5, 4")
    try act(Action(op: "undo", task: task.id))
    #expect(d.lifts.count == count && d.snapshot.tasks.first { $0.id == task.id }?.status == .todo)

    // A run adds to the week, and one that is deleted no longer does.
    let week = d.running.weeks.last!
    try act(Action(id: "r", op: "run", run: RunResult(startedAt: 0, endedAt: 600_000, meters: 2000, seconds: 600, points: [], treadmill: true)))
    #expect(d.running.weeks.last!.meters == week.meters + 2000 && d.running.runs[0].id == "r")
    #expect(try JSONDecoder().decode(RunItem.self, from: d.answer("run?id=r", nil)!).meters == 2000)
    try act(Action(op: "drop", key: "r"))
    #expect(d.running.weeks.last == week)

    _ = try d.answer("profile", body(["wake": 420]))
    #expect(d.snapshot.profile?.wake == 420 && d.snapshot.profile?.notes.isEmpty == false)
    _ = try d.answer("say", body(["text": "I had pizza"]))
    #expect(d.snapshot.reply != nil)
    #expect(throws: Demo.Refusal.self) { try d.answer("run/read", nil) }
}

@Test func liftsAreListedByMonth() throws {
    let lifts = Lifts(lifts: try demo(Moment(day: "2027-01-24", minute: 300)).lifts)
    #expect(lifts.months(today: "2027-01-24").map(\.name) == ["January", "December 2026", "November 2026"])
    let entry = LiftItem.Entry(name: "Row", weight: 50, target: 8, reps: [8, 8, 0], weights: [40, 50, 60], equipment: "dumbbell")
    #expect(entry.top == 50 && entry.moved == 2 * (320 + 400) && entry.line == "8, 8")
    #expect(LiftItem.line([60, 60], timed: true) == "2×60 s" && LiftItem.line([0, 0], timed: false) == "Not done")
}

@Test func dayRollsOverAtFour() {
    #expect(Moment(ISO8601DateFormatter().date(from: "2026-12-23T00:30:00Z")!, calendar: utc) == Moment(day: "2026-12-22", minute: 1470))
    #expect(Moment(ISO8601DateFormatter().date(from: "2026-12-23T04:00:00Z")!, calendar: utc) == Moment(day: "2026-12-23", minute: 240))
    #expect(Moment.date(day: "2026-12-31", minute: 1470, calendar: utc) == ISO8601DateFormatter().date(from: "2027-01-01T00:30:00Z"))
}

@Test func picksTheOneThing() {
    let list = [task("breakfast", 435, until: 735), task("lift", 1060, until: 1275), task("dinner", 1135, until: 1335), task("wake", day: "2026-12-23", 390, until: 630)]
    func at(_ m: Int) -> Focus? { list.focus(at: Moment(day: "2026-12-22", minute: m)) }
    #expect(at(300) == Focus(task: list[0], isDue: false))
    #expect(at(430)?.isDue == true)
    #expect(at(800)?.task.id == "lift" && at(800)?.isDue == false)
    #expect(at(1100)?.task.id == "lift")
    // Dinner time beats the lift that was put off, which comes back after.
    #expect(at(1140)?.task.id == "dinner")
    let ate = list.applying([Action(op: "done", task: "dinner")])
    #expect(ate.focus(at: Moment(day: "2026-12-22", minute: 1150))?.task.id == "lift")
    #expect(at(1500)?.task.id == "wake")
}

@Test func pendingActionsShowAtOnce() {
    let list = [task("a", 100, until: 200), task("b", 300, until: 400)]
    let out = list.applying([Action(op: "move", task: "a", minute: 350), Action(op: "skip", task: "b"), Action(op: "undo", task: "b"), Action(op: "done", task: "gone")])
    #expect(out.map(\.id) == ["b", "a"])
    #expect(out[1].until == 410 && out[0].status == .todo)
}

func lift(_ names: [String], sets: Int = 2) -> LiftDetail {
    LiftDetail(workout: "A", unit: "lb", exercises: names.map { .init(name: $0, equipment: "barbell", sets: sets, reps: 5, repsMax: nil, timed: false, rest: 180, weight: 100, warmups: [], note: "") })
}

@Test func liftGoesSetBySet() {
    let t = Date(timeIntervalSince1970: 0)
    var s = LiftSession(task: "x", detail: lift(["Squat", "Bench"]), now: t)
    s.log(now: t)
    #expect(s.entries[0].sets == [5, nil] && s.restEnds == t.addingTimeInterval(180))
    // A missed rep earns a longer rest.
    s.tap(0, 0, now: t)
    #expect(s.entries[0].sets[0] == 4 && s.restEnds == t.addingTimeInterval(300))
    s.put(0, 0, 5, now: t)
    // None after the last set of an exercise.
    s.log(now: t)
    #expect(s.current == 1 && s.restEnds == nil)
    s.tap(0, 1, now: t)
    #expect(s.entries[0].sets[1] == 4 && s.restEnds == nil)
    for _ in 0..<5 { s.tap(0, 1, now: t) }
    #expect(s.entries[0].sets[1] == nil)
    s.log(now: t); s.log(now: t)
    // The set opened again is still to do, so it goes back to it.
    #expect(s.current == 0 && !s.isDone)
    s.log(now: t)
    #expect(s.isDone && s.restEnds == nil)
    #expect(s.result(now: t).exercises[0].reps == [5, 5])
}

@Test func setsCanBePutAndSkipped() {
    let t = Date(timeIntervalSince1970: 0)
    var s = LiftSession(task: "x", detail: lift(["Squat", "Bench"], sets: 3), now: t)
    // Short of the reps, the rest is longer, however it was said.
    s.put(0, 0, 3, now: t)
    #expect(s.entries[0].sets == [3, nil, nil] && s.restEnds == t.addingTimeInterval(300))
    s.put(0, 0, 6, now: t)
    #expect(s.entries[0].sets[0] == 6 && s.restEnds == t.addingTimeInterval(180))
    // Skipping leaves the rest that is running, and what was done.
    s.skip(0, [1])
    #expect(s.entries[0].sets == [6, 0, nil] && s.current == 0 && s.restEnds != nil)
    s.skip(0, [0, 1, 2])
    #expect(s.entries[0].sets == [6, 0, 0] && s.current == 1 && s.restEnds == nil)
    s.skip(1, [0, 1, 2])
    #expect(s.isDone && s.restEnds == nil && s.result(now: t).exercises[0].reps == [6, 0, 0])
}

@Test func platesPerSide() {
    #expect(lb.plates(for: 235) == [45, 45, 5])
    #expect(lb.plates(for: 45).isEmpty)
    #expect(lb.plates(for: 247.5) == [45, 45, 10, 1.25])
    #expect(Rack(bar: 20, unit: "kg").plates(for: 62.5) == [20, 1.25])
}

/// Someone running north at a steady speed, one position a second, with some noise.
struct Track {
    var t = Date(timeIntervalSince1970: 1_000_000), lat = 45.5
    mutating func go(_ r: inout RunRecorder, seconds: Int, speed: Double, accuracy: Double = 6) -> [RunRecorder.Event] {
        var out: [RunRecorder.Event] = []
        for i in 0..<seconds {
            t += 1
            lat += speed / 111_195
            let wobble = speed == 0 ? Double(i % 3 - 1) * 1e-5 : 0
            out += r.add(Fix(at: t, latitude: lat + wobble, longitude: 10.6, altitude: 10, accuracy: accuracy))
            out += r.advance(at: t)
        }
        return out
    }
}

@Test func measuresARun() {
    var track = Track()
    var r = RunRecorder(steps: [], splitMeters: 1000, now: track.t)
    let events = track.go(&r, seconds: 700, speed: 3)
    #expect(abs(r.meters - 2097) < 25)
    #expect(events.filter { if case .split = $0 { return true }; return false }.count == 2)
    #expect(abs((r.currentPace ?? 0) - 1.0 / 3) < 0.02)
    #expect(abs(r.splits[0].seconds - 334) < 8)
}

@Test func standingStillStopsTheClock() {
    var track = Track()
    var r = RunRecorder(steps: [], splitMeters: 1000, now: track.t)
    _ = track.go(&r, seconds: 100, speed: 3)
    let before = r.meters
    let waiting = track.go(&r, seconds: 120, speed: 0)
    #expect(waiting == [.still] && r.state == .still)
    #expect(r.meters - before < 6)
    #expect(abs(r.seconds(at: track.t) - 100) < 4)
    #expect(track.go(&r, seconds: 60, speed: 3).contains(.moving))
    #expect(abs(r.seconds(at: track.t) - 160) < 6)
}

@Test func ignoresBadPositionsAndPauses() {
    var track = Track()
    var r = RunRecorder(steps: [], splitMeters: 1000, now: track.t)
    _ = track.go(&r, seconds: 50, speed: 3)
    let before = r.meters
    #expect(r.add(Fix(at: track.t + 1, latitude: 46, longitude: 10.6, altitude: 0, accuracy: 5)).isEmpty)
    _ = track.go(&r, seconds: 20, speed: 3, accuracy: 80)
    #expect(r.meters == before)
    r.pause(now: track.t)
    _ = track.go(&r, seconds: 300, speed: 3)
    #expect(r.meters == before)
    r.resume(now: track.t)
    _ = track.go(&r, seconds: 30, speed: 3)
    // The ground covered while paused is not counted.
    #expect(r.meters - before < 95)
}

@Test func walksThroughIntervals() {
    func step(_ kind: String, _ s: Double?, _ m: Double? = nil) -> RunDetail.Step { .init(kind: kind, label: kind, seconds: s, meters: m, cue: "") }
    var track = Track()
    var r = RunRecorder(steps: [step("warm", 60), step("hard", 30), step("cool", nil, 90)], splitMeters: 1000, now: track.t)
    let events = track.go(&r, seconds: 130, speed: 3)
    #expect(events == [.step(1), .step(2), .stepsDone])
    #expect(r.step == nil)
}

@Test func survivesARestart() throws {
    var track = Track()
    var r = RunRecorder(steps: [], splitMeters: 1000, now: track.t)
    _ = track.go(&r, seconds: 100, speed: 3)
    let back = try JSONDecoder().decode(RunRecorder.self, from: JSONEncoder().encode(r))
    #expect(abs(back.meters - r.meters) < 0.001 && back.points == r.points)
}

@Test func formats() {
    #expect(Format.timer(3729) == "1:02:09" && Format.timer(65) == "1:05")
    #expect(Format.pace(0.325, imperial: true) == "8:43")
    #expect(Format.pace(nil, imperial: false) == "–:––")
    #expect(Format.number(187.5) == "187.5" && Format.number(45) == "45")
    #expect(Format.weight(79.4, imperial: true) == "175 lb")
}

@Test func rewritesTimesTheWayThePhoneIsSet() {
    #expect(Format.times("Lights out at 10:15 PM") == "Lights out at \(Format.clock(1335))")
    #expect(Format.glued("Weigh 8.5 oz in 2 bowls") == "Weigh 8.5\u{A0}oz in 2\u{A0}bowls")
    #expect(Format.glued("Trader Joe's, 5'10") == "Trader Joe’s, 5'10")
    #expect(Format.times("By 12 AM or 1 PM, 5 PMs") == "By \(Format.clock(0)) or \(Format.clock(780)), 5 PMs")
}

@Test func putsANightTogether() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let midnight = Moment.date(day: "2026-12-22", minute: 0, calendar: calendar)!
    func slept(_ from: Double, _ to: Double) -> DateInterval { DateInterval(start: midnight.addingTimeInterval(from * 3600), end: midnight.addingTimeInterval(to * 3600)) }
    let nights = Nights.from(
        // Out of order, up for half an hour, and the first part seen by two apps. Then a nap.
        asleep: [slept(3.5, 6.5), slept(-1, 3), slept(-0.5, 2), slept(14, 15)],
        hrv: [(midnight, 40), (midnight.addingTimeInterval(3600), 60), (midnight.addingTimeInterval(12 * 3600), 200)],
        calendar: calendar
    )
    #expect(nights.count == 1)
    #expect(nights[0].minutes == 420 && nights[0].hrv == 50)
    #expect(nights[0].bedAt == midnight.addingTimeInterval(-3600).timeIntervalSince1970 * 1000)
    #expect(Nights.from(asleep: []).isEmpty)
}

private let lb = Rack(bar: 45, unit: "lb")
func heavy(sets: Int = 5, weight: Double = 225) -> LiftDetail {
    var d = lift(["Squat", "Bench"], sets: sets)
    for i in d.exercises.indices {
        d.exercises[i].weight = weight
        d.exercises[i].warmups = Array(lb.warmups(to: weight).dropFirst(i))
    }
    return d
}

@Test func warmsUpBeforeTheWork() {
    let t = Date(timeIntervalSince1970: 0)
    #expect(lb.warmups(to: 225) == [.init(weight: 45, reps: 5), .init(weight: 125, reps: 5), .init(weight: 170, reps: 3), .init(weight: 205, reps: 2)])
    #expect(lb.warmups(to: 50).isEmpty)
    var s = LiftSession(task: "x", detail: heavy(), rack: lb, now: t)
    #expect(s.entries[0].isWarming && s.entries[0].loaded == 45)
    s.log(now: t)
    // No waiting between warm-ups, only before the real weight.
    #expect(s.entries[0].loaded == 125 && s.restEnds == nil && s.isStarted && !s.hasAny)
    for _ in 0..<3 { s.log(now: t) }
    #expect(!s.entries[0].isWarming && s.entries[0].loaded == 225 && s.restEnds == t.addingTimeInterval(90))
    s.log(now: t)
    #expect(s.entries[0].sets[0] == 5 && s.restEnds == t.addingTimeInterval(180))
    // Going straight to the work skips what is left of the warm-up.
    s.tap(1, 0, now: t)
    #expect(!s.entries[1].isWarming && s.entries[1].loaded == 225)
    // Warm-ups are not part of what is recorded.
    #expect(s.result(now: t).exercises[0].reps == [5, 0, 0, 0, 0])
}

@Test func warmUpsFollowTheWeight() {
    var s = LiftSession(task: "x", detail: heavy(), rack: lb)
    s.load(0, 135)
    #expect(s.entries[0].warmups == lb.warmups(to: 135))
    s.load(0, 20)
    #expect(s.entries[0].weight == 45 && s.entries[0].warmups.isEmpty && !s.entries[0].isWarming)
    s.tapWarmup(1, 1)
    #expect(s.entries[1].warmed == 2)
    s.tapWarmup(1, 1)
    #expect(s.entries[1].warmed == 1)
}

@Test func deloadsOnTheSpot() {
    var s = LiftSession(task: "x", detail: heavy(), rack: lb)
    s.current = 1
    s.skipWarmup(); s.log()
    s.makeDeload()
    // What was begun stays as it was.
    #expect(s.entries[1].weight == 225 && s.entries[1].sets.count == 5)
    #expect(s.entries[0].weight == 160 && s.entries[0].sets.count == 3 && s.entries[0].plan.sets == 3)
    #expect(s.entries[0].warmups.last!.weight < 160)
    #expect(s.result().deload == true)
    s.undoDeload()
    #expect(s.entries[0].weight == 225 && s.entries[0].sets.count == 5 && s.result().deload == false)
    s.ease(0)
    #expect(s.entries[0].weight == 205)
}

@Test func planningSlowsDownRatherThanLie() {
    let b = Busy(kind: "plan", since: 0, step: "write", note: nil, usual: 200)
    #expect(b.stage == 2 && abs(b.progress(at: 100_000) - 0.5) < 0.001)
    #expect(b.progress(at: 200_000) < 0.95 && b.progress(at: 9_000_000) < 1)
}

@Test func aHeldSetRunsOnAClock() {
    let t = Date(timeIntervalSince1970: 0)
    var d = lift(["Plank", "Squat"])
    d.exercises[0].timed = true
    d.exercises[0].reps = 45
    d.exercises[0].rest = 60
    var s = LiftSession(task: "x", detail: d, now: t)
    s.log(now: t)
    #expect(s.hold?.ends == t.addingTimeInterval(45) && s.entries[0].sets == [nil, nil] && s.restEnds == nil)
    s.settle(now: t.addingTimeInterval(44))
    #expect(s.hold != nil)
    // Seen late, with the phone locked: the rest still counts from when the set was over.
    s.settle(now: t.addingTimeInterval(80))
    #expect(s.hold == nil && s.entries[0].sets == [45, nil] && s.restEnds == t.addingTimeInterval(105))
    s.log(now: t.addingTimeInterval(110))
    s.log(now: t.addingTimeInterval(140))
    #expect(s.entries[0].sets == [45, 30] && s.current == 1 && s.restEnds == nil)
}

@Test func aRunHasSplitsClimbAndRecords() throws {
    var runner = Track()
    var r = RunRecorder(steps: [], splitMeters: 1000, now: runner.t)
    _ = runner.go(&r, seconds: 400, speed: 2.5)
    _ = runner.go(&r, seconds: 300, speed: 4)
    let result = r.result(now: runner.t)
    let s = RunStats(points: result.points, splitMeters: 1000)
    #expect(s.splits.count == 3)
    let meters = s.splits.map(\.meters).reduce(0, +), seconds = s.splits.map(\.seconds).reduce(0, +)
    #expect(abs(meters - result.meters) < 2)
    #expect(abs(seconds - result.seconds) < 6)
    #expect(s.splits[0].seconds > 390 && s.splits[0].seconds < 410)
    // The fastest kilometre is in the fast part, not where a split happens to start.
    #expect(abs((result.efforts?["1k"] ?? 0) - 250) < 6)
    #expect(result.efforts?["5k"] == nil)
    #expect(s.samples.first!.pace > s.samples.last!.pace)
}

@Test func aStopCountsForTheRecordAndNotForThePace() {
    var runner = Track()
    var r = RunRecorder(steps: [], splitMeters: 1000, now: runner.t)
    _ = runner.go(&r, seconds: 200, speed: 3)
    r.pause(now: runner.t)
    runner.t += 120
    r.resume(now: runner.t)
    _ = runner.go(&r, seconds: 200, speed: 3)
    let result = r.result(now: runner.t)
    #expect(abs(RunStats(points: result.points, splitMeters: 1000).splits[0].seconds - 333) < 12)
    #expect((result.efforts?["1k"] ?? 0) > 440)
}

@Test func anOlderRouteStillReads() {
    // Four numbers a point: a hill of 20 m, and nothing at all.
    let points: [[Double]] = (0...100).map { (i: Int) -> [Double] in
        let n = Double(i), up = Double(min(i, 100 - i)) * 0.4
        return [n * 3, 45 + n * 0.0001, 10, 50 + up]
    }
    let s = RunStats(points: points, splitMeters: 500)
    #expect(abs(s.climb - 20) <= 3)
    #expect(s.splits.count == 3)
    #expect(RunStats(points: [], splitMeters: 1000) == RunStats(points: [[0, 1, 1, 1]], splitMeters: 1000))
}

@Test func typesATime() {
    #expect(Format.seconds(digits: "2847") == 1727)
    #expect(Format.seconds(digits: "1:02:09") == 3729)
    #expect(Format.seconds(digits: "") == nil)
}

// MARK: - Sets that are not all alike

/// A pyramid to 200 lb whose last set is as many as you can.
private func pyramid(_ work: [WorkSet] = [.init(percent: 70, reps: 12), .init(percent: 80, reps: 10, rest: 0), .init(percent: 100, reps: 6), .init(percent: 60, reps: 10, plus: true)]) -> LiftDetail {
    var d = lift(["Squat", "Bench"], sets: work.count)
    d.exercises[0].weight = 200
    d.exercises[0].work = work
    return d
}

@Test func everySetHasItsOwnWeight() {
    let t = Date(timeIntervalSince1970: 0)
    var s = LiftSession(task: "x", detail: pyramid(), rack: lb, now: t)
    #expect(s.entries[0].loads == [140, 160, 200, 120] && s.entries[1].loads == nil)
    #expect(s.entries[0].loaded == 140 && s.entries[0].goal == 12)
    s.log(now: t)
    #expect(s.entries[0].loaded == 160 && s.restEnds == t.addingTimeInterval(180))
    // No rest before a drop.
    s.log(now: t)
    #expect(s.entries[0].loaded == 200 && s.restEnds == nil)
    // More on the heaviest set is more for what is left, and for next time. What is done stays.
    s.adjust(0, up: true)
    #expect(s.entries[0].weight == 205 && s.entries[0].loads == [140, 160, 205, 125])
    s.log(now: t)
    // On another set it is for that one alone.
    s.adjust(0, up: false)
    #expect(s.entries[0].weight == 205 && s.entries[0].loads == [140, 160, 205, 120])
    #expect(s.entries[0].isOpen(3) && !s.entries[0].isOpen(2))
    s.log(14, now: t)
    #expect(s.entries[0].isDone && s.entries[0].isFull && s.current == 1)
    let done = s.result(now: t).exercises
    #expect(done[0].reps == [12, 10, 6, 14] && done[0].weights == [140, 160, 205, 120] && done[0].weight == 205 && done[1].weights == nil)
    #expect(s.entries[0].best == (205, 6) && s.entries[0].moved == 1680 + 1600 + 1230 + 1680)
    // It can be set right after.
    s.put(0, 3, nil)
    #expect(s.entries[0].next == 3)
}

@Test func aPyramidCanBeADeload() {
    var s = LiftSession(task: "x", detail: pyramid(), rack: lb)
    s.makeDeload()
    #expect(s.entries[0].sets.count == 3 && s.entries[0].loads == [100, 110, 140] && s.entries[0].weight == 140)
    s.undoDeload()
    #expect(s.entries[0].loads == [140, 160, 200, 120] && s.entries[0].isOpen(3))
    // What is left of it may all be the same weight.
    var drop = LiftSession(task: "x", detail: pyramid([.init(percent: 100, reps: 8), .init(percent: 100, reps: 8), .init(percent: 70, reps: 12)]), rack: lb)
    drop.makeDeload()
    #expect(drop.entries[0].loads == nil && drop.entries[0].weight == 140 && drop.entries[0].sets.count == 2)
    s.fill()
    #expect(s.isDone && s.entries[0].sets == [12, 10, 6, 10] && s.entries[1].sets == [5, 5, 5, 5])
}

@Test func setsAreSaidShortly() {
    func said(_ work: [WorkSet]?) -> String { var d = pyramid(); d.exercises[0].work = work; return d.amount(d.exercises[0]) }
    func set(_ percent: Double, _ reps: Int, _ plus: Bool? = nil) -> WorkSet { .init(percent: percent, reps: reps, plus: plus) }
    #expect(said(nil) == "4×5  200 lb")
    #expect(said([set(70, 12), set(80, 10), set(100, 6)]) == "12, 10, 6  200 lb")
    #expect(said([set(100, 5), set(85, 8), set(85, 8), set(85, 8)]) == "1×5, 3×8  200 lb")
    #expect(said([set(50, 5), set(75, 5), set(100, 5)]) == "3×5  200 lb")
    #expect(said([set(65, 5), set(75, 5), set(85, 5, true)]) == "2×5, 1×5+  170 lb")
}

// MARK: - What there is to lift with

@Test func onlyWhatThereIsGetsLoaded() {
    var home = lb
    home.gear = Gear(plates: [.init(weight: 35, pairs: 1), .init(weight: 25, pairs: 2), .init(weight: 10, pairs: 1)], dumbbells: [10, 20, 35])
    // The heaviest first would leave 15 that is not there.
    #expect(home.plates(for: 145) == [25, 25])
    #expect(home.plates(for: 135) == [35, 10])
    #expect(home.plates(for: 45).isEmpty)
    // Lifted elsewhere.
    #expect(home.plates(for: 315) == [45, 45, 45])
    #expect(home.fit(150, "barbell") == 145 && home.fit(1000, "barbell") == 235 && home.fit(27, "dumbbell") == 20 && home.fit(27, "machine") == 27)
    #expect(home.next(145, up: true, "barbell") == 165 && home.next(235, up: true, "barbell") == 235 && home.next(45, up: false, "barbell") == 45)
    #expect(home.next(20, up: true, "dumbbell") == 35)
    #expect(home.working(150, adding: 5, "barbell") == (145, 20) && home.working(300, adding: 5, "barbell") == (235, 0) && lb.working(150, adding: 5, "barbell") == (150, 5))
    #expect(home.warmups(to: 185).allSatisfy { home.fit($0.weight, "barbell") == $0.weight })
    #expect(lb.next(145, up: true, "barbell") == 150 && lb.next(20, up: true, "dumbbell") == 22.5)

    var s = LiftSession(task: "x", detail: pyramid(), rack: home)
    #expect(s.entries[0].loads == [135, 165, 200, 115])
    s.adjust(0, up: true)
    #expect(s.entries[0].loads![0] == 145)
}
