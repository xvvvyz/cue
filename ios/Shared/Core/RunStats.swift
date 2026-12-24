import Foundation

/// What there is to say about a run beyond how far and how long: splits, climb, pace along
/// the way and the best time over each distance. All of it comes from the route.
struct RunStats: Equatable {
    struct Split: Equatable {
        var meters: Double
        /// Moving.
        var seconds: Double
        var climb: Double
        /// When it was over, in seconds by the clock from the start.
        var at: Double
    }
    struct Sample: Equatable, Identifiable { var id: Int; var meters: Double; var pace: Double; var altitude: Double }

    /// The distances people keep records of.
    static let distances: [(key: String, name: LocalizedStringResource, meters: Double)] = [
        ("400m", "400 m", 400), ("1k", "1 km", 1000), ("1mi", "1 mile", 1609.344), ("5k", "5K", 5000),
        ("10k", "10K", 10_000), ("half", "Half marathon", 21_097.5), ("marathon", "Marathon", 42_195),
    ]

    private(set) var splits: [Split] = []
    private(set) var climb = 0.0
    /// Stops of a while, in seconds by the clock.
    private(set) var stops: [ClosedRange<Double>] = []
    /// Seconds by the clock, stops included, as on a race day.
    private(set) var efforts: [String: Double] = [:]
    private(set) var samples: [Sample] = []

    private struct Mark { var at: Double; var moving: Double; var meters: Double; var altitude: Double; var climbed: Double }

    init(points: [[Double]], splitMeters: Double) {
        let track = Self.track(points)
        guard let last = track.last, last.meters > 0 else { return }
        climb = last.climbed
        for (a, b) in zip(track, track.dropFirst()) where b.at - a.at - (b.moving - a.moving) > 10 {
            if let before = stops.last, a.at - before.upperBound < 10 { stops[stops.count - 1] = before.lowerBound...b.at } else { stops.append(a.at...b.at) }
        }

        /// Where they were at a distance, between the two positions around it.
        func mark(_ meters: Double, from i: inout Int) -> Mark {
            while i + 1 < track.count - 1, track[i + 1].meters < meters { i += 1 }
            let a = track[i], b = track[min(i + 1, track.count - 1)]
            let f = b.meters > a.meters ? min(1, max(0, (meters - a.meters) / (b.meters - a.meters))) : 1
            func mix(_ k: KeyPath<Mark, Double>) -> Double { a[keyPath: k] + (b[keyPath: k] - a[keyPath: k]) * f }
            return Mark(at: mix(\.at), moving: mix(\.moving), meters: meters, altitude: mix(\.altitude), climbed: mix(\.climbed))
        }

        var i = 0, before = track[0]
        for n in 1...max(1, Int((last.meters / splitMeters).rounded(.up))) {
            let end = min(Double(n) * splitMeters, last.meters)
            // The few steps after the last full one are not a split.
            guard end - before.meters > splitMeters * 0.05 else { break }
            let next = mark(end, from: &i)
            splits.append(Split(meters: end - before.meters, seconds: next.moving - before.moving, climb: next.climbed - before.climbed, at: next.at))
            before = next
        }

        for d in Self.distances where last.meters >= d.meters {
            var from = 0, best = Double.infinity
            for end in track where end.meters >= d.meters { best = min(best, end.at - mark(end.meters - d.meters, from: &from).at) }
            if best > 0, best.isFinite { efforts[d.key] = (best * 10).rounded() / 10 }
        }

        if last.meters >= 400 {
            // Enough of the run at each point that a wandering position does not show as a sprint.
            let count = min(90, max(8, Int(last.meters / 50))), half = max(75, last.meters / 70)
            var low = 0, high = 0
            for n in 0...count {
                let here = last.meters * Double(n) / Double(count)
                let a = mark(max(0, here - half), from: &low), b = mark(min(last.meters, here + half), from: &high)
                guard b.meters > a.meters, b.moving > a.moving else { continue }
                samples.append(Sample(id: n, meters: here, pace: (b.moving - a.moving) / (b.meters - a.meters), altitude: (a.altitude + b.altitude) / 2))
            }
        }
    }

    private static func track(_ points: [[Double]]) -> [Mark] {
        var out: [Mark] = []
        // Metres gained, with the altimeter's small wander left out.
        var low = 0.0, climbed = 0.0
        for p in points where p.count >= 4 {
            guard let last = out.last else {
                low = p[3]
                out.append(Mark(at: p[0], moving: p.count > 5 ? p[4] : 0, meters: p.count > 5 ? p[5] : 0, altitude: p[3], climbed: 0))
                continue
            }
            if p[3] < low { low = p[3] } else if p[3] - low > 3 { climbed += p[3] - low; low = p[3] }
            if p.count > 5 {
                out.append(Mark(at: p[0], moving: p[4], meters: p[5], altitude: p[3], climbed: climbed))
            } else {
                // From before moving time was kept with the route: a long gap with little ground covered was a stop.
                let i = out.count, a = Fix(at: .distantPast, latitude: points[i - 1][1], longitude: points[i - 1][2], altitude: 0, accuracy: 0)
                let moved = a.distance(to: Fix(at: .distantPast, latitude: p[1], longitude: p[2], altitude: 0, accuracy: 0)), time = p[0] - last.at
                out.append(Mark(at: p[0], moving: last.moving + (time > 12 && moved / time < 0.5 ? 0 : time), meters: last.meters + moved, altitude: p[3], climbed: climbed))
            }
        }
        return out
    }
}

// MARK: - What the server keeps

/// A run in the list of all of them.
struct RunItem: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var day: String
    var name: String
    var startedAt: Double
    var endedAt: Double
    var meters: Double
    var seconds: Double
    var treadmill: Bool
    /// There is a route to ask for.
    var mapped: Bool?
    var climb: Double?
    var incline: Double?
    var hr: Double?
    var kcal: Double?
    /// The task it completed. This and what follows only when it is asked for by itself.
    var task: String?
    var points: [[Double]]?
    var efforts: [String: Double]?

    var pace: Double? { meters > 0 ? seconds / meters : nil }
}

/// Everything about running so far.
struct Running: Codable, Equatable {
    struct Sum: Codable, Equatable { var meters: Double; var seconds: Double; var climb: Double; var runs: Int }
    struct Week: Codable, Equatable, Identifiable { var day: String; var meters: Double; var seconds: Double; var climb: Double; var runs: Int; var id: String { day } }
    struct Record: Codable, Equatable { var key: String; var seconds: Double; var day: String; var id: String }
    struct Longest: Codable, Equatable { var meters: Double; var day: String; var id: String }
    var weeks: [Week]
    /// Still planned this week.
    var togo: Double
    var year: Sum
    var total: Sum
    var records: [Record]
    var longest: Longest?
    var runs: [RunItem]
}

/// What a treadmill's screen said. What it does not show is empty.
struct Screen: Codable, Equatable {
    var meters: Double?
    var seconds: Double?
    var incline: Double?
    var hr: Double?
    var kcal: Double?
}

extension Array where Element == Running.Record {
    /// By name, shortest first.
    var named: [(name: String, best: Running.Record)] { RunStats.distances.compactMap { d in first { $0.key == d.key }.map { (String(localized: d.name), $0) } } }
}
