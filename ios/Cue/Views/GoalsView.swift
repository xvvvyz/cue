import Charts
import SwiftUI

extension Snapshot {
    /// What they are working toward, as it is now.
    var goals: Goals? {
        profile.map { Goals(goal: $0.goal, races: races ?? [], lifts: liftGoals, liftsPerWeek: $0.liftsPerWeek, runsPerWeek: $0.runsPerWeek) }
    }
}

/// What the plan is for, and what it comes to. A change here changes the days ahead.
struct GoalsView: View {
    @Environment(Store.self) private var store
    @State private var editing: Aim?

    private func change(_ new: Goals) { Task { await store.ask("goals", new) } }

    var body: some View {
        List {
            if let goals = store.snapshot?.goals {
                GoalCards(goals: goals, parts: store.plans(.food) ? Set(Part.allCases) : [.lift, .run], imperial: store.isImperial, today: store.now.day, program: store.snapshot?.program, change: change, editing: $editing)
            }
        }
        .cardList()
        .navigationTitle("Goals")
        .changes(.goals)
        .edits($editing, in: store.snapshot?.goals, imperial: store.isImperial, program: store.snapshot?.program, change: change)
    }
}

/// One thing they are working toward, to be put right.
enum Aim: Identifiable {
    case race(Race), lift(LiftGoal)
    var id: String { switch self { case .race(let r): r.id; case .lift(let l): l.id } }
}

/// The races and the lifts, then how the body should change and the days there are for it. Sections of a list:
/// setup shows them to be put right, and `GoalsView` whenever something changes.
struct GoalCards: View {
    let goals: Goals
    /// What there is to set. How the body should change is up to the food.
    let parts: Set<Part>
    let imperial: Bool
    let today: String
    /// Where the exercises to aim for come from.
    var program: Program?
    let change: (Goals) -> Void
    /// The one to open. The page around it does, with `edits`: from here each section would open one of its own.
    @Binding var editing: Aim?

    static let aims: [(goal: String, name: LocalizedStringResource)] = [("lose", "Lose fat"), ("recomp", "Lean and stronger"), ("maintain", "Stay as I am"), ("gain", "Gain muscle")]

    private func bind<T: Equatable>(_ key: WritableKeyPath<Goals, T>) -> Binding<T> {
        Binding(get: { goals[keyPath: key] }, set: { value in var new = goals; new[keyPath: key] = value; if new != goals { change(new) } })
    }

    var body: some View {
        Group {
            ForEach(goals.races) { race in
                Section {
                    Button { editing = .race(race) } label: { RaceCard(race: race, imperial: imperial, today: today) }.buttonStyle(.plain)
                }
            }
            if parts.contains(.lift) {
                ForEach(goals.lifts ?? []) { lift in
                    Section { Button { editing = .lift(lift) } label: { LiftGoalCard(goal: lift) }.buttonStyle(.plain) }
                }
            }
            Section {
                if parts.contains(.food) {
                    Picker("Body", selection: bind(\.goal)) {
                        ForEach(Self.aims, id: \.goal) { Text($0.name).tag($0.goal) }
                    }
                }
                if parts.contains(.lift) { Picker("Lift", selection: bind(\.liftsPerWeek)) { days(6) } }
                if parts.contains(.run) { Picker(LocalizedStringResource("goals.run", defaultValue: "Run"), selection: bind(\.runsPerWeek)) { days(7) } }
            }
            let free = program?.free(for: goals) ?? []
            if parts.contains(.run) || !free.isEmpty {
                Section {
                    if parts.contains(.run) { Button(goals.races.isEmpty ? "Train for a race" : "Add another race", systemImage: "plus") { editing = .race(blank) } }
                    if let first = free.first, let unit = program?.unit { Button("Aim for a weight", systemImage: "plus") { editing = .lift(LiftGoal(name: first, weight: 0, reps: 1, unit: unit)) } }
                }
                .foregroundStyle(.tint)
            }
        }
        .listRowBackground(CardFill())
    }

    private func days(_ most: Int) -> some View {
        ForEach(0...most, id: \.self) { n in Text(n == 0 ? String(localized: "Not now") : Format.count(n, "1 day a week", "\(n) days a week")).tag(n) }
    }

    private var blank: Race {
        let day = Calendar.current.date(byAdding: .month, value: 3, to: .now) ?? .now
        return Race(id: UUID().uuidString, name: "", day: Moment.name(day), start: 480, meters: 0, target: nil, sure: true)
    }
}

private extension Program {
    /// The exercises done with weight that have no goal yet, in the order they come.
    func free(for goals: Goals) -> [String] {
        let names = workouts.flatMap(\.exercises).filter { $0.equipment != "bodyweight" && !$0.timed }.map(\.name)
        return names.indices.filter { i in names.firstIndex(of: names[i]) == i && goals.lifts?.contains { $0.name == names[i] } != true }.map { names[$0] }
    }
}

extension View {
    /// Opens a race or a lift of these goals, or a new one, to be put right.
    func edits(_ aim: Binding<Aim?>, in goals: Goals?, imperial: Bool, program: Program? = nil, change: @escaping (Goals) -> Void) -> some View {
        over(aim) { aim in
            switch aim {
            case .race(let race):
                RaceForm(race: race, imperial: imperial, isNew: goals?.races.contains { $0.id == race.id } != true) { new in
                    guard var all = goals else { return }
                    all.races.removeAll { $0.id == race.id }
                    if let new { all.races.append(new) }
                    all.races.sort { $0.day < $1.day }
                    change(all)
                }
            case .lift(let lift):
                let isNew = goals?.lifts?.contains { $0.id == lift.id } != true
                LiftGoalForm(goal: lift, names: isNew ? goals.flatMap { program?.free(for: $0) } ?? [] : []) { new in
                    guard var all = goals else { return }
                    var lifts = all.lifts ?? []
                    let place = lifts.firstIndex { $0.id == lift.id }
                    if let place { lifts.remove(at: place) }
                    if let new { lifts.insert(new, at: place ?? lifts.endIndex) }
                    all.lifts = lifts
                    change(all)
                }
            }
        }
    }
}

