import Charts
import SwiftUI

/// Everything that is not the current task: how it is going, and where to look and plan further.
struct YouView: View {
    /// Of a task, for the days gone by.
    let start: (CueTask) -> Void
    let done: (CueTask) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var isSetting = false

    var body: some View {
        NavigationStack {
            CardList {
                if store.isDemo {
                    Section {
                        Named("You’re in the demo", "Everything here is made up.")
                        Button("Connect your server") { store.leaveDemo() }.foregroundStyle(.tint)
                    }
                }
                if let targets = store.snapshot?.targets { Section { today(targets) } }
                if let trends = store.snapshot?.trends { progress(trends) }
                Section {
                    NavigationLink { HistoryView(start: start, done: done) } label: { PlaceLabel("History", "clock.fill") }
                    if let streak = store.snapshot?.rewards?.streak {
                        NavigationLink { RewardsView() } label: { PlaceLabel("Rewards", "trophy.fill", streak.days > 0 ? Format.count(streak.days, "1 day on plan", "\(streak.days) days on plan") : "") }
                    }
                }
                Section {
                    NavigationLink { GoalsView() } label: { PlaceLabel("Goals", "flag.fill", nextGoal) }
                    if store.plans(.lift), let program = store.snapshot?.program { NavigationLink { ProgramView() } label: { PlaceLabel("Lifting program", "dumbbell.fill", program.name) } }
                    if store.plans(.food) { NavigationLink { KitchenView() } label: { PlaceLabel("Kitchen", "refrigerator.fill") } }
                    NavigationLink { TripsView() } label: { PlaceLabel("Trips", "suitcase.fill", nextTrip) }
                    if store.snapshot?.cycle != nil || store.snapshot?.profile?.sex == "female" { NavigationLink { CycleView() } label: { PlaceLabel("Cycle", "drop.fill", store.snapshot?.cycle.map { $0.day.map { String(localized: "Day \($0)") } ?? "" } ?? String(localized: "Off")) } }
                }
            }
            .navigationTitle("You")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { isSetting = true } label: { BarSymbol("gearshape") }.accessibilityLabel("Settings") } }
            .changes(.anything)
        }
        .answers()
        .over($isSetting) { SettingsView() }
    }

    /// Staying as they are is nothing to say.
    private var aim: String { GoalCards.aims.first { $0.goal == store.snapshot?.profile?.goal && $0.goal != "maintain" }.map { String(localized: $0.name) } ?? "" }
    private var nextGoal: String {
        if let race = store.snapshot?.races?.first {
            let days = Moment.days(from: store.now.day, to: race.day)
            return days < 14 ? Format.day(race.day, today: store.now.day) : String(localized: "Race in \(Int((Double(days) / 7).rounded())) weeks")
        }
        if store.plans(.lift), let lift = store.snapshot?.liftGoals?.first(where: { $0.isDone != true }) { return "\(lift.name) \(Format.amount(lift.weight, lift.unit))" }
        return store.plans(.food) ? aim : ""
    }

    private var nextTrip: String {
        guard let trip = store.snapshot?.trips?.first(where: { $0.back >= store.now.day }) else { return String(localized: "None") }
        return trip.leave <= store.now.day ? String(localized: "Until \(Format.day(trip.back, today: store.now.day, inSentence: true))") : Format.day(trip.leave, today: store.now.day)
    }

    private func today(_ targets: Macros) -> some View {
        let eaten = store.eaten
        return VStack(alignment: .leading, spacing: 16) {
            Amount(Int(eaten.kcal).formatted(), "of \(Format.kcal(targets.kcal))")
            // Side by side, or under each other when the text is very large.
            (type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 18))) {
                bar("Protein", eaten.protein, targets.protein)
                bar("Carbs", eaten.carbs, targets.carbs)
                bar("Fat", eaten.fat, targets.fat)
            }
            if let line = recovery { Prose(line).foregroundStyle(.quiet) }
        }
        .padding(.vertical, 6)
    }

    /// "5,210 steps · Well recovered.", with how long they slept only while there is no row for that yet.
    private var recovery: String? {
        let health = store.snapshot?.health, hasSleep = (store.snapshot?.trends?.sleep.count ?? 0) > 1
        let parts = [hasSleep ? nil : health?.sleepMinutes.map { String(localized: "Slept \(Format.duration($0))") }, health?.steps.map { String(localized: "\(Int($0).formatted()) steps") }, health?.readiness?.line].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func bar(_ name: LocalizedStringResource, _ value: Double, _ target: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule().fill(.primary.opacity(0.1)).frame(height: 7)
                .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.tint).frame(width: g.size.width * min(1, target > 0 ? value / target : 0)) } }
            VStack(alignment: .leading, spacing: 2) {
                // As the calories above are written.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(value))").fontWeight(.medium)
                    Text("of \(Format.grams(target))").foregroundStyle(.quiet)
                }
                .monospacedDigit().lineLimit(1).fixedSize()
                Text(name).foregroundStyle(.quiet)
            }
            .font(.footnote)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func progress(_ t: Trends) -> some View {
        let imperial = store.isImperial
        let lifts = t.lifts.filter { $0.points.count > 1 }
        // The way to every run too, so it stays through a break.
        let hasRuns = store.plans(.run) || t.run.contains { $0.value > 0 }
        if t.weight.count > 1 || t.sleep.count > 1 || hasRuns || !lifts.isEmpty {
            Section {
                if t.weight.count > 1 {
                    let points = t.weight.map { Point(day: $0.day, value: $0.value * Format.perKilo(imperial)) }
                    NavigationLink { TrendView(name: String(localized: "Weight"), points: points) { Format.weight($0 / Format.perKilo(imperial), imperial: imperial) } } label: {
                        TrendRow(name: String(localized: "Weight"), value: Format.weight(t.weight.last!.value, imperial: imperial), points: t.weight)
                    }
                }
                if t.sleep.count > 1 {
                    let week = t.sleep.suffix(7).map(\.value)
                    NavigationLink { SleepView() } label: { TrendRow(name: String(localized: "Average sleep"), value: Format.duration(week.reduce(0, +) / Double(week.count)), points: t.sleep) }
                }
                if hasRuns {
                    NavigationLink { RunningView() } label: { TrendRow(name: String(localized: "Running this week"), value: Format.length(t.run.last?.value ?? 0, imperial: imperial, places: 1), points: t.run, isBars: true) }
                }
                let unit = store.snapshot?.program?.unit ?? "lb"
                if lifts.count > 1 {
                    let all = lifts.together
                    NavigationLink { LiftsView(lifts: lifts, unit: unit) } label: { TrendRow(name: String(localized: "All lifts"), value: Format.amount(all.last!.value, unit), points: all) }
                } else { ForEach(lifts) { LiftTrend(lift: $0, unit: unit) } }
            }
        }
    }
}

