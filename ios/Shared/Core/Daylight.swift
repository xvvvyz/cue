import Foundation

/// Roughly where the phone is, to about ten kilometres: enough for the sun, which it moves by less than a minute.
struct Place: Codable, Equatable {
    let latitude, longitude: Double
    /// How far the clocks there are from Greenwich in seconds, without summer time.
    var zone: Int?

    init(latitude: Double, longitude: Double, zone: TimeZone? = nil) {
        self.zone = zone.map { Self.offset($0, .now) }
        self.latitude = (latitude * 10).rounded() / 10
        self.longitude = (longitude * 10).rounded() / 10
    }

    private static func offset(_ zone: TimeZone, _ at: Date) -> Int { zone.secondsFromGMT(for: at) - Int(zone.daylightSavingTimeOffset(for: at)) }

    /// Where it is now, going by the clocks. Someone who went to another time zone without saying where
    /// is as far round the earth as those are apart, so that the sun still goes down in the evening.
    func longitude(in now: TimeZone, at: Date) -> Double { longitude + (zone.map { Double(Self.offset(now, at) - $0) / 240 } ?? 0) }
}

/// When the sun is up on a day, in its minutes. The set always follows the rise, so it can be past 1440.
struct Daylight: Equatable {
    let rise, set: Int

    /// The day of someone whose whereabouts are not known, going by when they wake and sleep.
    init(wake: Int, bed: Int) {
        rise = wake - 30
        set = max(wake + 430, bed - 170)
    }

    /// Worked out on the phone, to within a couple of minutes. None where the sun stays up or down all day.
    init?(day: String, at place: Place, calendar: Calendar = .days) {
        guard let noon = Moment.date(day: day, minute: 720, calendar: calendar) else { return nil }
        func wave(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
        // Days since noon on 1 January 2000, at the noon of this place that is nearest the clock's.
        let since = (noon.timeIntervalSince1970 - 946_728_000) / 86_400
        let longitude = place.longitude(in: calendar.timeZone, at: noon)
        let turn = (since + longitude / 360).rounded() - longitude / 360
        let anomaly = 357.5291 + 0.98560028 * turn
        let center = 1.9148 * wave(anomaly) + 0.02 * wave(2 * anomaly) + 0.0003 * wave(3 * anomaly)
        let along = anomaly + center + 180 + 102.9372
        let highest = turn + 0.0053 * wave(anomaly) - 0.0069 * wave(2 * along)
        let tilt = asin(wave(along) * wave(23.4397)), latitude = place.latitude * .pi / 180
        // The upper edge of the sun, as the air bends it.
        let hour = (wave(-0.833) - sin(latitude) * sin(tilt)) / (cos(latitude) * cos(tilt))
        guard abs(hour) < 1 else { return nil }
        let half = acos(hour) / (2 * .pi)
        // Counted from noon, as the clocks can change at night.
        func minute(_ at: Double) -> Int { 720 + Int(((at - since) * 1440).rounded()) }
        rise = minute(highest - half)
        set = minute(highest + half)
        guard set > rise, set < rise + 1440 else { return nil }
    }

    var length: Int { self.set - rise }
    /// Minutes since the sun last came up.
    func since(_ minute: Int) -> Int { ((minute - rise) % 1440 + 1440) % 1440 }
    func isUp(_ minute: Int) -> Bool { since(minute) < length }
    /// Minutes until it goes down, while it is up.
    func left(_ minute: Int) -> Int? { isUp(minute) ? length - since(minute) : nil }
}

/// The way of the sun over a page that runs from waking, at 0, to bed, at 1: it comes up and goes down when
/// the one outside does, and the moon has the time between.
struct Course: Equatable {
    /// `turn` is a whole day.
    let rise, set, turn: Double

    init(_ daylight: Daylight, wake: Int, bed: Int) {
        let page = Double(max(1, bed - wake))
        rise = Double(daylight.rise - wake) / page
        set = Double(daylight.set - wake) / page
        turn = 1440 / page
    }

    /// From -1 where the sun or the moon comes up, by 0 at its highest, to 1 where it goes down,
    /// and how much of the page that takes.
    func phase(_ f: Double) -> (at: Double, isUp: Bool, length: Double) {
        let day = set - rise
        var t = (f - rise).truncatingRemainder(dividingBy: turn)
        if t < 0 { t += turn }
        return t < day ? (t / day * 2 - 1, true, day) : ((t - day) / (turn - day) * 2 - 1, false, turn - day)
    }

    /// Where on the page the one takes over from the other.
    var crossings: [Double] {
        let all: [Double] = [rise - turn, self.set - turn, rise, self.set, rise + turn, self.set + turn]
        return all.filter { $0 > 0 && $0 < 1 }.sorted()
    }
}

/// How the moon looks. It goes by the date alone: all of the earth sees the same one, the south upside down.
struct Moon: Equatable {
    /// How far it is around: 0 is a new moon, a quarter the first one, a half a full moon.
    let phase: Double
    let isSouth: Bool

    init(at time: Date = .now, from place: Place? = nil) {
        func wave(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
        // Centuries since noon on 1 January 2000. How far the moon is ahead of the sun, on average,
        // and then by where each of them is on its own round, to within an hour or two.
        let t = (time.timeIntervalSince1970 - 946_728_000) / 86_400 / 36_525
        let ahead = 297.8502 + 445_267.1114 * t, sun = 357.5291 + 35_999.0503 * t, moon = 134.9634 + 477_198.8675 * t
        let angle = ahead + 6.289 * wave(moon) - 2.1 * wave(sun) + 1.274 * wave(2 * ahead - moon) + 0.658 * wave(2 * ahead) + 0.214 * wave(2 * moon)
        let round = (angle / 360).truncatingRemainder(dividingBy: 1)
        phase = round < 0 ? round + 1 : round
        isSouth = (place?.latitude ?? 0) < 0
    }

    /// The side that is lit, as seen from here.
    var isLitRight: Bool { (phase < 0.5) != isSouth }
    /// How much of it is.
    var share: Double { (1 - cos(phase * 2 * .pi)) / 2 }
}
