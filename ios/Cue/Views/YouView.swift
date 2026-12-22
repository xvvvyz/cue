import Charts
import SwiftUI

/// Everything that is not the current task: how it is going, what is in the kitchen,
/// and the few things worth setting.
struct YouView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var startingOver = false
    @State private var topic: Topic?
    @State private var startingFood = false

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
                    NavigationLink { GoalsView() } label: { connection("Goals", "flag.checkered", nextRace) }
                    if let streak = store.snapshot?.rewards?.streak {
                        NavigationLink { RewardsView() } label: { connection("Rewards", "medal", streak.days > 0 ? Format.count(streak.days, "day") + " on plan" : "") }
                    }
                    // What was done before it was turned off is still there to look at.
                    if store.plans(.run) || store.snapshot?.trends?.run.contains(where: { $0.value > 0 }) == true { NavigationLink { RunningView() } label: { Label("Running", systemImage: "figure.run") } }
                    if store.plans(.lift) || store.snapshot?.trends?.lifts.contains(where: { !$0.points.isEmpty }) == true { NavigationLink { LiftingView() } label: { Label("Lifting", systemImage: "dumbbell") } }
                    if store.plans(.food) { NavigationLink { KitchenView() } label: { Label("Kitchen", systemImage: "refrigerator") } }
                    NavigationLink { TripsView() } label: { connection("Trips", "suitcase", nextTrip) }
                }
                Section {
                    if AppleHealth.isAvailable {
                        NavigationLink { AppleHealthView() } label: { connection("Apple Health", "heart", AppleHealth.shared.isOn ? "On" : "Off") }
                    }
                    if !store.isDemo { NavigationLink { DevicesView() } label: { Label("Devices", systemImage: "iphone") } }
                }
                if let profile = store.snapshot?.profile, !store.isDemo { Parts(profile: profile) { startingFood = true } }
                if let profile = store.snapshot?.profile { Settings(profile: profile) { topic = .note } }
                Section {
                    Button("Change something else") { topic = .anything }.foregroundStyle(.tint)
                    if store.plans(.food) {
                        Button("Plan my food again") { Task { await store.ask("plan", ["reason": "They asked for something different."]) }; dismiss() }
                            .foregroundStyle(store.snapshot?.busy == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.quiet))
                            .disabled(store.snapshot?.busy != nil)
                    }
                    if !store.isDemo { Button("Start over", role: .destructive) { startingOver = true }.foregroundStyle(.red) }
                }
                Section {
                    NavigationLink("Where the numbers come from") { SourcesView() }
                    Link("Privacy", destination: URL(string: "https://cuefor.me/privacy")!).foregroundStyle(.tint)
                }
            }
            .navigationTitle("You")
            .toolbarTitleDisplayMode(.inlineLarge)
            .confirmationDialog("Start over?", isPresented: $startingOver, titleVisibility: .visible) {
                Button("Erase my plan and setup", role: .destructive) { Task { await store.ask("reset") }; dismiss() }
            } message: {
                Text("Your workouts, weight and sleep are kept.")
            }
        }
        .asks($topic)
        .over($startingFood) { if let profile = store.snapshot?.profile { FoodStart(profile: profile) } }
    }

    private var nextRace: String {
        guard let race = store.snapshot?.races?.first else { return !store.plans(.food) ? "" : ["lose": "Lose fat", "recomp": "Lean and stronger", "gain": "Gain muscle"][store.snapshot?.profile?.goal ?? ""] ?? "" }
        let days = Moment.days(from: store.now.day, to: race.day)
        return days < 14 ? Format.day(race.day, today: store.now.day) : "Race in \(Int((Double(days) / 7).rounded())) weeks"
    }

    private var nextTrip: String {
        guard let trip = store.snapshot?.trips?.first(where: { $0.back >= store.now.day }) else { return "None" }
        return trip.leave <= store.now.day ? "Until \(Format.day(trip.back, today: store.now.day))" : Format.day(trip.leave, today: store.now.day)
    }

    private func connection(_ name: String, _ symbol: String, _ state: String) -> some View {
        LabeledContent { Text(state) } label: { Label(name, systemImage: symbol) }
    }

    private func today(_ targets: Macros) -> some View {
        let eaten = store.eaten
        return VStack(alignment: .leading, spacing: 14) {
            Amount(Int(eaten.kcal).formatted(), "of \(Int(targets.kcal).formatted()) kcal")
            // Side by side, or under each other when the text is very large.
            (type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 18))) {
                bar("Protein", eaten.protein, targets.protein)
                bar("Carbs", eaten.carbs, targets.carbs)
                bar("Fat", eaten.fat, targets.fat)
            }
            if let line = recovery(store.snapshot?.health) { Prose(line).font(.subheadline).foregroundStyle(.quiet) }
        }
        .padding(.vertical, 6)
    }

    /// "Slept 7 h 21 min · 5,210 steps · Well recovered."
    private func recovery(_ health: Health?) -> String? {
        let parts = [health?.sleepMinutes.map { "Slept \(Format.duration($0))" }, health?.steps.map { "\(Int($0).formatted()) steps" }, health?.readiness?.line].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func bar(_ name: String, _ value: Double, _ target: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(.primary.opacity(0.1)).frame(height: 7)
                .overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.tint).frame(width: g.size.width * min(1, target > 0 ? value / target : 0)) } }
            Text("\(Int(value)) / \(Int(target)) g").font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1)
            Text(name).font(.subheadline).foregroundStyle(.quiet)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func progress(_ t: Trends) -> some View {
        let imperial = store.isImperial
        let lifts = t.lifts.filter { $0.points.count > 1 }
        if t.weight.count > 1 || t.sleep.count > 1 || t.run.contains(where: { $0.value > 0 }) || !lifts.isEmpty {
            Section {
                if t.weight.count > 1 {
                    TrendRow(name: "Weight", value: Format.weight(t.weight.last!.value, imperial: imperial), points: t.weight)
                }
                if t.sleep.count > 1 {
                    let week = t.sleep.suffix(7).map(\.value)
                    TrendRow(name: "Average sleep", value: Format.duration(week.reduce(0, +) / Double(week.count)), points: t.sleep)
                }
                if t.run.contains(where: { $0.value > 0 }) {
                    TrendRow(name: "Running this week", value: Format.length(t.run.last?.value ?? 0, imperial: imperial, places: 1), points: t.run, isBars: true)
                }
                ForEach(lifts) { TrendRow(name: $0.name, value: "\(Format.number($0.points.last!.value)) \(store.snapshot?.program?.unit ?? "lb")", points: $0.points) }
            } header: { Heading("Progress").inList() }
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
                Text(value).figure().lineLimit(1).minimumScaleFactor(0.6)
                Text(name).font(.subheadline).foregroundStyle(.quiet)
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

// MARK: - Settings

/// The same choice as in setup, to change at any time.
private struct Parts: View {
    let profile: Profile
    /// Food takes a few answers first.
    let startFood: () -> Void
    @Environment(Store.self) private var store
    /// To be sure of first, because something of theirs goes with it.
    @State private var stopping: Part?

    var body: some View {
        Section {
            ForEach(Part.allCases) { part in
                PartToggle(part: part, isOn: Binding(get: { profile.plans(part) }, set: { turn(part, $0) }))
                    .confirmationDialog(part == .food ? "Stop planning food?" : "Stop planning runs?", isPresented: Binding(get: { stopping == part }, set: { if !$0 { stopping = nil } }), titleVisibility: .visible) {
                        Button("Stop", role: .destructive) { set(part, false) }
                    } message: {
                        Text(part == .food ? "The meals and groceries planned for the days ahead go away." : "Your races go away too.")
                    }
            }
        } header: { Heading("What Cue plans").inList() }
    }

    private func turn(_ part: Part, _ isOn: Bool) {
        if part == .food, isOn { startFood() }
        else if !isOn, part == .food || (part == .run && store.snapshot?.races?.isEmpty == false) { stopping = part }
        else { set(part, isOn) }
    }

    private func set(_ part: Part, _ isOn: Bool) {
        Task {
            switch part {
            case .food, .sleep:
                await store.ask("profile", ["off": (profile.off ?? []).filter { $0 != part } + (isOn ? [] : [part])])
            case .lift, .run:
                guard var goals = store.snapshot?.goals else { return }
                if part == .lift { goals.liftsPerWeek = isOn ? 3 : 0 } else { goals.runsPerWeek = isOn ? 3 : 0 }
                if part == .run, !isOn { goals.races = [] }
                await store.ask("goals", goals)
            }
        }
    }
}

private struct Settings: View {
    let profile: Profile
    let remember: () -> Void
    @Environment(Store.self) private var store
    @AppStorage(MapApp.key) private var maps = ""

    private func bind<T: Encodable>(_ key: String, _ value: T) -> Binding<T> {
        Binding(get: { value }, set: { new in Task { await store.ask("profile", [key: new]) } })
    }

    var body: some View {
        Section {
            Picker("Wake up", selection: bind("wake", profile.wake)) {
                // Whatever is set now is in the list, even between quarter hours.
                ForEach(Array(Set(stride(from: 240, through: 660, by: 15)).union([profile.wake])).sorted(), id: \.self) { Text(Format.clock($0)).tag($0) }
            }
            Picker("Sleep", selection: bind("sleepNeed", profile.sleepNeed)) {
                ForEach(Array(Set(stride(from: 420, through: 570, by: 30)).union([profile.sleepNeed])).sorted(), id: \.self) { Text(Format.duration(Double($0))).tag($0) }
            }
            if profile.trains { TrainPicker(time: bind("train", profile.train)) }
            if profile.plans(.food) {
                Picker("Shopping day", selection: bind("shopDay", profile.shopDay)) {
                    ForEach(0..<7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0]).tag($0) }
                }
            }
        } header: { Heading("Week").inList() }
        let apps = MapApp.installed, app = MapApp.chosen(maps)
        if apps.count > 1, profile.plans(.food) {
            Section {
                Picker("Directions", selection: Binding(get: { app }, set: { maps = $0?.rawValue ?? "" })) {
                    Text("Ask").tag(MapApp?.none)
                    ForEach(apps) { Text($0.name).tag(MapApp?.some($0)) }
                }
            }
        }
        Section {
            ForEach(profile.notes, id: \.self) { Prose($0) }
                .onDelete { at in
                    var notes = profile.notes
                    notes.remove(atOffsets: at)
                    Task { await store.ask("profile", ["notes": notes]) }
                }
            Button("Add something", systemImage: "plus", action: remember).foregroundStyle(.tint)
        } header: { Heading("What Cue remembers").inList() }
    }
}
