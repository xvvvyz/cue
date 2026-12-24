import Foundation

/// Where in her cycle someone is, as the server works it out. None of it when it is not tracked.
struct Cycle: Codable, Equatable {
    /// On hormonal birth control, where there are no phases to go by.
    var hormonal = false
    /// Today was said to be a rough one.
    var rough = false
    /// Of the cycle, from 1. Nil until a period is known.
    var day: Int?
    var isBleeding = false
    /// `period`, `first` or `second`: the half before ovulation and the one after. Nil when there is no telling.
    var phase: String?
    /// Usual days from one period to the next, and of bleeding.
    var length = 28
    var bleeding = 5
    var regular = true
    var next: String?
    /// Days the next one can be early or late.
    var margin = 4
    /// Days past when it was due, when that is more than usual.
    var late: Int?
    /// Worth telling a doctor.
    var concern: String?
    /// What Cue makes of it today.
    var effects: [Effect] = []

    struct Effect: Codable, Equatable {
        var symbol: String
        var line: String
    }
}

/// Every day on record.
struct CycleLog: Codable, Equatable {
    struct Day: Codable, Equatable {
        var day: String
        /// 0 is none, 1 spotting, 2 light, 3 medium and 4 heavy.
        var flow: Int
    }
    struct Period: Codable, Equatable, Identifiable {
        var from: String
        var to: String
        /// Only its first day was written down, so the last one is what is usual.
        var guess: Bool?
        var id: String { from }
        var days: Int { Moment.days(from: from, to: to) + 1 }
    }
    var days: [Day]
    /// The latest first.
    var periods: [Period]

    /// Each with how long it was until the next, which the current one does not have.
    var cycles: [(period: Period, length: Int?)] {
        periods.enumerated().map { i, p in (p, i == 0 ? nil : Moment.days(from: p.from, to: periods[i - 1].from)) }
    }
}

extension [CycleLog.Day] {
    init(flows: [String: Int]) { self = flows.map { .init(day: $0.key, flow: $0.value) }.sorted { $0.day < $1.day } }
    /// By day. Two entries on one count as the heavier.
    var flows: [String: Int] { Dictionary(map { ($0.day, $0.flow) }, uniquingKeysWith: Swift.max) }
}

/// The same as the server works out, near enough for the demo.
extension CycleLog {
    init(days: [Day]) {
        var all: [Period] = []
        for d in days where d.flow >= 2 {
            if let last = all.last, Moment.days(from: last.to, to: d.day) <= 3 { all[all.count - 1].to = d.day } else { all.append(Period(from: d.day, to: d.day)) }
        }
        self.init(days: days, periods: all.reversed())
    }
}

extension Cycle {
    init(_ log: CycleLog, today: String) {
        self.init()
        guard let last = log.periods.first else { return }
        let n = Moment.days(from: last.from, to: today)
        day = n + 1
        margin = 2
        isBleeding = last.to == today
        next = n > length + margin ? nil : Moment.day(last.from, plus: length)
        late = next == nil ? n - length : nil
        phase = isBleeding ? "period" : next == nil ? nil : length - n <= 14 ? "second" : "first"
        effects = [.init(symbol: "figure.strengthtraining.traditional", line: String(localized: "Train as planned. Planning workouts around your cycle doesn’t make you stronger."))]
            + (phase == "second" ? [.init(symbol: "fork.knife", line: String(localized: "100 kcal more a day until your period, as carbs. Your body burns a little more now."))] : [])
            + [.init(symbol: "scalemass", line: String(localized: "Your weight is judged over a whole cycle, because water moves it by a pound or so."))]
    }
}

/// Periods from the file another app gives you of your own data. It is read on the phone.
enum CycleFile {
    struct Unknown: Error {}

    static func read(_ data: Data, today: String) throws -> [CycleLog.Day] {
        let found: [CycleLog.Day]
        if let json = try? JSONSerialization.jsonObject(with: data) { found = flo(json) ?? clue(json) ?? [] }
        else if let text = String(data: data, encoding: .utf8) { found = drip(text) }
        else { found = [] }
        let days = [CycleLog.Day](flows: found.filter { $0.day <= today }.flows)
        guard !days.isEmpty else { throw Unknown() }
        return days
    }

    /// The day of "2021-02-21 00:00:00.0" or "2021-02-21T00:00:00Z".
    private static func day(_ value: Any?) -> String? {
        guard let text = value as? String, text.prefix(10).wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil else { return nil }
        let day = String(text.prefix(10))
        return Moment.date(day: day, minute: 720) == nil ? nil : day
    }

    /// Flo has cycles, each with the first and last day of its period and how heavy the days were, counted from 0.
    private static func flo(_ json: Any) -> [CycleLog.Day]? {
        guard let all = json as? [String: Any], let cycles = ((all["operationalData"] as? [String: Any])?["cycles"] ?? all["cycles"]) as? [[String: Any]] else { return nil }
        return cycles.flatMap { cycle -> [CycleLog.Day] in
            guard let from = day(cycle["period_start_date"]) else { return [] }
            let to = day(cycle["period_end_date"]) ?? from
            let heavy = (cycle["period_intensity"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? cycle["period_intensity"]
            // Any longer and it was one that was never closed.
            return (0...min(14, max(0, Moment.days(from: from, to: to)))).compactMap { i in
                let level = (heavy as? [String: Any])?["\(i)"] as? Int
                return Moment.day(from, plus: i).map { .init(day: $0, flow: level.map { min(4, max(2, $0 + 1)) } ?? 3) }
            }
        }
    }

    /// Clue has a list of everything that was tracked, periods and spotting among it.
    private static func clue(_ json: Any) -> [CycleLog.Day]? {
        guard let all = json as? [[String: Any]] else { return nil }
        let levels = ["light": 2, "medium": 3, "heavy": 4, "very_heavy": 4]
        return all.flatMap { entry -> [CycleLog.Day] in
            guard let on = day(entry["date"]), let type = entry["type"] as? String else { return [] }
            if type == "spotting" { return [.init(day: on, flow: 1)] }
            guard type == "period" else { return [] }
            let values = entry["value"] as? [[String: Any]] ?? (entry["value"] as? [String: Any]).map { [$0] } ?? []
            return values.compactMap { ($0["option"] as? String).flatMap { levels[$0] } }.map { .init(day: on, flow: $0) }
        }
    }

    /// drip has a table with a line for each day.
    private static func drip(_ text: String) -> [CycleLog.Day] {
        let lines = text.split(whereSeparator: \.isNewline).map(cells)
        guard let head = lines.first, let date = head.firstIndex(of: "date"), let flow = head.firstIndex(of: "bleeding.value") else { return [] }
        return lines.dropFirst().compactMap { line in
            guard line.count > max(date, flow), let on = day(line[date]), let level = Int(line[flow]) else { return nil }
            return .init(day: on, flow: min(4, max(0, level) + 1))
        }
    }

    /// A line of a table, whose notes may have commas in them.
    private static func cells(_ line: Substring) -> [String] {
        var out = [""], isQuoted = false
        for c in line {
            if c == "\"" { isQuoted.toggle() } else if c == ",", !isQuoted { out.append("") } else { out[out.count - 1].append(c) }
        }
        return out
    }
}
