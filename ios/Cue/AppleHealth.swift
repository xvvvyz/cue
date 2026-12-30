import CoreLocation
import HealthKit
import Observation

/// Apple Health, both ways. Sleep, recovery, steps, weight and workouts from a watch or another
/// app go to the server; runs, lifts and weigh-ins done in Cue are saved to Health.
@MainActor @Observable
final class AppleHealth {
    static let shared = AppleHealth()
    static let isAvailable = HKHealthStore.isHealthDataAvailable()

    /// Turned on here. Health does not say what a person then allowed.
    private(set) var isOn = UserDefaults.standard.bool(forKey: "appleHealth")
    private(set) var syncedAt: Date?
    /// Sending the years before the last month.
    private(set) var isFilling = false

    /// Set once the server has all there is, and not only the last month. Before this one it was sent without most workouts.
    nonisolated static let filled = "appleWorkouts"
    /// Set while periods are read too. That is asked for by itself, from the page of the cycle.
    nonisolated static let cycle = "appleCycle"
    private(set) var readsCycle = UserDefaults.standard.bool(forKey: AppleHealth.cycle)

    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Void, Never>?
    @ObservationIgnored private var lastCycle: [CycleLog.Day]?
    @ObservationIgnored private var observers: [HKQuery] = []

    private nonisolated static let sleep = HKCategoryType(.sleepAnalysis)
    private nonisolated static let flow = HKCategoryType(.menstrualFlow)
    private nonisolated static let hrv = HKQuantityType(.heartRateVariabilitySDNN)
    private nonisolated static let resting = HKQuantityType(.restingHeartRate)
    private nonisolated static let steps = HKQuantityType(.stepCount)
    private nonisolated static let weight = HKQuantityType(.bodyMass)
    private nonisolated static let distance = HKQuantityType(.distanceWalkingRunning)
    private nonisolated static let heart = HKQuantityType(.heartRate)
    private nonisolated static let energy = HKQuantityType(.activeEnergyBurned)
    private nonisolated static let kilograms = HKUnit.gramUnit(with: .kilo)
    private nonisolated static let beats = HKUnit.count().unitDivided(by: .minute())

    // MARK: On and off

