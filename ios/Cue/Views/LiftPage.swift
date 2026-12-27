import SwiftUI

/// One workout. Tapping an exercise puts its numbers right.
struct LiftPage: View {
    @State var lift: LiftItem
    let changed: (LiftItem) async -> Void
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
                Task { await changed(lift) }
            }
        }
    }
}

/// What one exercise was done with, set by set, to put right.
private struct ExerciseForm: View {
    let entry: LiftItem.Entry
    let unit: String
    let save: (LiftItem.Entry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var warmups: [SetList.Row]
    @State private var sets: [SetList.Row]

    init(entry: LiftItem.Entry, unit: String, save: @escaping (LiftItem.Entry) -> Void) {
        self.entry = entry
        self.unit = unit
        self.save = save
        _warmups = State(initialValue: entry.warmSets.map { .init($0.set, at: $0.at) })
        _sets = State(initialValue: entry.workSets.map { .init($0.set, at: $0.at) })
    }

    private var new: LiftItem.Entry {
        func done(_ rows: [SetList.Row]) -> [LiftItem.Entry.Done] { rows.map { .init(set: $0.typed, at: $0.at) } }
        return entry.corrected(warmups: done(warmups), sets: done(sets))
    }

    var body: some View {
        SheetForm(title: entry.name, canSave: new != entry && (warmups + sets).allSatisfy(\.typed.isPossible), save: { save(new); dismiss() }) {
            if !warmups.isEmpty { Section { list($warmups) } header: { Heading("Warm-up").inList() } }
            Section { list($sets, least: 1) } header: { if !warmups.isEmpty { Heading("Work sets").inList() } }
        }
        .presentationDetents([.medium, .large])
    }

    /// The reps are what was done, so those of one set say nothing about the next.
    private func list(_ rows: Binding<[SetList.Row]>, least: Int = 0) -> some View {
        SetList(rows: rows, unit: entry.hasWeight ? unit : nil, isTimed: entry.isTimed, least: least, spreads: [\.weight])
    }
}
