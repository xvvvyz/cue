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
    private(set) var steps: [RunDetail.Step]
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

    /// What the treadmill was set to so far. It says how far they are, so there is no need for a position. Nil without one.
    private(set) var laps: [Lap]?
    /// The moving time up to which they are counted.
    private var laid: Double?
    /// The part whose end was announced.
    private var warned: Int?
    /// Seconds before the belt has to change that it is said, to have a hand on it in time.
    static let notice = 10.0

    /// `soon` is the part that comes next.
    enum Event: Equatable { case split(Int, seconds: Double), soon(Int), step(Int), stepsDone, halfway, still, moving }
    enum Half: Codable, Equatable {
        case meters(Double), seconds(Double)

        /// By the clock when all of it is, or when only the clock is known. Otherwise by the distance.
        init?(of detail: RunDetail, minutes: Int?, onTreadmill: Bool) {
            let times = detail.steps.compactMap(\.seconds)
            if !times.isEmpty, times.count == detail.steps.count { self = .seconds(times.reduce(0, +) / 2) }
            else if !onTreadmill || detail.hasBelt, detail.meters > 0 { self = .meters(detail.meters / 2) }
            else if onTreadmill, let minutes, minutes > 0 { self = .seconds(Double(minutes) * 30) }
            else { return nil }
        }
    }

    init(steps: [RunDetail.Step], splitMeters: Double, half: Half? = nil, onBelt: Bool = false, now: Date = Date()) {
        self.half = half
        if onBelt { laps = []; laid = 0 }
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

    /// What to set the treadmill to now.
    var belt: Belt? { laps == nil ? nil : step?.belt }

    /// They set it to something else, and leave it there for all that is still to come of this sort.
    mutating func set(_ belt: Belt, now: Date = Date()) {
        lay(to: seconds(at: now))
        for i in steps.indices.dropFirst(stepIndex) where steps[i].belt?.of == belt.of { steps[i].belt = belt }
    }

    /// Counts the ground that went by under them up to a moment, all of it in this part of the run.
    private mutating func lay(to seconds: Double) {
        guard let belt, let from = laid, seconds > from else { return }
        laid = seconds
        meters += (seconds - from) * belt.pace
        if let last = laps?.last, last.of == belt.of, last.speed == belt.speed, last.incline == belt.incline { laps![laps!.count - 1].seconds += seconds - from }
        else { laps!.append(Lap(of: belt.of, speed: belt.speed, incline: belt.incline, seconds: seconds - from)) }
    }

    /// The moving time at which this part ends, as far as that is known.
    private func end(at now: Double) -> Double? {
        guard let step else { return nil }
        if let long = step.seconds { return stepStart + long }
        guard let long = step.meters else { return nil }
        let left = max(0, stepStartMeters + long - meters)
        if let belt, let laid { return laid + left / belt.pace }
        return left <= 0 ? now : nil
    }

    private mutating func stop(_ next: State, at now: Date) {
        if state == .running { lay(to: seconds(at: now)) }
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
        let time = seconds(at: now)
        var last: Event?
        while let end = end(at: time), end <= time {
            lay(to: end)
            last = next(from: end)
        }
        lay(to: time)
        return passHalf(at: now) + (last.map { [$0] } ?? []) + warn(at: time)
    }

    /// Says that the belt has to change soon. Not in a part so short that it was only just set.
    private mutating func warn(at time: Double) -> [Event] {
        guard changesBelt(after: stepIndex), warned != stepIndex, let end = end(at: time), end - time <= Self.notice, end - stepStart >= 3 * Self.notice else { return [] }
        warned = stepIndex
        return end - time > 3 ? [.soon(stepIndex + 1)] : []
    }

    private func changesBelt(after i: Int) -> Bool {
        laps != nil && steps.indices.contains(i + 1) && steps[i + 1].belt?.isSet(like: steps[i].belt) == false
    }

    private mutating func passHalf(at now: Date) -> [Event] {
        let seconds = seconds(at: now)
        switch half {
        case .meters(let there) where meters >= there:
            half = nil
            if laps != nil, meters > there + 100 { return [] }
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
        // Played through to the end.
        var run = self
        if laps != nil { run.lay(to: seconds) }
        while let step = run.step, let end = run.end(at: seconds), step.seconds != nil || laps != nil {
            if case .meters(let there) = half, let belt = run.belt, let from = run.laid, run.meters < there, run.meters + (end - from) * belt.pace >= there {
                all.append((.halfway, now + (from + (there - run.meters) / belt.pace - seconds)))
            }
            run.lay(to: end)
            all.append((run.next(from: end), now + (end - seconds)))
        }
        return all.filter { $0.at > now }.sorted { $0.at < $1.at }
    }

    /// On to the next step because they say so: on a treadmill only they know how far they are.
    mutating func skip(now: Date = Date()) -> [Event] {
        guard step != nil else { return [] }
        lay(to: seconds(at: now))
        return [next(from: seconds(at: now))]
    }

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
