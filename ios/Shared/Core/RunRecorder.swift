import Foundation

/// A place the phone has been, without the framework it came from.
struct Fix: Codable, Equatable {
    var at: Date
    var latitude: Double
    var longitude: Double
    var altitude: Double
    /// Metres it may be off by. Negative means no fix.
    var accuracy: Double

    func distance(to other: Fix) -> Double {
        let r = 6_371_000.0, k = Double.pi / 180
        let a = pow(sin((other.latitude - latitude) * k / 2), 2)
            + cos(latitude * k) * cos(other.latitude * k) * pow(sin((other.longitude - longitude) * k / 2), 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }
}

/// Turns a stream of positions into a run: distance, moving time, pace, splits and the
/// steps of a structured workout. It holds no clock and no sensors, so it can be tested.
struct RunRecorder: Codable, Equatable {
    enum State: String, Codable { case running, still, paused }
    struct Split: Codable, Equatable { var seconds: Double }

    private(set) var startedAt: Date
    private(set) var state: State = .running
    private(set) var meters = 0.0
    private(set) var points: [[Double]] = []
    private(set) var splits: [Split] = []
    private(set) var stepIndex = 0
    let steps: [RunDetail.Step]
    let splitMeters: Double
    /// Where half of it is done, until it is. Nil too when nobody knows how long it is.
    private(set) var half: Half?

    private var last: Fix?
    /// Moving time up to `since`; the time after it counts while running.
    private var banked = 0.0
    private var since: Date?
    private var lastMoved: Date
    /// The last half minute, for the pace right now.
    private var recent: [[Double]] = []
    private var stepStart = 0.0
    private var stepStartMeters = 0.0
    private var splitStart = 0.0

    enum Event: Equatable { case split(Int, seconds: Double), step(Int), stepsDone, halfway, still, moving }
    enum Half: Codable, Equatable {
        case meters(Double), seconds(Double)

        /// By the clock when all of it is, or when only the clock is known. Otherwise by the distance.
        init?(of detail: RunDetail, minutes: Int?, onTreadmill: Bool) {
            let times = detail.steps.compactMap(\.seconds)
            if !times.isEmpty, times.count == detail.steps.count { self = .seconds(times.reduce(0, +) / 2) }
            else if !onTreadmill, detail.meters > 0 { self = .meters(detail.meters / 2) }
            else if onTreadmill, let minutes, minutes > 0 { self = .seconds(Double(minutes) * 30) }
            else { return nil }
        }
    }

    init(steps: [RunDetail.Step], splitMeters: Double, half: Half? = nil, now: Date = Date()) {
        self.half = half
        self.steps = steps
        self.splitMeters = splitMeters
        startedAt = now
        since = now
        lastMoved = now
    }

