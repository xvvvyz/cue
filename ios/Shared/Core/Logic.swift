import Foundation

// MARK: - Days

extension Calendar {
    /// The one days are named in, whichever one the phone shows.
    static var days: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}

/// A day runs from 4 am to 4 am, as on the server.
struct Moment: Equatable {
    var day: String
    var minute: Int

    init(day: String, minute: Int) {
        self.day = day
        self.minute = minute
    }

    init(_ date: Date, calendar: Calendar = .days) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        if minute < 240, let before = calendar.date(byAdding: .day, value: -1, to: date) {
            self.init(day: Self.name(before, calendar), minute: minute + 1440)
        } else {
            self.init(day: Self.name(date, calendar), minute: minute)
        }
    }

    static func name(_ date: Date, _ calendar: Calendar = .days) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(day: String, minute: Int = 0, calendar: Calendar = .days) -> Date? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        // By the clock rather than by adding seconds, so a clock change does not shift it.
        let start = DateComponents(year: p[0], month: p[1], day: p[2] + minute / 1440, hour: (minute % 1440) / 60, minute: minute % 60)
        return calendar.date(from: start)
    }

    /// The Monday its week starts with, as a plan counts them.
    static func week(of day: String) -> String {
        guard let date = date(day: day, minute: 720) else { return day }
        return Self.day(day, plus: -((Calendar.days.component(.weekday, from: date) + 5) % 7)) ?? day
    }

    static func days(from a: String, to b: String) -> Int {
        guard let x = date(day: a, minute: 720), let y = date(day: b, minute: 720) else { return 0 }
        return Int((y.timeIntervalSince(x) / 86_400).rounded())
    }

    static func day(_ day: String, plus days: Int) -> String? { date(day: day, minute: 720).flatMap { Calendar.days.date(byAdding: .day, value: days, to: $0) }.map { name($0) } }
}

// MARK: - What to do now

struct Focus: Equatable {
    var task: CueTask
    /// Its time has come, as opposed to being what is next.
    var isDue: Bool
}

extension Array where Element == CueTask {
    /// What is still to do. Winding down ends the day, so what was left undone before it doesn't come back.
    var open: [CueTask] {
        let over = filter { $0.kind == "sleep" && $0.status == .done }
        return filter { t in t.status == .todo && !over.contains { $0.day == t.day && $0.minute >= t.minute } }
    }

    /// The one thing to do. What came due last wins, so lunch is not hidden behind a
    /// workout that was put off; once it is done, the workout is back.
    func focus(at now: Moment) -> Focus? {
        let open = open
        let due = open.filter { $0.day == now.day && $0.minute - 10 <= now.minute && now.minute < $0.until }
        if let task = due.max(by: { ($0.minute, $0.id) < ($1.minute, $1.id) }) { return Focus(task: task, isDue: true) }
        let next = open.filter { $0.day > now.day || ($0.day == now.day && $0.minute > now.minute) }
            .min { ($0.day, $0.minute, $0.id) < ($1.day, $1.minute, $1.id) }
        return next.map { Focus(task: $0, isDue: false) }
    }

    func eaten(on day: String) -> Macros {
        filter { $0.day == day && $0.status == .done }.reduce(.zero) { sum, t in
            if case .meal(let m) = t.detail { return sum + m.macros }
            return sum
        }
    }
}

// MARK: - Actions

struct LiftResult: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var name: String
        var weight: Double
        var target: Int
        var reps: [Int]
        /// What each set was done with, where they differ.
        var weights: [Double]?
        /// The sets before those, that were done.
        var warmups: [LiftSet]?
        /// When each of them was done, in epoch milliseconds.
        var at: [Double?]?
        var warmAt: [Double?]?
    }
    var startedAt: Double
    var endedAt: Double
    var exercises: [Entry]
    /// Lighter on purpose, so the working weights stay where they are.
    var deload: Bool?
}

struct RunResult: Codable, Equatable {
    var startedAt: Double
    var endedAt: Double
    var meters: Double
    var seconds: Double
    /// Seconds from the start, latitude, longitude, altitude, moving seconds and metres so far.
    var points: [[Double]]
    /// No route, and the distance is what the machine said.
    var treadmill: Bool?
    var climb: Double?
    var incline: Double?
    var hr: Double?
    var kcal: Double?
    /// Best time over each distance within it.
    var efforts: [String: Double]?
}

/// Something the person did, kept until the server has it.
struct Action: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var at: Double = Date().epoch
    var op: String
    var task: String?
    var minute: Int?
    var missing: [String]?
    var weightKg: Double?
    var lift: LiftResult?
    var run: RunResult?
    var key: String?
    var amount: Double?
    var tweak: Tweak?
}

extension Array where Element == CueTask {
    /// What the list will look like once the server has these actions. The rack is for the warm-up of a changed weight.
    func applying(_ actions: [Action], rack: Rack? = nil) -> [CueTask] {
        var tasks = self
        for a in actions {
            guard let i = tasks.firstIndex(where: { $0.id == a.task }) else { continue }
            switch a.op {
            case "done": tasks[i].status = .done; tasks[i].doneAt = a.at
            case "skip": tasks[i].status = .skipped; tasks[i].doneAt = a.at
            case "undo": tasks[i].status = .todo; tasks[i].doneAt = nil
            case "tweak": tasks[i].detail = tasks[i].detail.tweaked(a.key, a.tweak, rack: rack)
            case "move":
                guard let minute = a.minute else { continue }
                tasks[i].minute = minute
                tasks[i].until = Swift.max(tasks[i].until, minute + 60)
            default: break
            }
        }
        return tasks.sorted { ($0.day, $0.minute, $0.id) < ($1.day, $1.minute, $1.id) }
    }
}

extension Date {
    /// Milliseconds since 1970, which is how the server tells time.
    var epoch: Double { (timeIntervalSince1970 * 1000).rounded() }
}
