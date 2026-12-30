import SwiftUI

/// One workout: the page a lift or a run has anyway, or what the watch knows.
struct ActivityPage: View {
    let entry: Workouts.Entry
    /// The lift it is, where the phone knows it already.
    @State var lift: LiftItem?
    /// With the lift as it is now, where it was put right.
    let changed: (LiftItem?) async -> Void
    @Environment(Store.self) private var store
    @State private var run: RunItem?
    @State private var pulse: Pulse?

    var body: some View {
        if let lift { LiftPage(lift: lift, changed: changed) } else if let run { RunPage(run: run) { await changed(nil) } } else {
            CardList {
                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        Amount(Format.duration(entry.seconds / 60), "from \(Format.clock(Moment(Date(timeIntervalSince1970: entry.startedAt / 1000)).minute))")
                        if !figures.isEmpty {
                            Divider().padding(.vertical, 14)
                            Figures(figures)
                        }
                    }
                    .padding(.vertical, 8)
                }
                if let pulse { Section { PulseChart(pulse: pulse).padding(.vertical, 8) } header: { Heading("Heart rate").inList() } }
            }
            .navigationTitle(entry.name)
            .navigationSubtitle(Format.day(entry.day, today: store.now.day))
            .navigationBarTitleDisplayMode(.inline)
            .task {
                switch entry.type {
                case "lift":
                    let all: Lifts? = await store.fetch("lifts")
                    withAnimation(.smooth) { lift = all?.lifts.first { $0.id == entry.id } }
                case "run":
                    let found: RunItem? = await store.fetch("run?id=\(entry.id)")
                    withAnimation(.smooth) { run = found }
                default:
                    let found = await AppleHealth.shared.pulse(from: entry.startedAt, to: max(entry.endedAt ?? 0, entry.startedAt + entry.seconds * 1000))
                    withAnimation(.smooth) { pulse = found }
                }
            }
        }
    }

    private var figures: [(String, LocalizedStringResource)] {
        [
            entry.meters.flatMap { $0 > 0 ? (Format.length($0, imperial: store.isImperial), "Distance") : nil },
            entry.hr.map { (Format.bpm($0), "Heart rate") },
            entry.kcal.map { (Int($0.rounded()).formatted(), "Calories") },
        ].compactMap(\.self)
    }
}

extension Workouts.Entry {
    var symbol: String {
        switch type {
        case "lift": "dumbbell.fill"
        case "run": "figure.run"
        case "strength": "figure.strengthtraining.traditional"
        case "core": "figure.core.training"
        case "walking": "figure.walk"
        case "hiking": "figure.hiking"
        case "cycling": "figure.outdoor.cycle"
        case "swimming": "figure.pool.swim"
        case "rowing": "figure.rower"
        case "elliptical": "figure.elliptical"
        case "stairs": "figure.stairs"
        case "hiit": "figure.highintensity.intervaltraining"
        case "yoga": "figure.yoga"
        case "pilates": "figure.pilates"
        case "stretching": "figure.flexibility"
        case "dance": "figure.dance"
        case "fighting": "figure.boxing"
        case "climbing": "figure.climbing"
        case "basketball": "figure.basketball"
        case "soccer": "figure.indoor.soccer"
        case "tennis": "figure.tennis"
        case "golf": "figure.golf"
        case "skiing": "figure.skiing.downhill"
        default: "figure.mixed.cardio"
        }
    }
}
