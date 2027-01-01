import Foundation
import Testing
@testable import Core

let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()

func task(_ id: String, day: String = "2026-12-22", _ minute: Int, until: Int, kind: String = "meal", status: CueTask.Status = .todo) -> CueTask {
    CueTask(id: id, day: day, minute: minute, until: until, minutes: 10, kind: kind, title: id, note: "", detail: .simple(steps: []), status: status, doneAt: nil)
}

/// What the app brings along is made by a real server, so it stands for what one sends.
private func demo(_ now: Moment, _ language: String = "en") throws -> Demo {
    try Demo(Data(contentsOf: ios("Cue/\(language).lproj/demo.json")), now: now)
}

/// A file of the app, from the folder it is in.
private func ios(_ path: String) -> URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../\(path)") }

@Test(arguments: ["Shared/Localizable", "Cue/InfoPlist", "Cue/AppShortcuts"])
func everythingIsAlsoInSpanish(_ name: String) throws {
    struct Catalog: Decodable {
        struct Unit: Decodable { var value: String? }
        struct Words: Decodable { var stringUnit: Unit? }
        struct Entry: Decodable { var shouldTranslate: Bool?; var localizations: [String: Words]? }
        var strings: [String: Entry]
    }
    /// The numbers and names that go in, whatever the order.
    func gaps(_ text: String) -> [String] { text.matches(of: #/%(?:\d+\$)?(lld|@|%)/#).map { String($0.1) }.sorted() }
    let all = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: ios("\(name).xcstrings"))).strings.filter { $0.value.shouldTranslate != false }
    #expect(!all.isEmpty)
    for (key, entry) in all {
        let es = entry.localizations?["es"], en = entry.localizations?["en"]?.stringUnit?.value ?? key
        #expect(es != nil, "\(key)")
        if let text = es?.stringUnit?.value { #expect(!text.isEmpty && gaps(text) == gaps(en), "\(key)") }
    }
}

@Test func theDemoIsTheSameInSpanish() throws {
    let now = Moment(day: "2026-12-24", minute: 300), en = try demo(now).snapshot, es = try demo(now, "es").snapshot
    #expect(en.tasks.map(\.id) == es.tasks.map(\.id) && en.tasks.map(\.kind) == es.tasks.map(\.kind))
    #expect(en.kitchen.map(\.key) == es.kitchen.map(\.key) && en.targets == es.targets)
    #expect(es.tasks.contains { $0.title == "Desayuno" || $0.note == "Desayuno" })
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
    #expect(byMonth(lifts.lifts, today: "2027-01-24", day: \.day).map(\.name) == ["January", "December 2026", "November 2026"])
    let entry = LiftItem.Entry(name: "Row", weight: 50, target: 8, reps: [8, 8, 0], weights: [40, 50, 60], equipment: "dumbbell")
    #expect(entry.top == 50 && entry.moved == 2 * (320 + 400) && entry.line == "8, 8")
    #expect(LiftItem.line([60, 60], timed: true) == "2×60s" && LiftItem.line([0, 0], timed: false) == "Not done")
}

@Test func everySetCanBePutRight() {
    func sets(_ all: (Double, Int)..., at: [Double?] = [1, 2, nil]) -> [LiftItem.Entry.Done] { zip(all, at).map { .init(set: .init(weight: $0.0, reps: $0.1), at: $1) } }
    let entry = LiftItem.Entry(name: "Squat", weight: 135, target: 5, reps: [5, 5], at: [1, 2])
    #expect(entry.corrected(warmups: [], sets: sets((135, 5), (135, 5))) == entry)
    // All at another weight is another working weight. One lighter set is not.
    let heavier = entry.corrected(warmups: [], sets: sets((145, 5), (145, 4)))
    #expect(heavier.weight == 145 && heavier.weights == nil && heavier.reps == [5, 4] && heavier.at == [1, 2])
    let lighter = entry.corrected(warmups: [], sets: sets((135, 5), (115, 5), (115, 5)))
    #expect(lighter.weight == 135 && lighter.weights == [135, 115, 115] && lighter.at == [1, 2, nil])
    // Without the first, the other keeps its time.
    #expect(entry.corrected(warmups: [], sets: sets((135, 5), at: [2])).at == [2])
    // Back to one weight, it still says so for every set, or the server would keep the old ones.
    #expect(lighter.corrected(warmups: [], sets: sets((135, 5))).weights == [135])
    // With all of them lighter than the working weight, that stays.
    let light = LiftItem.Entry(name: "Squat", weight: 200, target: 5, reps: [5], weights: [170], warmups: [.init(weight: 45, reps: 5)])
    let fixed = light.corrected(warmups: sets((45, 0)), sets: sets((175, 5)))
    #expect(fixed.weight == 200 && fixed.weights == [175] && fixed.warmups == [])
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
    let out = list.applying([Action(op: "move", task: "a", minute: 350), Action(op: "done", task: "b"), Action(op: "undo", task: "b"), Action(op: "done", task: "gone")])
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
    // Kilos are 20, 10, 5 and 2.5. What was lifted elsewhere still shows as it was.
    let kg = Rack(bar: 20, unit: "kg")
    #expect(kg.plates(for: 95) == [20, 10, 5, 2.5] && kg.plates(for: 120) == [20, 20, 10] && kg.plates(for: 62.5) == [20, 1.25])
    #expect(kg.next(60, up: true, "barbell") == 65 && kg.next(20, up: false, "barbell") == 20 && kg.fit(62.5, "barbell") == 60)
    #expect(kg.working(60, adding: 2.5, "barbell") == (60, 5) && kg.warmups(to: 100).allSatisfy { $0.weight.truncatingRemainder(dividingBy: 5) == 0 })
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

@Test func keepsTimeWithoutAPosition() {
    func step(_ s: Double?, _ m: Double? = nil) -> RunDetail.Step { .init(kind: "hard", label: "", seconds: s, meters: m, cue: "") }
    let start = Date(timeIntervalSince1970: 1_000_000)
    var r = RunRecorder(steps: [step(60), step(30), step(nil, 400), step(60)], splitMeters: 1000, now: start)
    // Asleep in between, so it is further on than the next one.
    #expect(r.advance(at: start + 100) == [.step(2)])
    #expect(r.advance(at: start + 300).isEmpty && r.stepLeft(at: start + 300).meters == 400)
    #expect(r.skip(now: start + 300) == [.step(3)] && r.stepLeft(at: start + 310).seconds == 50)
    #expect(r.advance(at: start + 361) == [.stepsDone] && r.skip(now: start + 362).isEmpty)
    #expect(r.seconds(at: start + 400) == 400)
}

@Test func saysWhenHalfIsDone() {
    func detail(_ meters: Double, _ steps: (Double?, Double?)...) -> RunDetail { .init(run: "easy", meters: meters, steps: steps.map { .init(kind: "steady", label: "", seconds: $0.0, meters: $0.1, cue: "") }) }
    typealias Half = RunRecorder.Half
    let far = detail(3000, (nil, 3000)), parts = detail(3000, (60, nil), (180, nil))
    #expect(Half(of: far, minutes: 20, onTreadmill: false) == .meters(1500) && Half(of: far, minutes: 20, onTreadmill: true) == .seconds(600))
    #expect(Half(of: parts, minutes: 5, onTreadmill: false) == .seconds(120) && Half(of: far, minutes: nil, onTreadmill: true) == nil)

    var track = Track()
    var r = RunRecorder(steps: far.steps, splitMeters: 1000, half: .meters(150), now: track.t)
    #expect(track.go(&r, seconds: 100, speed: 3) == [.halfway] && r.half == nil)

    let start = Date(timeIntervalSince1970: 1_000_000)
    r = RunRecorder(steps: parts.steps, splitMeters: 1000, half: .seconds(120), now: start)
    let ahead = r.ahead(from: start + 10)
    #expect(ahead.map(\.event) == [.step(1), .halfway, .stepsDone] && ahead.map(\.at) == [start + 60, start + 120, start + 240])
    // On to the next part early, the end comes earlier.
    _ = r.skip(now: start + 20)
    #expect(r.ahead(from: start + 20).map(\.at) == [start + 120, start + 200])
    r.pause(now: start + 30)
    #expect(r.ahead(from: start + 30).isEmpty)
    r.resume(now: start + 90)
    #expect(r.ahead(from: start + 90).map(\.at) == [start + 180, start + 260])
    var late = r
    #expect(r.advance(at: start + 181) == [.halfway] && r.advance(at: start + 182).isEmpty)
    // Slept through it.
    #expect(late.advance(at: start + 230).isEmpty && late.half == nil)
}

@Test func historyHasEveryDayOnce() {
    func on(_ day: String, _ id: String) -> CueTask { var t = task(id, 600, until: 700); t.day = day; return t }
    let history = History(tasks: [on("2026-11-02", "a"), on("2026-12-20", "old")])
    let live = [on("2026-12-20", "new"), on("2026-12-26", "today"), on("2026-12-27", "next")]
    #expect(history.past(with: live, today: "2026-12-26").map(\.id) == ["a", "new"])
}

@Test func aWorkoutChangesForTheDay() {
    let rack = Rack(bar: 45, unit: "lb")
    func entry(_ name: String, _ weight: Double, work: [WorkSet]? = nil) -> LiftDetail.Entry { .init(name: name, equipment: "barbell", sets: work?.count ?? 5, reps: 5, repsMax: 8, timed: false, rest: 180, weight: weight, warmups: [], note: "Again", work: work) }
    let d = LiftDetail(workout: "A", unit: "lb", exercises: [entry("Squat", 225), entry("Bench", 185), entry("Row", 135, work: [.init(percent: 80, reps: 5), .init(percent: 100, reps: 3)])])
    var t = task("lift", 1060, until: 1275)
    t.detail = .lift(d)
    func after(_ all: (String?, Tweak?)...) -> LiftDetail? {
        guard case .lift(let d) = [t].applying(all.map { Action(op: "tweak", task: "lift", key: $0.0, tweak: $0.1) }, rack: rack)[0].detail else { return nil }
        return d
    }
    func same(_ weight: Double, _ reps: Int, _ count: Int) -> [LiftSet] { Array(repeating: LiftSet(weight: weight, reps: reps), count: count) }
    let squat = d.exercises[0], row = d.exercises[2]
    let light = after(("Squat", Tweak(gone: true)), ("Bench", Tweak(sets: same(115, 6, 4))), ("Bench", Tweak(sets: same(135, 6, 3))))
    #expect(light?.exercises.map(\.name) == ["Bench", "Row"] && light?.planned == d.exercises)
    #expect(light?.exercises[0].scheme == "3×6" && light?.exercises[0].warmups == rack.warmups(to: 135))
    // An empty field is no weight, and the same numbers are no change. What is typed is what can be loaded.
    #expect(squat.change(to: same(0, 5, 5), rack: rack) == nil && squat.change(to: same(225, 0, 5), rack: rack) == nil && squat.change(to: [], rack: rack) == nil)
    #expect(squat.change(to: same(225, 5, 5), rack: rack) == nil && squat.change(to: same(226, 5, 5), rack: rack) == nil)
    #expect(squat.change(to: same(201, 5, 5), rack: rack) == Tweak(sets: same(200, 5, 5)))
    // Other reps leave a weight alone that no rack has.
    var curl = entry("Curl", 30)
    curl.repsMax = nil
    #expect(curl.change(to: same(30, 8, 5), rack: rack) == Tweak(sets: same(30, 8, 5)))
    var plank = entry("Plank", 0)
    plank.equipment = "bodyweight"
    #expect(plank.change(to: same(0, 60, 2), rack: rack) == Tweak(sets: same(0, 60, 2)))
    // Each set as it was chosen, also where it is no share of the heaviest that can be loaded.
    #expect(row.each(rack) == [LiftSet(weight: 110, reps: 5), LiftSet(weight: 135, reps: 3)])
    let own = [LiftSet(weight: 95, reps: 8), LiftSet(weight: 115, reps: 5), LiftSet(weight: 140, reps: 3)]
    let mixed = after(("Squat", Tweak(sets: own)))!.exercises[0]
    #expect(mixed.each(rack) == own && mixed.weight == 140 && mixed.scheme == "8, 5, 3" && mixed.warmups == rack.warmups(to: 95))
    #expect(mixed.loads(at: 70, rack)?.last == 70 && mixed.loads(at: 70, rack)?.first == 50)
    #expect(after(("Row", Tweak(sets: own)), ("Row", Tweak(sets: row.each(rack))))?.exercises[2].work == row.work)
    #expect(after(("Squat", Tweak(sets: same(95, 5, 5))), (nil, nil)) == d)
    #expect(light?.isTweaked == true)
    #expect(after(("Squat", Tweak(gone: true)), ("Bench", Tweak(gone: true)), ("Row", Tweak(gone: true)))?.exercises.map(\.name) == ["Row"])

    let s = StretchDetail(holds: [.init(name: "Frog", cue: "", seconds: 60, sides: false), .init(name: "Pigeon", cue: "", seconds: 45, sides: true)])
    #expect(s.tweaked("Frog", Tweak(gone: true)).tweaked("Pigeon", Tweak(seconds: 20)).holds.map(\.seconds) == [20])
    #expect(s.tweaked("Frog", Tweak(seconds: 20)).untweaked == s)
    // Put back by hand, there is nothing to undo.
    let once = s.tweaked("Frog", Tweak(seconds: 20))
    #expect(once.isTweaked && !once.tweaked("Frog", Tweak(seconds: 60)).isTweaked && !s.isTweaked)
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
    #expect(Format.planned(3219, imperial: true) == "2mi" && Format.planned(5633, imperial: true) == "3.5mi" && Format.planned(42_195, imperial: true, places: 2) == "26.22mi")
    #expect(Format.sentences(["2 mi", "", "Slow enough to talk."]) == "2 mi. Slow enough to talk." && Format.sentences(["So keep it easy.", "Slow."]) == "So keep it easy. Slow." && Format.sentences(["5×5"]) == "5×5")
    #expect(Format.dates("2027-01-10", "2027-01-10") == Format.date("2027-01-10") && !Format.dates("2026-12-31", "2027-01-02").contains("202"))
    #expect(Format.number(187.5) == "187.5" && Format.number(45) == "45")
    #expect(Format.weight(79.4, imperial: true) == "175lb")
}

@Test func rewritesTimesTheWayThePhoneIsSet() {
    #expect(Format.times("Lights out at 10:15 PM") == "Lights out at \(Format.clock(1335))")
    #expect(Format.glued("Weigh 8.5 oz in 2 bowls") == "Weigh 8.5oz in 2\u{A0}bowls")
    #expect(Format.glued("2 cans · 615 g, 3 green") == "2\u{A0}cans\u{A0}· 615g, 3\u{A0}green" && Format.close("1½ lb, 10 fl oz, 6 mi, 3 large, 2 minutes, 9 min") == "1½lb, 10fl oz, 6mi, 3 large, 2 minutes, 9m" && Format.grams(137.6) == "138g")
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
    let fives = Rack(bar: 20, unit: "kg", warmup: [0, 55, 75, 90].map { .init(percent: $0, reps: 5) })
    #expect(fives.warmups(to: 90) == [20, 50, 65, 80].map { .init(weight: $0, reps: 5) } && fives.warmups(to: 90, isWarm: true).first?.weight == 50)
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
    #expect(said(nil) == "4×5  200lb")
    #expect(said([set(70, 12), set(80, 10), set(100, 6)]) == "12, 10, 6  200lb")
    #expect(said([set(100, 5), set(85, 8), set(85, 8), set(85, 8)]) == "1×5, 3×8  200lb")
    #expect(said([set(50, 5), set(75, 5), set(100, 5)]) == "3×5  200lb")
    #expect(said([set(65, 5), set(75, 5), set(85, 5, true)]) == "2×5, 1×5+  170lb")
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

private func calendar(_ zone: String) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: zone)!; return c }

private struct Almanac { let day: String, latitude: Double, longitude: Double, zone: String, rise: Int, set: Int }

@Test func theSunIsTheOneOutside() throws {
    let almanac: [Almanac] = [
        .init(day: "2026-12-21", latitude: 40.7, longitude: -74, zone: "America/New_York", rise: 437, set: 992),
        .init(day: "2026-06-21", latitude: 40.7, longitude: -74, zone: "America/New_York", rise: 325, set: 1231),
        .init(day: "2026-06-21", latitude: 51.5, longitude: -0.1, zone: "Europe/London", rise: 283, set: 1281),
        .init(day: "2026-12-21", latitude: -33.9, longitude: 151.2, zone: "Australia/Sydney", rise: 341, set: 1205),
        // It goes down after midnight.
        .init(day: "2026-06-21", latitude: 64.1, longitude: -21.9, zone: "Atlantic/Reykjavik", rise: 175, set: 1444),
    ]
    for a in almanac {
        let d = try #require(Daylight(day: a.day, at: Place(latitude: a.latitude, longitude: a.longitude), calendar: calendar(a.zone)))
        #expect(abs(d.rise - a.rise) <= 3 && abs(d.set - a.set) <= 3, "\(a.zone): \(d)")
        #expect(!d.isUp(d.rise - 1) && d.isUp(d.rise) && d.isUp(d.set - 1) && !d.isUp(d.set))
        #expect(d.left(d.rise) == d.length && d.left(d.set - 1) == 1 && d.left(d.set) == nil)
        // The next day's, late in a long evening.
        #expect(d.left(d.rise + 1440) == d.length)
    }
}

@Test func theSunOnDaysThatAreUnlikeOthers() throws {
    let tromso = Place(latitude: 69.6, longitude: 18.9), oslo = calendar("Europe/Oslo")
    #expect(Daylight(day: "2026-06-21", at: tromso, calendar: oslo) == nil && Daylight(day: "2026-12-21", at: tromso, calendar: oslo) == nil)
    // The day the clocks go forward: an hour later, and no more than that.
    let york = Place(latitude: 40.7, longitude: -74), zone = calendar("America/New_York")
    let before = try #require(Daylight(day: "2026-03-07", at: york, calendar: zone)), after = try #require(Daylight(day: "2026-03-08", at: york, calendar: zone))
    #expect((57...60).contains(after.rise - before.rise) && (60...63).contains(after.set - before.set))
}

@Test func theSunIsOnTheHorizonWhenItRisesAndSets() {
    // Up half an hour before waking, and down some hours before bed.
    let c = Course(Daylight(wake: 390, bed: 1335), wake: 390, bed: 1335)
    #expect(c.rise < 0 && c.crossings.count == 1 && abs(c.crossings[0] - c.set) < 1e-9)
    #expect(c.phase(0).isUp && !c.phase(1).isUp)
    #expect(abs(c.phase(c.set - 1e-9).at - 1) < 1e-6 && abs(c.phase(c.set + 1e-9).at + 1) < 1e-6)
    #expect(abs(c.phase((c.rise + c.set) / 2).at) < 1e-9)
    // The moon goes down where the sun comes up.
    #expect(abs(c.phase(c.rise - 1e-9).at - 1) < 1e-6 && !c.phase(c.rise - 1e-9).isUp)
}

@Test func theDemoHasNightsAndWorkouts() throws {
    var d = try demo(Moment(day: "2027-01-24", minute: 600))
    let sleep = try JSONDecoder().decode(Sleep.self, from: d.answer("sleep", nil)!)
    #expect(sleep.last(7, today: "2027-01-24").count == 7 && sleep.nights.count > 25)
    #expect(sleep.nights.allSatisfy { n in n.bed()! < 60 && n.woke()! > 360 && n.woke()! - n.bed()! >= n.minutes })
    let all = try JSONDecoder().decode(Workouts.self, from: d.answer("workouts", nil)!)
    #expect(all.workouts.count == d.lifts.count + d.running.runs.count && all.weeks.count == d.running.weeks.count && all.weeks.contains { $0.count > 2 && $0.minutes > 60 })
    #expect([Night]().average(\.minutes) == nil && [Night(day: "a", minutes: 400), Night(day: "b", minutes: 500, hrv: 50)].average(\.hrv) == 50)
}

@Test func anotherSetCanBeLookedAt() {
    let rack = Rack(bar: 45, unit: "lb")
    var d = lift(["Squat"], sets: 3)
    d.exercises[0].warmups = rack.warmups(to: 225)
    d.exercises[0].weight = 225
    var s = LiftSession(task: "t", detail: d, rack: rack)
    let work = LiftSession.Look(entry: 0, isWarmup: false, set: 0), third = LiftSession.Look(entry: 0, isWarmup: true, set: 2)
    #expect(s.entries[0].loaded(nil) == 45 && s.entries[0].loaded(s.shown(work, of: 0)) == 225 && s.entries[0].loaded(s.shown(third, of: 0)) == 170)
    // What is next anyway is no look, nor is one at another exercise.
    #expect(s.shown(.init(entry: 0, isWarmup: true, set: 0), of: 0) == nil && s.shown(work, of: 1) == nil && s.shown(.init(entry: 0, isWarmup: true, set: 9), of: 0) == nil)
    s.log(warmup: 2)
    #expect(s.entries[0].warmed == 3 && s.entries[0].isWarming && s.restEnds == nil)
    s.log(warmup: 3)
    #expect(!s.entries[0].isWarming && s.restEnds != nil && s.shown(work, of: 0) == nil)
    s.log()
    // Back at the warm-up afterwards, nothing is undone.
    #expect(s.entries[0].loaded(s.shown(third, of: 0)) == 170 && s.entries[0].loaded(nil) == 225 && s.entries[0].sets[0] == 5)
}

@Test func aFinishedExerciseMakesWay() {
    var s = LiftSession(task: "t", detail: lift(["Squat", "Press", "Row"], sets: 1))
    s.goOn()
    #expect(s.current == 0)
    // On its circle it stays, so that reps can be taken off, until told to go on.
    s.tap(0, 0); s.tap(0, 0)
    #expect(s.current == 0 && s.entries[0].sets == [4])
    s.goOn()
    #expect(s.current == 1)
    // Past the end it goes back to what was left out, and with nothing left it stays.
    s.current = 2; s.tap(2, 0); s.goOn()
    #expect(s.current == 1)
    s.tap(1, 0); s.goOn()
    #expect(s.current == 1 && s.isDone)
}

@Test func thePlaceIsKeptAndMovesWithTheClocks() throws {
    func calendar(_ zone: String) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: zone)!; return c }
    let york = Place(latitude: 40.7, longitude: -74, zone: TimeZone(identifier: "America/New_York")), plain = Place(latitude: 40.7, longitude: -74)
    // At home nothing changes, in winter or in summer.
    for day in ["2026-12-23", "2026-07-01"] {
        #expect(Daylight(day: day, at: york, calendar: calendar("America/New_York")) == Daylight(day: day, at: plain, calendar: calendar("America/New_York")))
    }
    // In another zone the sun is still up by day: within the hour of what it is in Los Angeles.
    let there = try #require(Daylight(day: "2026-12-23", at: york, calendar: calendar("America/Los_Angeles")))
    let angeles = try #require(Daylight(day: "2026-12-23", at: Place(latitude: 34.05, longitude: -118.24), calendar: calendar("America/Los_Angeles")))
    #expect(abs(there.set - angeles.set) < 60 && abs(there.rise - angeles.rise) < 60)
    // One kept from before it said its zone is read as it was.
    #expect(try JSONDecoder().decode(Place.self, from: Data(#"{"latitude":40.7,"longitude":-74}"#.utf8)) == plain)
}

