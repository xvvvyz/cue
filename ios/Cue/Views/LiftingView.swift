import SwiftUI

/// All the lifting: the program, and every workout so far.
struct LiftingView: View {
    @Environment(Store.self) private var store
    @State private var lifts: Lifts?

    var body: some View {
        CardList {
            if let program = store.snapshot?.program {
                Section { NavigationLink { ProgramView() } label: { Named(program.name, program.workouts.indices.contains(program.next) ? String(localized: "\(program.workouts[program.next].name) is next") : nil) } }
            }
            if let lifts, !lifts.lifts.isEmpty {
                ForEach(byMonth(lifts.lifts, today: store.now.day, day: \.day), id: \.name) { month in
                    Section {
                        ForEach(month.items) { lift in NavigationLink { LiftPage(lift: lift, changed: load) } label: { row(lift) } }
                    } header: { Heading(month.name).inList() }
                }
            } else if lifts == nil {
                Section { Waiting("Getting your workouts") }
            } else {
                Section { Text("No workouts yet").font(.headline).padding(.vertical, 6) }
            }
        }
        .navigationTitle("Lifting")
        .keeps($lifts, .lifts)
    }

    private func load() async { await store.renew($lifts, .lifts) }

    private func row(_ lift: LiftItem) -> some View {
        HStack {
            Named(lift.name, ([Format.day(lift.day, today: store.now.day), Format.duration(lift.seconds / 60)] + (lift.deload ? [String(localized: "Deload")] : [])).joined(separator: " · "))
            Spacer()
            Text(lift.moved > 0 ? "\(lift.amount.value) \(lift.unit)" : Format.reps(lift.reps)).figure()
        }
        .accessibilityElement(children: .combine)
    }
}

/// One workout. Tapping an exercise puts its numbers right.
struct LiftPage: View {
    @State var lift: LiftItem
    let changed: () async -> Void
    @Environment(Store.self) private var store
    @State private var editing: Editing?
    @State private var pulse: Pulse?

    private struct Editing: Identifiable { var id: Int }

    var body: some View {
        CardList {
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    Amount(lift.amount.value, lift.amount.name)
                    Divider().padding(.vertical, 14)
                    Figures([(Format.duration(lift.seconds / 60), "Time"), ("\(lift.sets)", "Sets"), ("\(lift.reps)", "Reps")])
                }
                .padding(.vertical, 8)
            }
            Section {
                ForEach(lift.exercises.indices, id: \.self) { i in
                    let e = lift.exercises[i]
                    Button { editing = Editing(id: i) } label: {
                        HStack(spacing: 14) {
                            LiftPreview(name: e.name, weight: e.top)
                            Named(e.name, e.line)
                            Spacer()
                            if e.top > 0 { Text("\(Format.number(e.top)) \(lift.unit)").figure() }
                            Chevron()
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Corrects the weight and reps")
                }
            }
            if let pulse { Section { PulseChart(pulse: pulse, marks: lift.marks).padding(.vertical, 8) } header: { Heading("Heart rate").inList() } }
        }
        .finds($pulse, from: lift.startedAt, to: lift.endedAt)
        .navigationTitle(lift.name)
        .navigationSubtitle(Format.day(lift.day, today: store.now.day))
        .navigationBarTitleDisplayMode(.inline)
        .over($editing) { which in
            ExerciseForm(entry: lift.exercises[which.id], unit: lift.unit) { new in
                withAnimation(.smooth) { lift.exercises[which.id] = new }
                store.perform(Action(op: "fix", lift: lift.result, key: lift.id))
                Task { await changed() }
            }
        }
    }
}

/// What one exercise was done with, to put a wrong number right.
private struct ExerciseForm: View {
    let entry: LiftItem.Entry
    let unit: String
    let save: (LiftItem.Entry) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var warmups: [Row]
    @State private var weight: String
    @State private var weights: [String]
    @State private var reps: [String]

    private struct Row { var weight = "", reps = "" }

    init(entry: LiftItem.Entry, unit: String, save: @escaping (LiftItem.Entry) -> Void) {
        self.entry = entry
        self.unit = unit
        self.save = save
        _warmups = State(initialValue: Self.rows(entry.warmups ?? []))
        _weight = State(initialValue: Format.number(entry.weight))
        _weights = State(initialValue: entry.weights?.map(Format.number) ?? [])
        _reps = State(initialValue: entry.reps.map(String.init))
    }

    private static func rows(_ sets: [LiftDetail.Warmup]) -> [Row] { sets.map { Row(weight: Format.number($0.weight), reps: "\($0.reps)") } }

    /// What leads up to the weight, for a workout from before it was kept.
    private var usual: [LiftDetail.Warmup] {
        guard entry.equipment == "barbell", let program = store.snapshot?.program, program.unit == unit else { return [] }
        return program.rack.warmups(to: entry.load(0))
    }

    /// Has weights to put right, and a warm-up with less of them.
    private var isWeighted: Bool { !entry.isTimed && entry.equipment != "bodyweight" }
    private var counted: String { entry.isTimed ? "s" : String(localized: "reps") }

    private var new: LiftItem.Entry {
        var new = entry
        let warm = warmups.map { LiftDetail.Warmup(weight: Format.typed($0.weight), reps: Int(Format.typed($0.reps))) }.filter { $0.reps > 0 }
        if !warm.isEmpty || entry.warmups != nil { new.warmups = warm }
        new.reps = reps.map { Int(Format.typed($0)) }
        if weights.isEmpty { new.weight = Format.typed(weight) } else {
            new.weights = weights.map(Format.typed)
            // The working weight is that of the heaviest set, as long as it was.
            if entry.weights?.max() == entry.weight { new.weight = new.weights?.max() ?? entry.weight }
        }
        return new
    }

    var body: some View {
        SheetForm(title: entry.name, canSave: new != entry, save: { save(new); dismiss() }) {
            if isWeighted {
                Section {
                    ForEach(warmups.indices, id: \.self) { i in
                        LabeledContent("Set \(i + 1)") { HStack(spacing: 16) { field($warmups[i].weight, unit); field($warmups[i].reps, String(localized: "reps")) } }
                    }
                    Button(warmups.isEmpty && !usual.isEmpty ? "Add the usual warm-up" : "Add a warm-up set", systemImage: "plus") {
                        withAnimation(.smooth) { warmups += warmups.isEmpty && !usual.isEmpty ? Self.rows(usual) : [Row()] }
                    }
                    .foregroundStyle(.tint)
                } header: { Heading("Warm-up").inList() }
            }
            if weights.isEmpty, entry.weight > 0 || entry.equipment != "bodyweight" {
                Section { NumberField("Weight", $weight, unit) } header: { if isWeighted { Heading("Work sets").inList() } }
            }
            Section {
                ForEach(reps.indices, id: \.self) { i in
                    if weights.isEmpty { NumberField("Set \(i + 1)", $reps[i], counted) } else {
                        LabeledContent("Set \(i + 1)") {
                            HStack(spacing: 16) {
                                field($weights[i], unit)
                                field($reps[i], counted)
                            }
                        }
                    }
                }
            } header: { if isWeighted, !weights.isEmpty { Heading("Work sets").inList() } }
        }
        .presentationDetents([.medium, .large])
    }

    private func field(_ text: Binding<String>, _ unit: String) -> some View {
        HStack(spacing: 4) {
            TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 56)
            Text(unit).foregroundStyle(.quiet)
        }
    }
}