    func seconds(at now: Date) -> Double {
        banked + (since.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    var step: RunDetail.Step? { steps.indices.contains(stepIndex) ? steps[stepIndex] : nil }

    /// What is left of the step: seconds, or metres when it is measured in distance.
    func stepLeft(at now: Date) -> (seconds: Double?, meters: Double?) {
        guard let step else { return (nil, nil) }
        if let s = step.seconds { return (max(0, s - (seconds(at: now) - stepStart)), nil) }
        if let m = step.meters { return (nil, max(0, m - (meters - stepStartMeters))) }
        return (nil, nil)
    }

    func averagePace(at now: Date) -> Double? { meters > 50 ? seconds(at: now) / meters : nil }

    /// Seconds a metre over the last half minute.
    var currentPace: Double? {
        guard state == .running, let a = recent.first, let b = recent.last, b[1] - a[1] > 15, b[0] - a[0] > 5 else { return nil }
        return (b[0] - a[0]) / (b[1] - a[1])
    }

    mutating func pause(now: Date = Date()) { stop(.paused, at: now) }

    mutating func resume(now: Date = Date()) {
        guard state != .running else { return }
        state = .running
        since = now
        lastMoved = now
        last = nil
        recent = []
    }

    private mutating func stop(_ next: State, at now: Date) {
        if let since { banked += max(0, now.timeIntervalSince(since)) }
        since = nil
        state = next
        recent = []
    }

    /// Takes in a position. Poor ones, old ones and impossible jumps are dropped.
    mutating func add(_ fix: Fix) -> [Event] {
        guard fix.accuracy >= 0, fix.accuracy <= 30, state != .paused, fix.at >= startedAt.addingTimeInterval(-2) else { return [] }
        guard let previous = last else {
            last = fix
            record(fix)
            return []
        }
        let gap = fix.at.timeIntervalSince(previous.at)
        guard gap > 0 else { return [] }
        let moved = previous.distance(to: fix)
        // Standing still, a position wanders within its own error.
        let enough = max(3, min(8, fix.accuracy * 0.4))
        if moved < enough {
            if state == .running, fix.at.timeIntervalSince(lastMoved) > 12 {
                stop(.still, at: lastMoved)
                return [.still]
            }
            return []
        }
        if moved / gap > 11 {
            // After a tunnel the next one is believed; a lone spike is not.
            if gap > 8 { last = fix }
            return []
        }
        var events: [Event] = []
        if state == .still {
            state = .running
            since = fix.at
            events.append(.moving)
        }
        meters += moved
        lastMoved = fix.at
        last = fix
        let now = seconds(at: fix.at)
        record(fix)
        recent.append([now, meters])
        recent.removeAll { now - $0[0] > 30 }
        while meters >= Double(splits.count + 1) * splitMeters {
            splits.append(Split(seconds: now - splitStart))
            splitStart = now
            events.append(.split(splits.count, seconds: splits[splits.count - 1].seconds))
        }
        return events + advance(at: fix.at)
    }

    /// Moves on to the next step when this one is over. Call it every second as well: steps run on time.
    /// The phone may have slept through some, and then only where that leads is told.
    mutating func advance(at now: Date) -> [Event] {
        guard state == .running else { return [] }
        let halfway = passHalf(at: now)
        var last: Event?
        while let step {
            let left = stepLeft(at: now)
            if let seconds = step.seconds, left.seconds ?? 1 <= 0 { last = next(from: stepStart + seconds) } else if left.meters ?? 1 <= 0 { last = next(from: seconds(at: now)) } else { break }
        }
        return halfway + (last.map { [$0] } ?? [])
    }

    private mutating func passHalf(at now: Date) -> [Event] {
        let seconds = seconds(at: now)
        switch half {
        case .meters(let there) where meters >= there: half = nil
        case .seconds(let there) where seconds >= there:
            half = nil
            // Long past it, it is no longer true.
            if seconds > there + 30 { return [] }
        default: return []
        }
        return [.halfway]
    }

    /// What is still to be told, and when, as far as the clock alone can say.
    func ahead(from now: Date) -> [(event: Event, at: Date)] {
        guard state == .running else { return [] }
        let seconds = seconds(at: now)
        var all: [(event: Event, at: Date)] = []
        if case .seconds(let there) = half { all.append((.halfway, now + (there - seconds))) }
        var end = stepStart
        for i in stepIndex..<max(stepIndex, steps.count) {
            guard let long = steps[i].seconds else { break }
            end += long
            all.append((i + 1 < steps.count ? .step(i + 1) : .stepsDone, now + (end - seconds)))
        }
        return all.filter { $0.at > now }.sorted { $0.at < $1.at }
    }

    /// On to the next step because they say so: on a treadmill only they know how far they are.
    mutating func skip(now: Date = Date()) -> [Event] { step == nil ? [] : [next(from: seconds(at: now))] }

    private mutating func next(from seconds: Double) -> Event {
        stepIndex += 1
        stepStart = seconds
        stepStartMeters = meters
        return stepIndex < steps.count ? .step(stepIndex) : .stepsDone
    }

    private mutating func record(_ fix: Fix) {
        func round(_ v: Double, _ p: Double) -> Double { (v * p).rounded() / p }
        points.append([round(fix.at.timeIntervalSince(startedAt), 10), round(fix.latitude, 1e6), round(fix.longitude, 1e6), round(fix.altitude, 10), round(seconds(at: fix.at), 10), round(meters, 10)])
    }

    /// When the last position came in.
    var lastSeen: Date { startedAt.addingTimeInterval(points.last?.first ?? 0) }

    func result(now: Date = Date()) -> RunResult {
        let stats = RunStats(points: points, splitMeters: splitMeters)
        return RunResult(
            startedAt: startedAt.epoch, endedAt: now.epoch,
            meters: meters.rounded(), seconds: seconds(at: now).rounded(), points: points,
            climb: stats.climb.rounded(), efforts: stats.efforts
        )
    }
}