@Test func onlyTheWarmupThatWasDoneIsKept() {
    var s = LiftSession(task: "t", detail: LiftDetail(workout: "A", unit: "kg", exercises: [.init(name: "Squat", equipment: "barbell", sets: 2, reps: 5, repsMax: nil, timed: false, rest: 180, weight: 100, warmups: Rack(bar: 20, unit: "kg").warmups(to: 100), note: "")]))
    let all = s.entries[0].warmups
    #expect(all.count > 2)
    s.log(); s.skipWarmup(); s.skipWarmup()
    #expect(!s.entries[0].isWarming && s.result().exercises[0].warmups == Array(all.prefix(1)))
    // Another weight does not bring the rest of it back.
    s.load(0, 140)
    #expect(!s.entries[0].isWarming)
    // After all, from where it was left.
    s.tapWarmup(0, 2)
    #expect(s.entries[0].isWarming && s.entries[0].warmed == 1)
    s.log(); s.load(0, 100); s.skipWarmup(); s.log()
    #expect(s.result().exercises[0].warmups?.count == 2)
}

@Test func theMoonIsTheOneOutside() {
    func moon(_ utc: String, _ place: Place? = nil) -> Moon { Moon(at: ISO8601DateFormatter().date(from: utc)!, from: place) }
    /// How far apart on the round, in days.
    func off(_ moon: Moon, _ phase: Double) -> Double { let d = abs(moon.phase - phase); return min(d, 1 - d) * 29.53 }
    #expect(off(moon("2024-04-08T18:21:00Z"), 0) < 0.15)
    #expect(off(moon("2025-03-14T06:55:00Z"), 0.5) < 0.15)
    #expect(off(moon("2026-12-24T01:28:00Z"), 0.5) < 0.15)
    // Growing it is lit on the right, in the north.
    #expect(moon("2025-03-07T00:00:00Z").isLitRight && !moon("2025-03-20T00:00:00Z").isLitRight)
    #expect(!moon("2025-03-07T00:00:00Z", Place(latitude: -33.9, longitude: 151.2)).isLitRight)
}