    /// Asks for permission. `aboutThem` also asks for what setup can fill in.
    func turnOn(aboutThem: Bool = false) async throws {
        var read: Set<HKObjectType> = [Self.sleep, Self.hrv, Self.resting, Self.steps, Self.weight, Self.distance, Self.heart, Self.energy, .workoutType()]
        if aboutThem { read.formUnion([HKQuantityType(.height), HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)]) }
        try await health.requestAuthorization(toShare: [.workoutType(), HKSeriesType.workoutRoute(), Self.distance, Self.weight], read: read)
        isOn = true
        UserDefaults.standard.set(true, forKey: "appleHealth")
        UserDefaults.standard.removeObject(forKey: Self.filled)
        watch()
        await sync()
    }

    func turnOff() {
        isOn = false
        UserDefaults.standard.set(false, forKey: "appleHealth")
        observers.forEach(health.stop)
        observers = []
        health.disableAllBackgroundDelivery { @Sendable _, _ in }
    }

    /// Wakes the app when there is a new night, weight or workout. Set up at every launch.
    func watch() {
        guard isOn, observers.isEmpty else { return }
        for type in [Self.sleep, Self.weight, .workoutType()] as [HKSampleType] {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { @Sendable _, done, error in
                nonisolated(unsafe) let done = done
                guard error == nil else { done(); return }
                Task { @MainActor in
                    await AppleHealth.shared.sync()
                    done()
                }
            }
            health.execute(query)
            health.enableBackgroundDelivery(for: type, frequency: .immediate) { @Sendable _, _ in }
            observers.append(query)
        }
    }

    // MARK: The cycle

    /// Asks to read periods, and sends all there are. Returns how many periods were found, or nil when they could not be sent.
    func turnOnCycle() async throws -> Int? {
        try await health.requestAuthorization(toShare: [], read: [Self.flow])
        let found = try await bleeding(since: Self.midnight(.year, -10))
        guard await sendCycle(found) else { return nil }
        // Health does not say whether it was allowed, only that there is nothing.
        readsCycle = !found.isEmpty
        UserDefaults.standard.set(readsCycle, forKey: Self.cycle)
        return CycleLog(days: found).periods.count
    }

    func turnOffCycle() {
        readsCycle = false
        UserDefaults.standard.set(false, forKey: Self.cycle)
    }

    /// What was added in Health in the last two months, on its way to the server.
    private func syncCycle() async {
        guard readsCycle, !Store.shared.isDemo, Store.shared.snapshot?.cycle != nil else { return }
        guard let found = try? await bleeding(since: Self.midnight(.day, -60)), found != lastCycle, await sendCycle(found) else { return }
        lastCycle = found
    }

    private func sendCycle(_ days: [CycleLog.Day]) async -> Bool {
        days.isEmpty ? true : await Store.shared.send("cycle", ["imported": days])
    }

    private func bleeding(since: Date) async throws -> [CycleLog.Day] {
        let samples = try await HKSampleQueryDescriptor(predicates: [.categorySample(type: Self.flow, predicate: HKQuery.predicateForSamples(withStart: since, end: nil))], sortDescriptors: []).result(for: health)
        var days: [String: Int] = [:]
        for s in samples {
            // One without an amount counts as an ordinary day of it.
            let flow: Int? = switch HKCategoryValueVaginalBleeding(rawValue: s.value) { case .unspecified: 3; case .light: 2; case .medium: 3; case .heavy: 4; case .some(.none): 0; default: nil }
            guard let flow else { continue }
            // The day it was where they were, which a trip since would otherwise shift.
            var calendar = Calendar.days
            if let zone = (s.metadata?[HKMetadataKeyTimeZone] as? String).flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
            let day = Moment.name(s.startDate, calendar)
            days[day] = max(days[day] ?? 0, flow)
        }
        return .init(flows: days)
    }

    // MARK: Reading

    /// Sends the last month to the server. Whoever asks while it runs waits for the same one. The first
    /// time, or for `all`, the years before follow by themselves.
    func sync(all: Bool = false) async {
        guard Store.shared.isPaired else { return }
        if all { UserDefaults.standard.removeObject(forKey: Self.filled) }
        if syncing == nil {
            syncing = Task {
                await syncCycle()
                // Health cannot be read while the phone is locked. There is a next time.
                if isOn, let log = try? await read(from: Self.midnight(.day, -30)), await Store.shared.send(log) {
                    syncedAt = .now
                    // Nobody waits for this: setup only wants their height.
                    Task { await fill() }
                }
                syncing = nil
            }
        }
        await syncing?.value
    }

    /// Ten years, one at a time so that it is never too much at once. Cut short, it starts over the next time.
    private func fill() async {
        guard !isFilling, !Store.shared.isDemo, !UserDefaults.standard.bool(forKey: Self.filled) else { return }
        isFilling = true
        defer { isFilling = false }
        for year in 0..<10 {
            guard let log = try? await read(from: Self.midnight(.year, -year - 1), to: Self.midnight(.year, -year)) else { return }
            if log != HealthLog(), await !Store.shared.send(log, isHistory: true) { return }
        }
        UserDefaults.standard.set(true, forKey: Self.filled)
    }

    /// The start of a day some time from today.
    private static func midnight(_ unit: Calendar.Component, _ count: Int) -> Date {
        let calendar = Calendar.current
        return calendar.startOfDay(for: calendar.date(byAdding: unit, value: count, to: .now)!)
    }

    private func read(from: Date, to: Date? = nil) async throws -> HealthLog {
        // From noon to noon, or the first and the last night would be cut in half.
        let noon = 12 * 3600.0
        // Read side by side from here on, and never changed.
        nonisolated(unsafe) let span = HKQuery.predicateForSamples(withStart: from, end: to)
        nonisolated(unsafe) let nights = HKQuery.predicateForSamples(withStart: from.addingTimeInterval(-noon), end: to?.addingTimeInterval(noon))
        // Not what Cue saved there itself.
        nonisolated(unsafe) let others = NSCompoundPredicate(andPredicateWithSubpredicates: [span, NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: .default()))])

        async let asleep = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: Self.sleep, predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [nights, HKCategoryValueSleepAnalysis.predicateForSamples(equalTo: HKCategoryValueSleepAnalysis.allAsleepValues)]))],
            sortDescriptors: []
        ).result(for: health)
        async let variability = HKSampleQueryDescriptor(predicates: [.quantitySample(type: Self.hrv, predicate: nights)], sortDescriptors: []).result(for: health)
        async let weights = HKSampleQueryDescriptor(predicates: [.quantitySample(type: Self.weight, predicate: others)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: health)
        async let workouts = HKSampleQueryDescriptor(predicates: [.workout(others)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: health)
        async let resting = daily(Self.resting, .discreteAverage, from: from, to: to) { $0.averageQuantity()?.doubleValue(for: Self.beats) }
        async let steps = daily(Self.steps, .cumulativeSum, from: from, to: to) { $0.sumQuantity()?.doubleValue(for: .count()) }

        let (heart, walked) = try await (resting, steps)
        var ran: [HealthLog.Run] = []
        var did: [HealthLog.Workout] = []
        for w in try await workouts { if w.workoutActivityType == .running { ran.append(await log(run: w)) } else { did.append(await log(w)) } }
        return try await HealthLog(
            nights: Nights.from(
                asleep: asleep.map { DateInterval(start: $0.startDate, end: $0.endDate) },
                hrv: variability.map { ($0.startDate, $0.quantity.doubleValue(for: .secondUnit(with: .milli))) }
            ),
            days: Set(heart.keys).union(walked.keys).sorted().map { .init(day: $0, restingHr: heart[$0], steps: walked[$0]) },
            weights: weights.map { .init(at: $0.startDate.epoch, kg: $0.quantity.doubleValue(for: Self.kilograms)) },
            runs: ran, workouts: did
        )
    }

    private func log(_ workout: HKWorkout) async -> HealthLog.Workout {
        let kind = workout.workoutActivityType
        async let meters = [.walking, .hiking].contains(kind) ? meters(of: workout) : nil
        async let effort = effort(of: workout)
        return await .init(
            id: workout.uuid.uuidString, type: kind.type, name: kind.name,
            startedAt: workout.startDate.epoch, endedAt: workout.endDate.epoch, seconds: workout.duration.rounded(),
            meters: meters, hr: effort.hr, kcal: effort.kcal
        )
    }

    private func log(run: HKWorkout) async -> HealthLog.Run {
        async let meters = meters(of: run)
        async let effort = effort(of: run)
        let climb = (run.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        return await .init(
            id: run.uuid.uuidString, startedAt: run.startDate.epoch, endedAt: run.endDate.epoch,
            meters: meters ?? 0, seconds: run.duration.rounded(), hr: effort.hr, kcal: effort.kcal, climb: climb?.rounded(),
            treadmill: run.metadata?[HKMetadataKeyIndoorWorkout] as? Bool == true ? true : nil
        )
    }

    private func meters(of workout: HKWorkout) async -> Double? {
        await total(Self.distance, .cumulativeSum, of: workout) { $0.sumQuantity()?.doubleValue(for: .meter()) }?.rounded()
    }

    private func effort(of workout: HKWorkout) async -> (hr: Double?, kcal: Double?) {
        async let hr = total(Self.heart, .discreteAverage, of: workout) { $0.averageQuantity()?.doubleValue(for: Self.beats) }
        async let kcal = total(Self.energy, .cumulativeSum, of: workout) { $0.sumQuantity()?.doubleValue(for: .kilocalorie()) }
        return await (hr?.rounded(), kcal?.rounded())
    }

    /// What a run came to. Some apps save its heart rate and the rest beside it and not as part of it.
    private func total(_ type: HKQuantityType, _ options: HKStatisticsOptions, of run: HKWorkout, _ value: (HKStatistics) -> Double?) async -> Double? {
        if let own = run.statistics(for: type).flatMap(value) { return own }
        let meanwhile = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: run.startDate, end: run.endDate), HKQuery.predicateForObjects(from: run.sourceRevision.source),
        ])
        let found = try? await HKStatisticsQueryDescriptor(predicate: .quantitySample(type: type, predicate: meanwhile), options: options).result(for: health)
        return found.flatMap(value)
    }

    private func daily(_ type: HKQuantityType, _ options: HKStatisticsOptions, from: Date, to: Date?, _ value: @escaping (HKStatistics) -> Double?) async throws -> [String: Double] {
        let all = try await HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: from, end: to)),
            options: options, anchorDate: from, intervalComponents: DateComponents(day: 1)
        ).result(for: health)
        var out: [String: Double] = [:]
        // Not the day it ends on, which has only what went on past midnight.
        all.enumerateStatistics(from: from, to: to?.addingTimeInterval(-1) ?? .now) { day, _ in out[Moment.name(day.startDate)] = value(day)?.rounded() }
        return out
    }

    /// The heart rate from one moment to another, in epoch milliseconds. It is read when it is looked at and stays on the phone.
    func pulse(from: Double, to: Double) async -> Pulse? {
        guard isOn, to > from else { return nil }
        let start = Date(timeIntervalSince1970: from / 1000), end = Date(timeIntervalSince1970: to / 1000)
        let found = try? await HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: Self.heart, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: [.discreteAverage, .discreteMax], anchorDate: start, intervalComponents: DateComponents(second: Pulse.step((to - from) / 1000))
        ).result(for: health)
        return Pulse((found?.statistics() ?? []).compactMap { s in
            s.averageQuantity().map { $0.doubleValue(for: Self.beats) }.map { .init(seconds: max(0, s.startDate.timeIntervalSince(start)), bpm: $0, high: s.maximumQuantity()?.doubleValue(for: Self.beats) ?? $0) }
        })
    }

    // MARK: For setup

    struct Person { var sex: String?; var birthYear: Int?; var heightCm: Double?; var weightKg: Double? }

    func person() async -> Person {
        func latest(_ type: HKQuantityType, _ unit: HKUnit) async -> Double? {
            let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type)], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
            return try? await query.result(for: health).first?.quantity.doubleValue(for: unit)
        }
        let sex: String? = switch try? health.biologicalSex().biologicalSex { case .male: "male"; case .female: "female"; default: nil }
        return Person(
            sex: sex, birthYear: try? health.dateOfBirthComponents().year,
            heightCm: await latest(HKQuantityType(.height), .meterUnit(with: .centi)), weightKg: await latest(Self.weight, Self.kilograms)
        )
    }

    // MARK: Writing

    /// Saves what was just done, or takes it out again when it is undone.
    func record(_ action: Action) {
        // Health knows that there was a workout, not what was lifted.
        guard isOn, action.op != "fix" else { return }
        // Undoing names the task, so that is what a saved thing is filed under.
        let name = action.task ?? action.id
        let filed: [String: Any] = [HKMetadataKeyExternalUUID: name]
        // One after the other, so that undoing finds what it undoes.
        writing = Task { [before = writing] in
            await before?.value
            if action.op == "undo" || action.op == "drop" {
                // A deleted run is filed under its own id, or under the task it completed.
                let names = [name] + [action.key].compactMap(\.self)
                let mine = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: names)
                for type in [.workoutType(), HKSeriesType.workoutRoute(), Self.distance, Self.weight] as [HKSampleType] { _ = try? await health.deleteObjects(of: type, predicate: mine) }
            } else if let kg = action.weightKg {
                let at = Date(timeIntervalSince1970: action.at / 1000)
                try? await health.save(HKQuantitySample(type: Self.weight, quantity: HKQuantity(unit: Self.kilograms, doubleValue: kg), start: at, end: at, metadata: filed))
            } else if let lift = action.lift {
                try? await save(.traditionalStrengthTraining, lift.startedAt, lift.endedAt, filed)
            } else if let run = action.run {
                try? await save(.running, run.startedAt, run.endedAt, filed, run: run)
            }
        }
    }

    private func save(_ activity: HKWorkoutActivityType, _ from: Double, _ to: Double, _ filed: [String: Any], run: RunResult? = nil) async throws {
        let start = Date(timeIntervalSince1970: from / 1000), end = Date(timeIntervalSince1970: to / 1000)
        guard end > start else { return }
        let kind = HKWorkoutConfiguration()
        kind.activityType = activity
        kind.locationType = run == nil || run?.treadmill == true ? .indoor : .outdoor
        let builder = HKWorkoutBuilder(healthStore: health, configuration: kind, device: .local())
        try await builder.beginCollection(at: start)
        try await builder.addMetadata(run?.treadmill == true ? filed.merging([HKMetadataKeyIndoorWorkout: true]) { $1 } : filed)
        if let run {
            // The time stood still, as one pause at the end, so Health shows the same moving time and pace.
            // Distance stops where it starts, or Health takes some off for the pause.
            let moving = min(end, start.addingTimeInterval(run.seconds))
            if run.meters > 0, moving > start {
                try await builder.addSamples([HKQuantitySample(type: Self.distance, quantity: HKQuantity(unit: .meter(), doubleValue: run.meters), start: start, end: moving, metadata: filed)])
            }
            if end.timeIntervalSince(moving) > 1 {
                try await builder.addWorkoutEvents([
                    HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: moving, duration: 0), metadata: nil),
                    HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: end, duration: 0), metadata: nil),
                ])
            }
        }
        try await builder.endCollection(at: end)
        guard let workout = try await builder.finishWorkout(), let run, run.points.count > 1 else { return }
        let route = HKWorkoutRouteBuilder(healthStore: health, device: .local())
        try await route.insertRouteData(run.points.map {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2]), altitude: $0[3], horizontalAccuracy: 10, verticalAccuracy: 10, timestamp: start.addingTimeInterval($0[0]))
        })
        try await route.finishRoute(with: workout, metadata: filed)
    }
}

