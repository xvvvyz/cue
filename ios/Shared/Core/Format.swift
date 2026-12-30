import Foundation

/// How things are said: times, distances, weights and days.
enum Format {
    /// 435 as "7:15 AM", in the way the phone is set.
    static func clock(_ minute: Int) -> String {
        guard let date = Moment.date(day: "2001-01-01", minute: minute % 1440) else { return "" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// "31m", "1h", "1h 5m"
    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? Format.minutes(m) : m % 60 == 0 ? String(localized: "\(m / 60)h") : String(localized: "\(m / 60)h \(m % 60)m")
    }

    /// Seconds as "4:05" or "1:02:09".
    static func timer(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func bpm(_ n: Double) -> String { amount("\(Int(n.rounded()))", String(localized: "bpm")) }

    static func number(_ n: Double) -> String {
        n == n.rounded() ? String(Int(n)) : String(format: "%g", (n * 100).rounded() / 100)
    }

    // MARK: Units

    /// Whether a short unit is one with its number, as in "7h 40m", "138g" and "6mi". Spanish keeps them apart.
    private static let isClose = String(localized: "\(1)h") == "1h"
    /// The short ones. A whole word, such as "19 items", always has its space.
    private static let units: Set = ["kcal", "cal", "min", "lb", "lbs", "kg", "mg", "g", "oz", "fl oz", "ml", "mL", "l", "L", "tbsp", "tsp", "mi", "km", "ft", "m", "cm", "bpm", "ms", "mph", "h", "/mi", "/km"]
    private static func isClose(_ unit: some StringProtocol) -> Bool { isClose && units.contains(String(unit)) }

    /// Minutes are "9m", as they are after hours, and "9 min" where units stand apart.
    static func amount(_ number: String, _ unit: String) -> String { isClose(unit) ? number + (unit == "min" ? "m" : unit) : "\(number) \(unit)" }
    static func amount(_ n: Double, _ unit: String) -> String { amount(number(n), unit) }
    static func grams(_ n: Double) -> String { amount(n.rounded(), "g") }
    static func kcal(_ n: Double) -> String { amount(Int(n.rounded()).formatted(), "kcal") }
    static func minutes(_ n: Int) -> String { amount("\(n)", "min") }

    /// The room between a number and what comes after it, where the two are set apart. An s is part of the number in
    /// every language, as in 40s.
    static func gap(to text: String, _ word: CGFloat = 4) -> CGFloat {
        let unit = text.prefix { !$0.isWhitespace && $0 != "," }
        return ["s", "%"].contains(unit) ? 0 : isClose(unit) ? 1.5 : word
    }

    /// What was written elsewhere, by the server or on a package, with its units as they are here.
    static func close(_ text: String) -> String {
        text.replacing(#/(\p{N}) (fl oz|\p{L}+)/#) { amount(String($0.1), String($0.2)) }
    }

    /// "1 day" or "3 days": whole phrases, since what changes besides the number is up to the language.
    static func count(_ n: Int, _ one: LocalizedStringResource, _ many: LocalizedStringResource) -> String { String(localized: n == 1 ? one : many) }
    static func days(_ n: Int) -> String { count(n, "1 day", "\(n) days") }
    static func reps(_ n: Int) -> String { count(n, "1 rep", "\(n) reps") }

    static func unitMeters(_ imperial: Bool) -> Double { imperial ? 1609.344 : 1000 }

    static func distance(_ meters: Double, imperial: Bool, places: Int = 2) -> String {
        String(format: "%.\(places)f", meters / unitMeters(imperial))
    }

    static func unit(_ imperial: Bool) -> String { imperial ? "mi" : "km" }

    /// "3.12mi"
    static func length(_ meters: Double, imperial: Bool, places: Int = 2) -> String {
        amount(distance(meters, imperial: imperial, places: places), unit(imperial))
    }

    /// "3mi", "3.5mi": how far a run is planned to be, which is a round number.
    static func planned(_ meters: Double, imperial: Bool, places: Int = 1) -> String {
        amount(Double(distance(meters, imperial: imperial, places: places)) ?? 0, unit(imperial))
    }

    /// One after another as sentences, whether or not each ends as one: "2mi. Slow enough to talk."
    static func sentences(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.reduce("") { $0.isEmpty ? $1 : $0 + ($0.hasSuffix(".") ? " " : ". ") + $1 }
    }

    static func climb(_ meters: Double, imperial: Bool) -> String {
        imperial ? amount((meters * 3.28084).rounded(), "ft") : amount(meters.rounded(), "m")
    }

    /// Seconds a mile or kilometre as "8:42".
    static func pace(_ secondsPerMeter: Double?, imperial: Bool) -> String {
        guard let p = secondsPerMeter, p.isFinite, p > 0, p * unitMeters(imperial) < 3600 else { return "–:––" }
        return timer((p * unitMeters(imperial)).rounded())
    }

    /// "8:42/mi"
    static func rate(_ secondsPerMeter: Double?, imperial: Bool) -> String { amount(pace(secondsPerMeter, imperial: imperial), "/\(unit(imperial))") }

    /// "7.4", as a treadmill says it.
    static func belt(_ kmh: Double, imperial: Bool) -> String { String(format: "%.1f", kmh * 1000 / unitMeters(imperial)) }
    static func beltUnit(_ imperial: Bool) -> String { imperial ? "mph" : "km/h" }

    /// "7.4mph · 1%"
    static func belt(_ belt: Belt, imperial: Bool) -> String {
        "\(amount(self.belt(belt.speed, imperial: imperial), beltUnit(imperial))) · \(number(belt.incline))%"
    }

    /// How many of the unit there are in a kilogram.
    static func perKilo(_ imperial: Bool) -> Double { imperial ? 2.2046226 : 1 }

    static func weight(_ kg: Double, imperial: Bool) -> String {
        amount((kg * perKilo(imperial) * 10).rounded() / 10, imperial ? "lb" : "kg")
    }
}

extension CueTask {
    /// With the times in its note as the phone is set.
    var inOurTime: CueTask {
        var new = self
        new.note = Format.times(note)
        return new
    }
}

extension Format {
    /// Text from the server says "10:15 PM". This puts it the way the phone is set.
    static func times(_ text: String) -> String {
        text.replacing(#/\b(\d{1,2})(?::(\d\d))? (AM|PM)\b/#) { m in
            clock((Int(m.1) ?? 0) % 12 * 60 + (m.2.flatMap { Int($0) } ?? 0) + (m.3 == "PM" ? 720 : 0))
        }
    }

    /// Keeps a number on the same line as what it counts, as in "3 eggs" or "10:15 PM", and sets units and apostrophes as they are in print.
    static func glued(_ text: String) -> String {
        close(text).replacing(#/(\d) (?=\p{L})/#) { "\($0.1)\u{A0}" }.replacing(" · ", with: "\u{A0}· ")
            .replacing(#/(\p{L})'(?=\p{L})/#) { "\($0.1)’" }
    }

    /// "Jan 4"
    static func date(_ day: String) -> String { Moment.date(day: day, minute: 720)?.formatted(.dateTime.month(.abbreviated).day()).replacing(" ", with: "\u{a0}") ?? day }

    /// "Jan 10 – 12" or "Dec 31 – Jan 2".
    static func dates(_ from: String, _ to: String) -> String {
        guard from < to, let a = Moment.date(day: from, minute: 720), let b = Moment.date(day: to, minute: 720) else { return date(from) }
        // Over New Year's it would say the years, too.
        guard from.prefix(4) == to.prefix(4) else { return "\(date(from))\u{2009}–\u{2009}\(date(to))" }
        return (a..<b).formatted(.interval.month(.abbreviated).day()).replacing(" ", with: "\u{a0}")
    }

    /// "Today", "Tomorrow", "Thursday", then "Mon, Jan 4". Within a sentence, "today" and "tomorrow".
    static func day(_ day: String, today: String, inSentence: Bool = false) -> String {
        guard let date = Moment.date(day: day, minute: 720) else { return day }
        let style = Date.FormatStyle(capitalizationContext: inSentence ? .middleOfSentence : .beginningOfSentence)
        switch Moment.days(from: today, to: day) {
        case 0: return inSentence ? String(localized: "today") : String(localized: "Today")
        case 1: return inSentence ? String(localized: "tomorrow") : String(localized: "Tomorrow")
        case -1: return inSentence ? String(localized: "yesterday") : String(localized: "Yesterday")
        case let n:
            let name = date.formatted(-6...6 ~= n ? style.weekday(.wide) : style.weekday(.abbreviated).month(.abbreviated).day())
            // In Spanish "el jueves", but "mañana" as it is.
            return inSentence ? String(localized: "day.inSentence", defaultValue: "\(name)") : name
        }
    }
}

// MARK: - Reading what was typed

extension Format {
    /// A number typed with a point or a comma. Nothing yet is zero.
    static func typed(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    /// Likewise, for what is counted.
    static func count(typed text: String) -> Int { Int(max(0, min(typed(text), 100_000))) }

    /// Digits as they are typed, read as a clock: 2847 is 28:47.
    static func seconds(digits: String) -> Double? {
        let d = digits.filter(\.isNumber).suffix(6)
        guard let n = Int(d), n > 0 else { return nil }
        return Double(n / 10_000 * 3600 + n / 100 % 100 * 60 + n % 100)
    }
}