@Test func thePulseOfAWorkout() throws {
    #expect(Pulse([.init(seconds: 0, bpm: 90, high: 92)]) == nil)
    let pulse = try #require(Pulse([(30, 120, 125), (0, 100, 104), (60, 140, 151), (90, 120, 122)].map { .init(seconds: $0.0, bpm: $0.1, high: $0.2) }))
    #expect(pulse.average == 120 && pulse.highest == 151 && pulse.beats.first?.bpm == 100)
    #expect(Pulse.step(2000) == 20 && Pulse.step(60) == 10)
    #expect(pulse.isSteady(over: 60) && !pulse.isSteady(over: 2000))
}

@Test func periodsAreReadFromOtherApps() throws {
    func read(_ text: String) throws -> [String: Int] { Dictionary(uniqueKeysWithValues: try CycleFile.read(Data(text.utf8), today: "2026-12-22").map { ($0.day, $0.flow) }) }
    let flo = #"{"operationalData":{"cycles":[{"period_start_date":"2026-11-20 00:00:00.0","period_end_date":"2026-11-22 00:00:00.0","period_intensity":"{\"0\":1,\"1\":3}"},{"period_start_date":"2026-12-20","period_end_date":"2027-02-20"},{"period_start_date":null}]}}"#
    #expect(try read(flo) == ["2026-11-20": 2, "2026-11-21": 4, "2026-11-22": 3, "2026-12-20": 3, "2026-12-21": 3, "2026-12-22": 3])
    let clue = #"[{"date":"2026-12-01","type":"period","value":{"option":"very_heavy"}},{"date":"2026-12-02","type":"period","value":[{"option":"light"}]},{"date":"2026-12-03","type":"spotting","value":{}},{"date":"2026-12-04","type":"pain","value":{"option":"heavy"}}]"#
    #expect(try read(clue) == ["2026-12-01": 4, "2026-12-02": 2, "2026-12-03": 1])
    let drip = "date,note.value,bleeding.value\n2026-12-05,\"tired, sore\",2\n2026-12-06,,0\n2026-12-07,,\n"
    #expect(try read(drip) == ["2026-12-05": 3, "2026-12-06": 1])
    #expect(throws: CycleFile.Unknown.self) { try read("{}") }
    #expect(throws: CycleFile.Unknown.self) { try read("hello") }
}