/// Each lift by itself.
private struct LiftsView: View {
    let lifts: [Trends.Lift]
    let unit: String

    var body: some View {
        CardList { Section { ForEach(lifts) { LiftTrend(lift: $0, unit: unit) } } }.navigationTitle("Lifting")
    }
}

private struct LiftTrend: View {
    let lift: Trends.Lift
    let unit: String

    var body: some View {
        NavigationLink { TrendView(name: lift.name, points: lift.points) { Format.amount($0, unit) } } label: {
            TrendRow(name: lift.name, value: Format.amount(lift.points.last!.value, unit), points: lift.points)
        }
    }
}

private struct TrendRow: View {
    let name: String
    let value: String
    let points: [Point]
    var isBars = false

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(measured: value).figure().lineLimit(1).minimumScaleFactor(0.6)
                Text(name).font(.footnote).foregroundStyle(.quiet)
            }
            Spacer()
            Chart(points) { p in
                if isBars {
                    BarMark(x: .value("Week", p.day), y: .value(name, p.value), width: 7).cornerRadius(3)
                        .foregroundStyle(.tint.opacity(p.day == points.last?.day ? 1 : 0.3))
                } else {
                    LineMark(x: .value("Day", Moment.date(day: p.day) ?? .now), y: .value(name, p.value))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(.tint)
                }
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .chartYScale(domain: domain)
            .frame(width: 130, height: 40)
            .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
    }

    private var domain: ClosedRange<Double> {
        let values = points.map(\.value)
        let low = isBars ? 0 : values.min() ?? 0, high = values.max() ?? 1
        let room = max((high - low) * 0.1, 0.5)
        return (isBars ? 0 : low - room)...(high + room)
    }
}
