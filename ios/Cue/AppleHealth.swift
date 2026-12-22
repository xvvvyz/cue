import CoreLocation
import HealthKit
import Observation

/// Apple Health, both ways. Sleep, recovery, steps, weight and runs from a watch or another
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

    /// Set once the server has all there is, and not only the last month.
    nonisolated static let filled = "appleHistory"

    @ObservationIgnored private let health = HKHealthStore()
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var observers: [HKQuery] = []

    private nonisolated static let sleep = HKCategoryType(.sleepAnalysis)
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

    // MARK: Reading

    /// Sends the last month to the server. Whoever asks while it runs waits for the same one. The first
    /// time, or for `all`, the years before follow by themselves.
    func sync(all: Bool = false) async {
        guard isOn, Store.shared.isPaired else { return }
        if all { UserDefaults.standard.removeObject(forKey: Self.filled) }
        if syncing == nil {
            syncing = Task {
                // Health cannot be read while the phone is locked. There is a next time.
                if let log = try? await read(from: Self.midnight(.day, -30)), await Store.shared.send(log) {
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
        async let runs = HKSampleQueryDescriptor(
            predicates: [.workout(NSCompoundPredicate(andPredicateWithSubpredicates: [others, HKQuery.predicateForWorkouts(with: .running)]))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        ).result(for: health)
        async let resting = daily(Self.resting, .discreteAverage, from: from, to: to) { $0.averageQuantity()?.doubleValue(for: Self.beats) }
        async let steps = daily(Self.steps, .cumulativeSum, from: from, to: to) { $0.sumQuantity()?.doubleValue(for: .count()) }

        let (heart, walked) = try await (resting, steps)
        var ran: [HealthLog.Run] = []
        for run in try await runs { ran.append(await log(run)) }
        return try await HealthLog(
            nights: Nights.from(
                asleep: asleep.map { DateInterval(start: $0.startDate, end: $0.endDate) },
                hrv: variability.map { ($0.startDate, $0.quantity.doubleValue(for: .secondUnit(with: .milli))) }
            ),
            days: Set(heart.keys).union(walked.keys).sorted().map { .init(day: $0, restingHr: heart[$0], steps: walked[$0]) },
            weights: weights.map { .init(at: $0.startDate.epoch, kg: $0.quantity.doubleValue(for: Self.kilograms)) },
            runs: ran
        )
    }

    private func log(_ run: HKWorkout) async -> HealthLog.Run {
        let meters = await total(Self.distance, .cumulativeSum, of: run) { $0.sumQuantity()?.doubleValue(for: .meter()) }
        let hr = await total(Self.heart, .discreteAverage, of: run) { $0.averageQuantity()?.doubleValue(for: Self.beats) }
        let kcal = await total(Self.energy, .cumulativeSum, of: run) { $0.sumQuantity()?.doubleValue(for: .kilocalorie()) }
        let climb = (run.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        return .init(
            id: run.uuid.uuidString, startedAt: run.startDate.epoch, endedAt: run.endDate.epoch,
            meters: (meters ?? 0).rounded(), seconds: run.duration.rounded(), hr: hr?.rounded(), kcal: kcal?.rounded(), climb: climb?.rounded()
        )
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
        Task {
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