@Test func setsKeepWhenTheyWereDone() throws {
    let entry = LiftDetail.Entry(name: "Squat", equipment: "barbell", sets: 2, reps: 5, repsMax: nil, timed: false, rest: 180, weight: 135, warmups: [.init(weight: 45, reps: 5), .init(weight: 95, reps: 5)], note: "")
    let start = Date(timeIntervalSince1970: 1_000_000)
    var s = LiftSession(task: "t", detail: LiftDetail(workout: "A", unit: "lb", exercises: [entry]), now: start)
    s.log(now: start + 60)
    s.log(now: start + 120)
    s.log(now: start + 300)
    s.put(0, 1, 4, now: start + 600)
    let result = s.result(now: start + 700).exercises[0]
    #expect(result.warmAt == [1_000_060_000, 1_000_120_000])
    #expect(result.at == [1_000_300_000, 1_000_600_000])
    #expect(s.lastDone == start + 600)
    s.put(0, 1, nil)
    #expect(s.result().exercises[0].at == [1_000_300_000, nil])
    let item = LiftItem(id: "x", day: "2026-12-22", name: "A", startedAt: start.epoch, endedAt: (start + 700).epoch, unit: "lb", deload: false, exercises: [.init(name: "Squat", weight: 135, target: 5, reps: [5, 4], at: result.at, warmAt: result.warmAt)])
    #expect(item.marks.map(\.name) == ["Squat, warm-up 1", "Squat, warm-up 2", "Squat, set 1", "Squat, set 2"])
    #expect(item.marks.last?.seconds == 600)
    let pulse = try #require(Pulse((0..<70).map { .init(seconds: Double($0) * 10, bpm: 100 + Double($0), high: 105 + Double($0)) }))
    #expect(pulse.peaks(item.marks).map(\.bpm) == [168])
    #expect(pulse.bpm(at: 15) == 101.5)
    #expect(Pulse.mark(near: 310, in: item.marks, within: 25)?.name == "Squat, set 1")
    #expect(Pulse.mark(near: 400, in: item.marks, within: 25) == nil)
}

