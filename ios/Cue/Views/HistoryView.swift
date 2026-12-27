import SwiftUI

/// What there has been, the latest first: every day with all that was on it, or only the workouts.
struct HistoryView: View {
    let start: (CueTask, Bool) -> Void
    let act: (String, CueTask) -> Void
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var showsWorkouts = false
    @State private var history: History?
    @State private var all: Workouts?
    @State private var lifts: Lifts?
    @State private var opened: CueTask?
    /// The week a finger is on.
    @State private var picked: String?

    var body: some View {
        CardList {
            Section { Switcher(options: [(false, "Days"), (true, "Workouts")], value: $showsWorkouts).bare() }
            if showsWorkouts { workouts } else { days }
        }
        .navigationTitle("History")
        .refreshable {
            await store.renew($history, .history)
            await renewWorkouts()
        }
        .keeps($history, .history)
        .keeps($all, .workouts)
        .keeps($lifts, .lifts)
        .over($opened) { TaskSheet(id: $0.id, past: $0, start: start) }
    }

    private func renewWorkouts() async {
        await store.renew($all, .workouts)
        await store.renew($lifts, .lifts)
    }

    /// A lift put right is kept as it is now, so that the next correction starts from there without a connection too.
    private func changed(_ lift: LiftItem?) async {
        if let lift, let i = lifts?.lifts.firstIndex(where: { $0.id == lift.id }) {
            lifts?.lifts[i] = lift
            Files.write(lifts, Kept.lifts.file)
        }
        await renewWorkouts()
    }

    // MARK: Days

    @ViewBuilder
    private var days: some View {
        let days = (history ?? History(tasks: [])).past(with: store.tasks, today: store.now.day).byDay
        // What is still on the phone can be ticked off late. Older days are only to look at.
        let live = Set(store.tasks.map(\.day))
        ForEach(days.reversed()) { day in
            let isLive = live.contains(day.id)
            Section {
                DayCard(day: day, open: { task in
                    // All there is to one of those is setting it.
                    if case .weigh = task.detail, !isLive { return }
                    opened = task
                }, act: isLive ? act : nil, hasMenus: false).bare()
            }
        }
        if days.isEmpty, history != nil { Section { Text("Nothing here yet").font(.headline).padding(.vertical, 6) } }
    }

    // MARK: Workouts

    /// Lifting, running and everything else together: what was done in Cue, and what a watch or another app put in Apple Health.
    @ViewBuilder
    private var workouts: some View {
        if let all, !all.workouts.isEmpty {
            Section { week(all.weeks) }
            ForEach(byMonth(all.workouts, today: store.now.day, day: \.day), id: \.name) { month in
                Section {
                    ForEach(month.items) { w in
                        let lift = lifts?.lifts.first { $0.id == w.id }
                        NavigationLink { ActivityPage(entry: w, lift: lift, changed: changed) } label: { row(w, lift) }
                    }
                } header: { Heading(month.name).inList() }
            }
        } else if all == nil {
            Section { Waiting("Getting your workouts") }
        } else if AppleHealth.shared.isOn {
            Section {
                Named("No workouts yet", "If your watch has some, let Cue read them. Tap your picture in Health, then Apps, then Cue.").padding(.vertical, 6)
                Button("Open Health", systemImage: "heart") { openURL(.health) }.foregroundStyle(.tint)
            }
        } else {
            Section {
                Named("No workouts yet", "Apple Health brings in those from your watch.").padding(.vertical, 6)
                NavigationLink { AppleHealthView() } label: { PlaceLabel("Apple Health", "heart.fill") }
            }
        }
    }

    @ViewBuilder
    private func week(_ weeks: [Workouts.Week]) -> some View {
        if let last = weeks.last {
            let w = weeks.first { $0.day == picked } ?? last
            VStack(alignment: .leading, spacing: 0) {
                Amount(Format.duration(w.minutes), w == last ? "this week" : "week of \(Format.date(w.day))")
                WeekBars(weeks: weeks.map { Point(day: $0.day, value: $0.minutes / 60) }, isHours: true, picked: $picked, note: Format.count(w.count, "1 workout", "\(w.count) workouts"))
            }
            .padding(.vertical, 8)
        }
    }

    private func row(_ w: Workouts.Entry, _ lift: LiftItem?) -> some View {
        // The most telling number, besides how long it took.
        let much = lift.flatMap { $0.moved > 0 ? Format.amount($0.amount.value, $0.unit) : nil } ?? w.meters.flatMap { $0 > 0 ? Format.length($0, imperial: store.isImperial, places: 1) : nil }
        let line = [Format.day(w.day, today: store.now.day), much, lift?.deload == true ? String(localized: "Deload") : nil].compactMap(\.self)
        return HStack(spacing: 14) {
            Label { Named(w.name, line.joined(separator: " · ")) } icon: { Image(systemName: w.symbol).foregroundStyle(.quiet) }
            Spacer()
            Text(Format.duration(w.seconds / 60)).figure()
        }
        .accessibilityElement(children: .combine)
    }
}