private extension HKWorkoutActivityType {
    /// What it is filed under, which picks its symbol, and what it is called.
    private var known: (type: String, name: String) {
        switch self {
        case .traditionalStrengthTraining, .functionalStrengthTraining: ("strength", String(localized: "Strength training"))
        case .coreTraining: ("core", String(localized: "Core training"))
        case .walking: ("walking", String(localized: "Walk"))
        case .hiking: ("hiking", String(localized: "Hike"))
        case .cycling, .handCycling: ("cycling", String(localized: "Cycling"))
        case .swimming: ("swimming", String(localized: "Swim"))
        case .rowing: ("rowing", String(localized: "Rowing"))
        case .elliptical: ("elliptical", String(localized: "Elliptical"))
        case .stairClimbing, .stairs, .stepTraining: ("stairs", String(localized: "Stairs"))
        case .highIntensityIntervalTraining: ("hiit", String(localized: "Interval training"))
        case .crossTraining, .mixedCardio: ("mixed", String(localized: "Cross training"))
        case .yoga: ("yoga", String(localized: "Yoga"))
        case .pilates: ("pilates", String(localized: "Pilates"))
        case .flexibility, .cooldown, .preparationAndRecovery: ("stretching", String(localized: "Stretching"))
        case .cardioDance, .socialDance, .barre: ("dance", String(localized: "Dance"))
        case .boxing, .kickboxing, .martialArts, .wrestling: ("fighting", String(localized: "Martial arts"))
        case .climbing: ("climbing", String(localized: "Climbing"))
        case .basketball: ("basketball", String(localized: "Basketball"))
        case .soccer: ("soccer", String(localized: "Soccer"))
        case .tennis: ("tennis", String(localized: "Tennis"))
        case .pickleball: ("tennis", String(localized: "Pickleball"))
        case .golf: ("golf", String(localized: "Golf"))
        case .downhillSkiing, .crossCountrySkiing: ("skiing", String(localized: "Skiing"))
        case .snowboarding: ("skiing", String(localized: "Snowboarding"))
        default: ("other", String(localized: "Workout"))
        }
    }
    var type: String { known.type }
    var name: String { known.name }
}
