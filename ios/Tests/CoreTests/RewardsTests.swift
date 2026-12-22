import Foundation
import Testing
@testable import Core

private func rewards(lifts: [Rewards.Best] = [], most: Double = 0, records: [String: Double] = [:], longest: Double? = nil) -> Rewards {
    Rewards(
        streak: .init(days: 0, best: 0, week: []), weeks: [], week: .init(workouts: 0, left: 0, lifted: 0, meters: 0), most: most, lifts: lifts,
        records: records.map { .init(key: $0.key, seconds: $0.value, day: "2026-12-01", id: "r-\($0.key)") }, longest: longest.map { .init(meters: $0, day: "2026-12-01", id: "l") }, medals: []
    )
}
private func best(_ name: String, _ weight: Double, _ reps: Int) -> Rewards.Best { .init(name: name, weight: weight, reps: reps, timed: false, day: "2026-12-01") }
private func session(_ reps: [[Int?]], names: [String] = ["Squat", "Bench"]) -> LiftSession {
    var s = LiftSession(task: "x", detail: lift(names, sets: 3), now: Date(timeIntervalSince1970: 0))
    for i in reps.indices { s.entries[i].sets = reps[i] }
    return s
}

@Test func aRecordIsMoreWeightOrMoreReps() {
    let e = session([[5, 4, nil], [nil, nil, nil]]).entries
    #expect(e[0].gain(over: best("Squat", 95, 5), unit: "lb") == "up 5 lb")
    #expect(e[0].gain(over: best("Squat", 100, 4), unit: "lb") == "1 more rep")
    #expect(e[0].gain(over: best("Squat", 100, 5), unit: "lb") == nil)
    #expect(e[0].gain(over: best("Squat", 105, 1), unit: "lb") == nil)
    // Nothing to beat, or nothing done.
    #expect(e[0].gain(over: nil, unit: "lb") == nil)
    let record = LiftRecord(e[0], over: best("Squat", 95, 5), unit: "lb", day: "2026-12-23")
    #expect(record?.new.line("lb") == "100 lb × 5" && record?.old.line("lb") == "95 lb × 5" && record?.gain == "up 5 lb")
    #expect(LiftRecord(e[0], over: best("Squat", 100, 5), unit: "lb", day: "2026-12-23") == nil)
    #expect(e[1].gain(over: best("Bench", 50, 5), unit: "lb") == nil)
}

@Test func theEndOfAWorkoutSaysWhatWasGoodAboutIt() {
    let end = Date(timeIntervalSince1970: 1800)
    let full = session([[5, 5, 5], [5, 5, 5]])
    let known = [best("Squat", 95, 5), best("Bench", 100, 5)]
    let r = LiftReport(full, rewards: rewards(lifts: known, most: 5000), now: end)
    #expect(r.title == "New record" && r.moved == 3000 && r.sets == 6 && r.reps == 30 && r.seconds == 1800)
    #expect(r.rows.map(\.gain) == ["up 5 lb", nil] && r.rows[0].sets == "3×5")
    let same = [best("Squat", 100, 5), best("Bench", 100, 5)]
    #expect(LiftReport(full, rewards: rewards(lifts: same, most: 2500), now: end).title == "Your biggest workout yet")
    #expect(LiftReport(full, rewards: rewards(lifts: same, most: 5000), isTired: true, now: end).title == "You showed up tired")
    #expect(LiftReport(full, rewards: rewards(lifts: same, most: 5000), now: end).title == "Every rep done")
    #expect(LiftReport(full, rewards: nil, now: end).title == "Every rep done")
    let some = LiftReport(session([[5, 5, 3], [nil, nil, nil]]), rewards: rewards(lifts: same, most: 5000), now: end)
    #expect(some.title == "Workout done" && some.rows.map(\.sets) == ["5, 5, 3"])
    var easy = full
    easy.isDeload = true
    #expect(LiftReport(easy, rewards: rewards(lifts: known), now: end).title == "Deload done")
}

@Test func aRunIsHeldAgainstTheOnesBefore() {
    let r = rewards(records: ["1mi": 480, "5k": 1600], longest: 6000)
    func title(_ meters: Double, _ efforts: [String: Double], _ r: Rewards?) -> String? { RunHonors(meters: meters, efforts: efforts, before: r).title }
    #expect(title(5200, ["1mi": 470, "5k": 1590], r) == "Fastest 5K yet")
    #expect(RunHonors(meters: 5200, efforts: ["1mi": 470, "5k": 1590, "1k": 200], before: r).keys == ["1mi", "5k"])
    #expect(title(10_100, ["5k": 1500, "10k": 3300], r) == "First 10K")
    #expect(title(7000, ["1mi": 470], r) == "Longest run yet")
    #expect(title(3000, ["1mi": 470], r) == "Fastest mile yet")
    #expect(title(3000, ["1mi": 500], r) == nil)
    #expect(title(3000, ["1mi": 500], rewards()) == nil && title(3000, ["1mi": 500], nil) == nil)
    #expect(RunHonors(id: "r-5k", now: r).keys == ["5k"])
}
