import Charts
import SwiftUI

/// Everything that is not the current task: how it is going, what is in the kitchen,
/// and the few things worth setting.
struct YouView: View {
    /// Of a task, for the days gone by.
    let start: (CueTask, Bool) -> Void
    let act: (String, CueTask) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var startingOver = false
    @State private var leaving = false
    @State private var topic: Topic?
    @State private var startingFood = false
    @AppStorage(Voice.key) private var isTalking = true
    @AppStorage(MapApp.key) private var maps = ""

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
                    NavigationLink { HistoryView(start: start, act: act) } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                    if let streak = store.snapshot?.rewards?.streak {
                        NavigationLink { RewardsView() } label: { connection("Rewards", "medal", streak.days > 0 ? Format.count(streak.days, "1 day on plan", "\(streak.days) days on plan") : "") }
                    }
                }
                Section {
                    NavigationLink { GoalsView() } label: { connection("Goals", "flag.checkered", nextRace) }
                    if store.plans(.lift), let program = store.snapshot?.program { NavigationLink { ProgramView() } label: { connection("Lifting program", "dumbbell", program.name) } }
                    if store.plans(.food) { NavigationLink { KitchenView() } label: { Label("Kitchen", systemImage: "refrigerator") } }
                    NavigationLink { TripsView() } label: { connection("Trips", "suitcase", nextTrip) }
                    if store.snapshot?.cycle != nil || store.snapshot?.profile?.sex == "female" { NavigationLink { CycleView() } label: { connection("Cycle", "drop", store.snapshot?.cycle.map { $0.day.map { String(localized: "Day \($0)") } ?? "" } ?? String(localized: "Off")) } }
                }
                if let profile = store.snapshot?.profile {
                    if !store.isDemo { Parts(profile: profile, startFood: { startingFood = true }, planAgain: planAgain) }
                    Routine(profile: profile)
                    Notes { topic = .note }
                }
                Section {
                    if AppleHealth.isAvailable {
                        NavigationLink { AppleHealthView() } label: { connection("Apple Health", "heart", AppleHealth.shared.isOn ? String(localized: "On") : String(localized: "Off")) }
                    }
                    LocationRow()
                    if store.plans(.run) { Toggle(isOn: $isTalking) { Label("Voice on runs", systemImage: "speaker.wave.2") } }
                    if store.plans(.food), MapApp.installed.count > 1 { directions }
                    if !store.isDemo { NavigationLink { DevicesView() } label: { Label("Devices", systemImage: "iphone") } }
                } header: { Heading("App").inList() }
                Section {
                    NavigationLink("Where the numbers come from") { SourcesView() }
                    Link("Privacy", destination: URL(string: "https://cuefor.me/privacy")!).foregroundStyle(.tint)
                } header: { Heading("About").inList() }
                if !store.isDemo {
                    Section {
                        Button("Use another server") { leaving = true }.foregroundStyle(.tint)
                        Button("Start over", role: .destructive) { startingOver = true }.foregroundStyle(.red)
                    } header: { Apart() }
                }
            }
            .navigationTitle("You")
            .toolbarTitleDisplayMode(.inlineLarge)
            .scrollDismissesKeyboard(.interactively)
            .changes(.anything)
            .asking("Start over?", store.snapshot?.cycle == nil ? "Your workouts, weight and sleep are kept." : "Your workouts, weight, sleep and cycle are kept.", isPresented: $startingOver, Choice("Erase my plan and setup", .destructive) { Task { await store.ask("reset") }; dismiss() }, .cancel)
            .asking("Use another server?", "This one keeps everything it has. What it hasn’t received yet is lost.", isPresented: $leaving, Choice("Disconnect", .destructive) { store.unpair() }, .cancel)
        }
        .asks($topic)
        .over($startingFood) { if let profile = store.snapshot?.profile { FoodStart(profile: profile) } }
    }

    private func planAgain() {
        Task { await store.ask("plan", ["reason": "They asked for something different."]) }
        dismiss()
    }

    /// Staying as they are is nothing to say.
    private var aim: String { GoalCards.aims.first { $0.goal == store.snapshot?.profile?.goal && $0.goal != "maintain" }.map { String(localized: $0.name) } ?? "" }
    private var nextRace: String {
        guard let race = store.snapshot?.races?.first else { return store.plans(.food) ? aim : "" }
        let days = Moment.days(from: store.now.day, to: race.day)
        return days < 14 ? Format.day(race.day, today: store.now.day) : String(localized: "Race in \(Int((Double(days) / 7).rounded())) weeks")
    }

    private var nextTrip: String {
        guard let trip = store.snapshot?.trips?.first(where: { $0.back >= store.now.day }) else { return String(localized: "None") }
        return trip.leave <= store.now.day ? String(localized: "Until \(Format.day(trip.back, today: store.now.day, inSentence: true))") : Format.day(trip.leave, today: store.now.day)
    }

    private var directions: some View {
        let app = MapApp.chosen(maps)
        return Picker(selection: Binding(get: { app }, set: { maps = $0?.rawValue ?? "" })) {
            Text("Ask").tag(MapApp?.none)
            ForEach(MapApp.installed) { Text($0.name).tag(MapApp?.some($0)) }
        } label: { Label("Directions", systemImage: "map") }
    }

    private func connection(_ name: LocalizedStringResource, _ symbol: String, _ state: String) -> some View {
        LabeledContent { Text(state) } label: { Label { Text(name) } icon: { Image(systemName: symbol) } }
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
        let parts = [health?.sleepMinutes.map { String(localized: "Slept \(Format.duration($0))") }, health?.steps.map { String(localized: "\(Int($0).formatted()) steps") }, health?.readiness?.line].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func bar(_ name: LocalizedStringResource, _ value: Double, _ target: Double) -> some View {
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
                ForEach(lifts) { lift in
                    NavigationLink { TrendView(name: lift.name, points: lift.points) { "\(Format.number($0)) \(unit)" } } label: {
                        TrendRow(name: lift.name, value: "\(Format.number(lift.points.last!.value)) \(unit)", points: lift.points)
                    }
                }
            }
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
    let planAgain: () -> Void
    @Environment(Store.self) private var store
    /// To be sure of first, because something of theirs goes with it.
    @State private var stopping: Part?

    var body: some View {
        Section {
            ForEach(Part.allCases) { part in
                PartToggle(part: part, isOn: Binding(get: { profile.plans(part) }, set: { turn(part, $0) }))
                    .asking(part == .food ? "Stop planning food?" : "Stop planning runs?", part == .food ? "The meals and groceries planned for the days ahead go away." : "Your races go away too.", isPresented: Binding(get: { stopping == part }, set: { if !$0 { stopping = nil } }), Choice("Stop", .destructive) { set(part, false) }, .cancel)
            }
            if store.plans(.food) {
                Button("Plan my food again", action: planAgain)
                    .foregroundStyle(store.snapshot?.busy == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.quiet))
                    .disabled(store.snapshot?.busy != nil)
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

private struct Routine: View {
    let profile: Profile
    @Environment(Store.self) private var store

    private func bind<T: Encodable>(_ key: String, _ value: T) -> Binding<T> {
        Binding(get: { value }, set: { new in Task { await store.ask("profile", [key: new]) } })
    }

    var body: some View {
        Section {
            WakePicker(time: bind("wake", profile.wake))
            Picker("Sleep", selection: bind("sleepNeed", profile.sleepNeed)) {
                ForEach(Array(Set(stride(from: 420, through: 570, by: 30)).union([profile.sleepNeed])).sorted(), id: \.self) { Text(Format.duration(Double($0))).tag($0) }
            }
            if profile.trains { TrainPicker(time: bind("train", profile.train)) }
            if profile.plans(.food) {
                Picker("Shopping day", selection: bind("shopDay", profile.shopDay)) {
                    ForEach(0..<7, id: \.self) { Text(Calendar.current.standaloneWeekdaySymbols[$0].localizedCapitalized).tag($0) }
                }
            }
        } header: { Heading("Routine").inList() }
    }
}

/// What it learned about them, each to be put right where it stands. One that is emptied is forgotten.
private struct Notes: View {
    let remember: () -> Void
    @Environment(Store.self) private var store
    @State private var notes: [Note] = []
    /// What is on its way to the server. Until it is there, what is here is newer.
    @State private var sent: [String]?
    @FocusState private var editing: UUID?

    private struct Note: Identifiable { let id = UUID(); var text: String }
    private var saved: [String] { store.snapshot?.profile?.notes ?? [] }

    var body: some View {
        Section {
            ForEach($notes) { $note in
                let isRead = editing != note.id && !note.text.isEmpty
                TextField("Leave empty to forget", text: $note.text, axis: .vertical)
                    // Until it is typed in it is read, with its lines as even as any other.
                    .foregroundStyle(isRead ? AnyShapeStyle(.clear) : AnyShapeStyle(.primary))
                    .background(alignment: .topLeading) { if isRead { Prose(note.text).accessibilityHidden(true) } }
                    .focused($editing, equals: note.id)
                    .submitLabel(.done)
                    // Return is for being done with it, not for another line.
                    .onChange(of: note.text) { _, new in
                        guard new.contains("\n") else { return }
                        note.text = new.replacingOccurrences(of: "\n", with: " ")
                        editing = nil
                    }
                    .onChange(of: editing) { [id = note.id] old, _ in if old == id { save() } }
                    .onDisappear { [id = note.id] in if editing == id { save() } }
            }
            .onDelete { at in notes.remove(atOffsets: at); save() }
            Button("Add something", systemImage: "plus", action: remember).foregroundStyle(.tint)
                .onChange(of: saved, initial: true) { show() }
        } header: { Heading("What Cue remembers").inList() }
    }

    /// As the server has it, but never under their fingers.
    private func show() {
        guard editing == nil, sent == nil, notes.map(\.text) != saved else { return }
        notes = saved.map { Note(text: $0) }
    }

    private func save() {
        let new = notes.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard new != sent ?? saved else { return show() }
        sent = new
        Task {
            await store.ask("profile", ["notes": new])
            guard sent == new else { return }
            sent = nil
            // Also when it did not work: then it is as it was.
            show()
        }
    }
}
