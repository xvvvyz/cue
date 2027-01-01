import HealthKit
import Observation

/// A run as the phone knows of it: that a workout is on. It keeps Cue going while the phone is locked, and brings in
/// the heart rate from a strap or earphones that measure it. None of it is saved here; what was run is what Cue recorded.
@MainActor @Observable
final class LiveWorkout: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    /// The heart rate, and when it was measured.
    private var latest: (bpm: Double, at: Date)?
    private(set) var average: Double?
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var starting: Task<Void, Never>?

    /// Nil as soon as nothing measures it any more.
    func bpm(at now: Date) -> Double? { latest.flatMap { now.timeIntervalSince($0.at) < 20 ? $0.bpm : nil } }

    /// Until `end`. Without leave from Health there is none, and a run goes on without it.
    func start(indoors: Bool) {
        guard starting == nil, AppleHealth.shared.isOn, !Store.shared.isDemo else { return }
        starting = Task {
            let health = HKHealthStore()
            let kind = HKWorkoutConfiguration()
            kind.activityType = .running
            kind.locationType = indoors ? .indoor : .outdoor
            // One that was on when the app was closed goes on.
            let old = try? await health.recoverActiveWorkoutSession()
            guard let session = old ?? (try? HKWorkoutSession(healthStore: health, configuration: kind)) else { return }
            guard !Task.isCancelled else { return session.end() }
            self.session = session
            let builder = session.associatedWorkoutBuilder()
            session.delegate = self
            builder.delegate = self
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: health, workoutConfiguration: kind)
            guard old == nil else { return }
            session.startActivity(with: .now)
            try? await builder.beginCollection(at: .now)
        }
    }

    func end() {
        starting?.cancel()
        starting = nil
        guard let session else { return }
        self.session = nil
        session.end()
        session.associatedWorkoutBuilder().discardWorkout()
    }

    nonisolated func workoutBuilder(_ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        guard types.contains(AppleHealth.heart), let all = builder.statistics(for: AppleHealth.heart) else { return }
        let bpm = all.mostRecentQuantity()?.doubleValue(for: AppleHealth.beats)
        let average = all.averageQuantity()?.doubleValue(for: AppleHealth.beats)
        let at = all.mostRecentQuantityDateInterval()?.end ?? .now
        Task { @MainActor in
            if let bpm { latest = (bpm, at) }
            self.average = average
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}
    nonisolated func workoutSession(_ session: HKWorkoutSession, didChangeTo new: HKWorkoutSessionState, from old: HKWorkoutSessionState, date: Date) {}
    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {}
}