@Test func stopsOfARunAreFound() {
    // Still for a minute halfway.
    let points = (0...400).map { i -> [Double] in let t = Double(i * 5), moving = i <= 200 ? t : t - 55; return [i <= 200 ? t : t + 5, 45, 7 + moving * 0.00004, 10, moving, moving * 3] }
    let stats = RunStats(points: points, splitMeters: 1000)
    #expect(stats.stops.count == 1 && stats.stops[0].lowerBound == 1000)
    #expect(stats.splits.first.map { abs($0.at - 1000 / 3) < 1 } == true)
}

@Test func theNearestIsFoundAndTheLastNightsAre() {
    #expect([1.0, 4, 9].nearest(6) { $0 } == 4 && [Double]().nearest(6) { $0 } == nil)
    let sleep = Sleep(nights: ["2026-12-15", "2026-12-16", "2026-12-22", "2026-12-23"].map { Night(day: $0, minutes: 480) })
    #expect(sleep.last(7, today: "2026-12-22").map(\.day) == ["2026-12-16", "2026-12-22"])
}

@Test func aLiftFindsItsAnimationByWhateverItIsCalled() {
    // No two go by the same words, which would leave it to chance.
    #expect(Moves.names.allSatisfy { id, names in names.allSatisfy { Moves.id(for: $0) == id } })
    #expect(["Squat", "sentadilla"].map { Moves.id(for: $0, equipment: "barbell") } == ["back-squat", "back-squat"])
    #expect(["Pullups", "Pull-up", "Weighted Pull-ups", "Dominadas"].allSatisfy { Moves.id(for: $0, equipment: "bodyweight") == "pull-up" })
    #expect(["DB RDL", "Dumbbell Romanian Deadlifts", "Peso muerto rumano con mancuernas"].allSatisfy { Moves.id(for: $0) == "dumbbell-romanian-deadlift" })
    #expect(Moves.id(for: "Single Arm DB Row (each side)", equipment: "dumbbell") == "dumbbell-row")
    // What it is done with decides, and none is better than the wrong one.
    #expect(["dumbbell", "barbell", "machine", "bodyweight"].map { Moves.id(for: "Bench Press", equipment: $0) } == ["dumbbell-bench-press", "bench-press", nil, nil])
    #expect(["Front Squat", "Incline Push-Up", "Kneeling Side Plank", "Sumo Deadlift", ""].allSatisfy { Moves.id(for: $0) == nil })
    #expect(Moves.id(for: "Deep squat") == "squat" && Moves.id(for: "Piernas en la pared") == "legs")
}

