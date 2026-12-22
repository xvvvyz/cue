import SwiftUI

/// All the lifting: the program, and every workout so far.
struct LiftingView: View {
    @Environment(Store.self) private var store
    @State private var lifts = Files.read(Lifts.self, "lifts.json")

    var body: some View {
        CardList {
            if let program = store.snapshot?.program {
                Section { NavigationLink { ProgramView() } label: { Named(program.name, program.workouts.indices.contains(program.next) ? "\(program.workouts[program.next].name) is next" : nil) } }
            }
            if let lifts, !lifts.lifts.isEmpty {
                ForEach(lifts.months(today: store.now.day), id: \.name) { month in
                    Section {
                        ForEach(month.lifts) { lift in NavigationLink(value: lift) { row(lift) } }
                    } header: { Heading(month.name).inList() }
                }
            } else if lifts == nil {
                Section { Waiting("Getting your workouts") }
            } else {
                Section { Text("No workouts yet").font(.headline).padding(.vertical, 6) }
            }
        }
        .navigationTitle("Lifting")
        .navigationDestination(for: LiftItem.self) { LiftPage(lift: $0) { await load() } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        await store.flush()
        guard let new: Lifts = await store.fetch("lifts", quietly: lifts != nil) else { return }
        withAnimation(.smooth) { lifts = new }
        Files.write(new, "lifts.json")
    }

    private func row(_ lift: LiftItem) -> some View {
        HStack {
            Named(lift.name, ([Format.day(lift.day, today: store.now.day), Format.duration(lift.seconds / 60)] + (lift.deload ? ["Deload"] : [])).joined(separator: " · "))
            Spacer()
            Text(lift.moved > 0 ? "\(lift.amount.value) \(lift.unit)" : "\(lift.reps) reps").figure()
        }
        .accessibilityElement(children: .combine)
    }
}

/// One workout. Tapping an exercise puts its numbers right.
private struct LiftPage: View {
    @State var lift: LiftItem
    let changed: () async -> Void
    @Environment(Store.self) private var store
    @State private var editing: Editing?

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
        }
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
    @Environment(\.dismiss) private var dismiss
    @State private var weight: String
    @State private var weights: [String]
    @State private var reps: [String]

    init(entry: LiftItem.Entry, unit: String, save: @escaping (LiftItem.Entry) -> Void) {
        self.entry = entry
        self.unit = unit
        self.save = save
        _weight = State(initialValue: Format.number(entry.weight))
        _weights = State(initialValue: entry.weights?.map(Format.number) ?? [])
        _reps = State(initialValue: entry.reps.map(String.init))
    }

    private var new: LiftItem.Entry {
        var new = entry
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
            if weights.isEmpty, entry.weight > 0 || entry.equipment != "bodyweight" {
                Section { NumberField("Weight", $weight, unit) }
            }
            Section {
                ForEach(reps.indices, id: \.self) { i in
                    if weights.isEmpty { NumberField("Set \(i + 1)", $reps[i], entry.isTimed ? "s" : "reps") } else {
                        LabeledContent("Set \(i + 1)") {
                            HStack(spacing: 16) {
                                field($weights[i], unit)
                                field($reps[i], entry.isTimed ? "s" : "reps")
                            }
                        }
                    }
                }
            }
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