/// A race on a card, with what it comes to.
private struct RaceCard: View {
    let race: Race
    let imperial: Bool
    let today: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Prose(race.name).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                Chevron()
            }
            RaceWeeks(race: race, imperial: imperial, today: today).padding(.top, 4)
            if let line = race.line { Prose(line).padding(.top, 14) }
            if !race.sure {
                Text("Set the exact day").font(.headline).foregroundStyle(.tint).padding(.top, 14)
            }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// How far off a race is, and the long run growing up to it.
struct RaceWeeks: View {
    let race: Race
    let imperial: Bool
    let today: String
    /// The day of the long run it is about. The race itself when there is none.
    var run: String?

    /// "Long runs, 4 to 9.5mi"
    private func longRuns(_ weeks: [Race.Week]) -> String {
        let long = weeks.dropLast().map { ($0.long / Format.unitMeters(imperial) * 10).rounded() / 10 }.filter { $0 > 0 }
        guard let first = long.first, let most = long.max() else { return "" }
        let end = Format.amount(most, Format.unit(imperial))
        return first < most ? String(localized: "Long runs, \(Format.number(first)) to \(end)") : String(localized: "Long runs, \(end)")
    }

    var body: some View {
        let days = max(0, Moment.days(from: today, to: race.day)), left = Int((Double(days) / 7).rounded())
        VStack(alignment: .leading, spacing: 0) {
            Amount("\(days < 14 ? days : left)", days >= 14 ? "weeks to go" : days == 1 ? "day to go" : "days to go")
            if let weeks = race.weeks, weeks.count > 2 {
                let full = run.flatMap { run in weeks.firstIndex { $0.to >= run } } ?? weeks.count - 1
                Chart {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { i, w in
                        BarMark(x: .value("Week", w.to), y: .value("Longest run", (i == weeks.count - 1 ? race.meters : w.long) / Format.unitMeters(imperial)), width: .ratio(0.62))
                            .cornerRadius(3)
                            .foregroundStyle(.tint.opacity(i == full ? 1 : 0.32))
                    }
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .frame(height: 84)
                .padding(.top, 14)
                .accessibilityHidden(true)
                HStack {
                    Text(longRuns(weeks))
                    Spacer()
                    Text(Format.date(race.day))
                }
                .font(.subheadline).foregroundStyle(.quiet).padding(.top, 6)
            } else {
                Text(verbatim: "\(Format.date(race.day)), \(Format.length(race.meters, imperial: imperial))").font(.subheadline).foregroundStyle(.quiet).padding(.top, 2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - One race

private struct RaceForm: View {
    @State var race: Race
    let imperial: Bool
    let isNew: Bool
    /// The race as it should be, or none to take it out.
    let done: (Race?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var distance = ""

    private static let known: [(String, Double)] = [("5K", 5000), ("10K", 10_000), (String(localized: "Half marathon"), 21_097.5), (String(localized: "Marathon"), 42_195)]
    private var unit: String { Format.unit(imperial) }

    private var day: Binding<Date> {
        Binding(get: { Moment.date(day: race.day, minute: 720) ?? .now }, set: { race.day = Moment.name($0); race.sure = true })
    }

    var body: some View {
        SheetForm(title: isNew ? String(localized: "New race") : String(localized: "Race"), canSave: race.meters >= 400, save: save) {
            Section {
                TextField("Name, if it has one", text: $race.name).font(.body.weight(.medium))
                NumberField("Distance", $distance, unit)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Self.known, id: \.0) { name, meters in
                            let isOn = abs(race.meters - meters) < 20
                            Button(name) {
                                if race.name.isEmpty || Self.known.contains(where: { $0.0 == race.name }) { race.name = name }
                                race.meters = meters
                                showDistance()
                            }
                            .font(.subheadline.weight(.semibold)).buttonStyle(.plain)
                            .padding(.horizontal, 14).frame(height: 36)
                            .background(isOn ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.primary.opacity(0.07)), in: .capsule)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
                .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0))
            }
            Section {
                DateRow(name: "Race day", date: day, range: Calendar.current.startOfDay(for: .now)...Date.distantFuture)
                DateRow(name: LocalizedStringResource("race.start", defaultValue: "Start"), date: $race.start.clock, isTime: true)
                LabeledContent("Goal time") { ClockField(prompt: "Optional", seconds: $race.target) }
                if let target = race.target, race.meters > 0 {
                    LabeledContent("Pace") { Text(Format.rate(target / race.meters, imperial: imperial)).monospacedDigit() }
                }
            }
            if !isNew {
                Section { Button("Delete race", role: .destructive) { done(nil); dismiss() }.foregroundStyle(.red) }
            }
        }
        .onAppear { if race.meters > 0 { showDistance() } }
        .onChange(of: distance) {
            let typed = Format.typed(distance) * Format.unitMeters(imperial)
            // What is shown is rounded, so only what was typed counts.
            if abs(typed - race.meters) > 10 { race.meters = typed }
        }
    }

    private func save() {
        if race.name.trimmingCharacters(in: .whitespaces).isEmpty { race.name = imperial ? String(localized: "\(distance) mile race") : String(localized: "\(Format.amount(distance, "km")) race") }
        done(race)
        dismiss()
    }

    private func showDistance() { distance = Format.number((race.meters / Format.unitMeters(imperial) * 100).rounded() / 100) }
}