@Test func windingDownEndsTheDay() {
    func task(_ id: String, _ kind: String, _ day: String, _ minute: Int, _ status: CueTask.Status = .todo) -> CueTask {
        CueTask(id: id, day: day, minute: minute, until: 1680, minutes: 10, kind: kind, title: id, note: "", detail: .simple(steps: []), status: status, doneAt: nil)
    }
    let late = Moment(day: "2026-12-22", minute: 1420)
    let list = [task("stretch", "stretch", "2026-12-22", 1390), task("sleep", "sleep", "2026-12-22", 1415), task("up", "wake", "2026-12-23", 540)]
    #expect(list.focus(at: late)?.task.id == "sleep")
    let slept = [list[0], task("sleep", "sleep", "2026-12-22", 1415, .done), list[2]]
    #expect(slept.focus(at: late)?.task.id == "up" && slept.open.map(\.id) == ["up"])
}

@Test func followsATreadmill() {
    let easy = Belt(of: "easy", speed: 9, incline: 1), hard = Belt(of: "hard", speed: 12.6, incline: 1), walk = Belt(of: "walk", speed: 5.4, incline: 1)
    func step(_ kind: String, _ s: Double?, _ m: Double? = nil, _ belt: Belt) -> RunDetail.Step { .init(kind: kind, label: kind, seconds: s, meters: m, cue: "", belt: belt) }
    let start = Date(timeIntervalSince1970: 1_000_000)
    let parts = [step("warm", 60, nil, easy), step("hard", 40, nil, hard), step("easy", 40, nil, walk), step("hard", 40, nil, hard)]
    var r = RunRecorder(steps: parts, splitMeters: 1000, onBelt: true, now: start)
    #expect(r.ahead(from: start).map(\.at) == [start + 60, start + 100, start + 140, start + 180])
    #expect(r.advance(at: start + 49).isEmpty && r.advance(at: start + 50.5) == [.soon(1)] && r.advance(at: start + 52).isEmpty)
    #expect(r.advance(at: start + 60) == [.step(1)] && r.meters == 150)
    // A little slower than planned, and so is the next one of the sort.
    r.set(Belt(of: "hard", speed: 10.8, incline: 1), now: start + 80)
    #expect(r.steps[3].belt?.speed == 10.8 && r.steps[2].belt == walk)
    // Asleep through all of the rest.
    #expect(r.advance(at: start + 300) == [.stepsDone])
    #expect(r.laps?.map(\.seconds) == [60, 20, 20, 40, 40])
    #expect(abs(r.meters - (150 + 70 + 60 + 60 + 120)) < 0.01)

    // By the distance: a kilometre at 9 km/h, with a break that does not count.
    r = RunRecorder(steps: [step("steady", nil, 1000, easy)], splitMeters: 1000, half: .meters(500), onBelt: true, now: start)
    #expect(r.ahead(from: start).map(\.event) == [.halfway, .stepsDone] && r.ahead(from: start).map(\.at) == [start + 200, start + 400])
    #expect(r.advance(at: start + 100).isEmpty)
    r.pause(now: start + 100); r.resume(now: start + 160)
    #expect(r.advance(at: start + 260) == [.halfway] && r.advance(at: start + 459).isEmpty && r.advance(at: start + 460) == [.stepsDone])
    #expect(r.meters == 1000)
}

