import SwiftUI

/// Lifting, running and everything else together: what was done in Cue, and what a watch or another app put in Apple Health.
struct WorkoutsView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var all: Workouts?
    /// The week a finger is on.
    @State private var picked: String?

    var body: some View {
        CardList {
            if let all, !all.workouts.isEmpty {
                Section { week(all.weeks) }
                ForEach(byMonth(all.workouts, today: store.now.day, day: \.day), id: \.name) { month in
                    Section { ForEach(month.items) { w in NavigationLink { ActivityPage(entry: w, changed: load) } label: { row(w) } } } header: { Heading(month.name).inList() }
                }
            } else if all == nil {
                Section { Waiting("Getting your workouts") }
            } else {
                Section {
                    if AppleHealth.shared.isOn {
                        Named("No workouts yet", "If your watch has some, let Cue read them. Tap your picture in Health, then Apps, then Cue.").padding(.vertical, 6)
                        Button("Open Health", systemImage: "heart") { openURL(.health) }.foregroundStyle(.tint)
                    } else {
                        Named("No workouts yet", "Apple Health brings in those from your watch.").padding(.vertical, 6)
                        NavigationLink { AppleHealthView() } label: { Label("Apple Health", systemImage: "heart") }
                    }
                }
            }
        }
        .navigationTitle("All activity")
        .keeps($all, .workouts)
    }

    private func load() async { await store.renew($all, .workouts) }

    @ViewBuilder
    private func week(_ weeks: [Workouts.Week]) -> some View {
        if let last = weeks.last {
            let w = weeks.first { $0.day == picked } ?? last
            VStack(alignment: .leading, spacing: 0) {
                Amount(Format.duration(w.minutes), w == last ? "this week" : "week of \(Format.date(w.day))")
                WeekBars(weeks: weeks.map { Point(day: $0.day, value: ($0.minutes / 6).rounded() / 10) }, isHours: true, picked: $picked, note: Format.count(w.count, "1 workout", "\(w.count) workouts"))
            }
            .padding(.vertical, 8)
        }
    }

    private func row(_ w: Workouts.Entry) -> some View {
        let more = [w.meters.flatMap { $0 > 0 ? Format.length($0, imperial: store.isImperial, places: 1) : nil }, w.hr.map(Format.bpm)].compactMap(\.self)
        return HStack(spacing: 14) {
            Label { Named(w.name, ([Format.day(w.day, today: store.now.day)] + more).joined(separator: " · ")) } icon: { Image(systemName: Self.symbol(w.type)).foregroundStyle(.quiet) }
            Spacer()
            Text(Format.duration(w.seconds / 60)).figure()
        }
        .accessibilityElement(children: .combine)
    }

    private static func symbol(_ type: String) -> String {
        switch type {
        case "lift": "dumbbell"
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

/// One of them: the page a lift or a run has anyway, or what the watch knows.
private struct ActivityPage: View {
    let entry: Workouts.Entry
    let changed: () async -> Void
    @Environment(Store.self) private var store
    @State private var lift: LiftItem?
    @State private var run: RunItem?
    @State private var pulse: Pulse?

    var body: some View {
        if let lift { LiftPage(lift: lift, changed: changed) } else if let run { RunPage(run: run, changed: changed) } else {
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
                    func own(_ all: Lifts?) -> LiftItem? { all?.lifts.first { $0.id == entry.id } }
                    if let kept = own(Kept.lifts.read()) { lift = kept } else { lift = own(await store.fetch("lifts")) }
                case "run": run = await store.fetch("run?id=\(entry.id)")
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