@Test func treadmillsCountInTenths() {
    let b = Belt(of: "easy", speed: 7.4 * 1.609344, incline: 1)
    #expect(Format.belt(b, imperial: true) == "7.4mph · 1%" && Format.belt(b.faster(1, imperial: true), imperial: true) == "7.5mph · 1%")
    #expect(Format.belt(b.steeper(1), imperial: true) == "7.4mph · 1.5%" && b.steeper(-9).incline == 0)
    let d = RunDetail(run: "easy", meters: 4023, steps: [.init(kind: "steady", label: "Easy", seconds: nil, meters: 4023, cue: "", belt: b)], treadmill: true)
    var out = d
    out.treadmill = false
    #expect(d.amount(d.parts[0], imperial: true) == "7.4mph · 1%  2.5mi" && out.amount(d.parts[0], imperial: true) == "2.5mi")
}

@Test func runsCanBeChangedForTheDay() throws {
    func step(_ kind: String, _ label: String, _ seconds: Double, _ speed: Double) -> RunDetail.Step { .init(kind: kind, label: label, seconds: seconds, meters: nil, cue: "", belt: Belt(of: kind, speed: speed, incline: 1)) }
    let d = RunDetail(run: "quality", meters: 3000, steps: [step("warm", "Warm up", 600, 7.2), step("hard", "Hard 1 of 2", 180, 10.8), step("easy", "Recover", 90, 3.6), step("hard", "Hard 2 of 2", 180, 10.8)], treadmill: true)
    #expect(d.parts.map(\.name) == ["Warm up", "2 × hard", "Easy between"] && d.parts.map(\.count) == [1, 2, 1])
    let hard = d.parts[1]
    #expect(hard.change(seconds: 180, meters: nil, speed: nil, incline: nil) == nil && hard.change(seconds: 0, meters: nil, speed: nil, incline: nil) == nil && hard.change(seconds: 180, meters: nil, speed: 40, incline: nil) == nil)
    let new = d.tweaked("hard", try #require(hard.change(seconds: 240, meters: nil, speed: 14.4, incline: nil)))
    #expect(new.steps.map(\.seconds) == [600, 240, 90, 240] && new.steps[3].belt == Belt(of: "hard", speed: 14.4, incline: 1))
    // Twice 960m instead of twice 540m.
    #expect(abs(new.meters - 3840) < 0.01 && new.isTweaked && new.untweaked.steps == d.steps && !new.untweaked.isTweaked)
    #expect(!new.tweaked("hard", Tweak(seconds: 180, speed: 10.8, incline: 1)).isTweaked)
}

@Test func amountsAreOneOfTheTwo() {
    let rice = Item(name: "Rice", amount: "1⅔ cups · 235 g"), oil = Item(name: "Oil", amount: "1¼ tsp")
    #expect(rice.hasBoth && rice.shown(byWeight: true).amount == "235 g" && rice.shown(byWeight: false).amount == "1⅔ cups")
    #expect(!oil.hasBoth && oil.shown(byWeight: true) == oil)
}

@Test func liftsAddUp() {
    func lift(_ name: String, _ points: [(String, Double)]) -> Trends.Lift { .init(name: name, weight: 0, points: points.map { Point(day: $0.0, value: $0.1) }) }
    let lifts = [lift("Squat", [("2026-01-01", 100), ("2026-01-05", 110)]), lift("Row", [("2026-01-03", 60), ("2026-01-05", 65)])]
    // Not before there is something of both.
    #expect(lifts.together == [Point(day: "2026-01-03", value: 160), Point(day: "2026-01-05", value: 175)])
    #expect([Trends.Lift]().together.isEmpty)
}
